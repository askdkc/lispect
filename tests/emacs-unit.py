"""Regenerate native code without a C checkout and exercise failure cases."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

driver = runpy.run_path("tools/native-unit.py")
compiler = Path(sys.argv[1]).resolve()
# Exercise the same native leaves consumed by the source and kit builds.
with tempfile.TemporaryDirectory() as tmp:
    for leaf, old, new, reason in [
            ("mark", '(branch 5 (2) (1))', '(branch 2 (2) (1))', "unit:"),
            ("defun", '(read "" 2 8)', '(read "" 0 8)', "unit:"),
            ("sort", '[224 x i64]', '[223 x i64]', "memory access outside allocation")]:
        src = Path("emacs") / (leaf + "-abi.lisp")
        ir = subprocess.check_output([compiler, src], text=True)
        driver["without_spans"](ir)
        text = src.read_text()
        assert old in text
        bad = Path(tmp) / src.name
        bad.write_text(text.replace(old, new, 1))
        result = subprocess.run([compiler, bad], text=True, capture_output=True)
        assert result.returncode > 0 and reason in result.stderr, (leaf, result.stderr)
print("Mark, object and sort ABI type and frame checks passed")

fixture = """source_filename = "count.c"
define i64 @sum(ptr %a, i64 %n) {
entry:
  br label %loop
loop:
  %i = phi i64 [ %next, %more ], [ 0, %entry ]
  %total = phi i64 [ 0, %entry ], [ %new, %more ]
  %done = icmp eq i64 %i, %n
  br i1 %done, label %exit, label %more
more:
  %p = getelementptr inbounds i64, ptr %a, i64 %i
  %v = load i64, ptr %p, align 8
  %new = add i64 %v, %total
  %next = add nuw i64 %i, 1
  br label %loop
exit:
  ret i64 %total
}
"""
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    orig = root / "count.ll"
    orig.write_text(fixture)
    driver["translate"](str(compiler), orig)
    source = root / "count.lisp"
    raw = source.read_text()
    assert "(jump (1 " in raw and "(branch " in raw and " = phi " not in raw
    emitted = (root / "count.native.ll").read_text()
    orig.unlink()
    # Only the generated Lispect file is available to the compiler.
    standalone = subprocess.check_output([compiler, source], text=True, cwd=root)
    assert standalone == emitted
    (root / "main.c").write_text("""
#include <assert.h>
extern long sum(const long *, long);
int main(void) {
  long data[] = {-1, 40, 3};
  assert(sum(0, 0) == 0 && sum(data, 2) == 39 && sum(data, 3) == 42);
}
""")
    subprocess.run(["clang", "-Wno-override-module", "-x", "ir", "-", "-x", "c",
                    "main.c", "-o", "probe"], input=standalone, text=True, check=True, cwd=root)
    subprocess.run([root / "probe"], cwd=root, check=True)
    for old, new in [('(jump (1 "0" "0"))', '(jump (1 "0"))'),
                     ('(jump (1 ', '(jump (9 '), ('(branch 4 ', '(branch 1 '),
                     ('(bind 5 ', '(bind 6 '), ('(ptr "%a")', '(i64 "%a")'),
                     ('(read "" 5 8)', '(read "" 5 7)')]:
        assert old in raw, old
        source.write_text(raw.replace(old, new, 1))
        result = subprocess.run([compiler, source], capture_output=True, text=True)
        assert result.returncode > 0, result
        assert "unit:" in result.stderr or "arity" in result.stderr, result
    for mutation in [emitted.replace('add i64', 'sub i64'),
                     emitted.replace('%next, %more', '%total, %more'),
                     emitted.replace('@sum(', '@other('), emitted.replace('align 8', 'align 4')]:
        try:
            driver["verify"](fixture, mutation)
        except ValueError:
            continue
        raise AssertionError("accepted a changed function")
    # Clang inlines define_symbol into Emacs lread.c.
    labels = """define void @reader() {
entry:
  br label %define_symbol.exit
define_symbol.exit:
  br label %define.exit
define.exit:
  br label %define-next
define-next:
  ret void
}
"""
    program, effects, lowered = driver["import_native"](compiler, labels, root / "reader.ll")
    expected, report = driver["render"](labels, root / "reader.ll")
    assert program == expected.encode() and effects == report
    assert lowered == labels
    bad = root / "bad.ll"
    bad.write_text(fixture.replace('load i64', 'load atomic i64'))
    try:
        driver["translate"](str(compiler), bad)
    except ValueError as err:
        assert "cannot translate @sum" in str(err)
    else:
        raise AssertionError("unsupported function accepted")
    assert not (root / "bad.native.ll").exists()
print("Native block round trip, independent execution, invalid edges, types and effects passed")


def memory(body, reason=None, *, header_types=""):
    """Check imported SSA before any native code is emitted or executed."""
    header = "define ptr @probe(i1 %flag) {"
    source = driver["Function"](header, "entry:\n" + body, {}).source()
    if header_types:
        source = driver["form"]("linkage", driver["q"](header_types)) + "\n" + source
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "memory.lisp")
        path.write_text(source)
        result = subprocess.run([compiler, path], capture_output=True, text=True)
        if reason is None:
            assert result.returncode == 0, (source, result.stderr)
            return result.stdout
        else:
            assert result.returncode > 0 and "unit: " + reason in result.stderr, (source, result)
            assert not result.stdout or (header_types and result.stdout == header_types)


stack = "  %p = alloca [2 x i64], align 8\n"
heap = "  %p = call ptr @xmalloc(i64 16)\n"
offset = "  %q = getelementptr i8, ptr %p, i64 8\n"
start = "  call void @llvm.lifetime.start.p0(i64 16, ptr %p)\n"
end = "  call void @llvm.lifetime.end.p0(i64 16, ptr %p)\n"
read = "  %v = load i64, ptr %q, align 8\n"
store = "  store i64 42, ptr %q, align 8\n"
release = "  call void @xfree(ptr %p)\n"
done = "  ret ptr null\n"
bounds = "memory access outside allocation"
dead = "access outside allocation lifetime"
records = """target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"
%Packet = type <{ i8, %Outer, i16 }>
%Outer = type { i8, [2 x %Inner], i32 }
%Inner = type { i8, i64, i16 }
%Unknown = type opaque
"""
packet = "  %p = alloca %Packet, align 1\n"
tail = "  %q = getelementptr %Packet, ptr %p, i64 0, i32 2\n"
nested = "  %q = getelementptr %Packet, ptr %p, i64 0, i32 1, i32 1, i64 1, i32 1\n"
memory(packet + tail + "  store i16 7, ptr %q, align 1\n" + done, header_types=records)
memory(packet + tail + read.replace("align 8", "align 1") + done, bounds, header_types=records)
memory(packet + nested + store.replace("align 8", "align 1") + done, header_types=records)
# Packed prefix 1 + array offset 8 + record stride 24 + field offset 8.
for n, error in [(49, None), (48, bounds)]:
    memory(f"  %p = call ptr @malloc(i64 {n})\n" + nested +
           store.replace("align 8", "align 1") + done, error, header_types=records)
memory(packet + nested.replace("i64 1,", "i64 2,") + read + done, bounds, header_types=records)
memory(packet + tail.replace("i32 2", "i32 3") + done, "invalid record field", header_types=records)
memory(stack + "  %v = load %Inner, ptr %p, align 8\n" + done, bounds, header_types=records)
# Layouts for a different target must never justify a static offset.
fallback = memory(packet + tail + read + done, header_types=records.replace("i64:64", "i64:32"))
assert "call void @__lispect_span" not in fallback
print("Packed, nested, padded and target-specific record layout checks passed")

# Emacs resizers signal on failure and transfer ownership on return.
resize = "  %new = call ptr @xrealloc(ptr %p, i64 8)\n"
array = "  %new = call ptr @xnrealloc(ptr %p, i64 2, i64 8)\n"
grow = "  %new = call ptr @xpalloc(ptr %p, ptr %count, i64 1, i64 -1, i64 8)\n"
count = "  %count = alloca i64, align 8\n"
managed = "  %p = call ptr @lisp_malloc(i64 16, i1 false, i32 0)\n"
unregister = "  call void @lisp_free(ptr %p)\n"
memory(stack + resize + done, "free of stack allocation")
memory(heap + offset + resize.replace("%p", "%q") + done, "free of interior address")
memory(heap + resize + release + done, dead)
memory(heap + array + offset + read + done, dead)
memory(heap + count + grow + release + done, dead)
memory(heap + grow.replace("%count", "%p") + done, "xpalloc count aliases owner")
memory(heap + count.replace("i64", "i32") + grow + done, bounds)
memory(heap + resize + offset.replace("%p", "%new") + store + done, bounds)
memory(heap + array + offset.replace("%p", "%new") + store + done)
memory("  %p = call ptr @xnmalloc(i64 3, i64 4)\n" + offset + store + done, bounds)
memory(managed + unregister + done)
memory(managed + unregister + offset + read + done, dead)
memory(managed + release + done, "wrong allocator family")
memory(managed + resize + done, "wrong allocator family")
memory(heap + unregister + done, "wrong allocator family")
# A null return from libc realloc preserves the old owner on failure.
nullable = heap + resize.replace("@xrealloc", "@realloc") + """  %ok = icmp ne ptr %new, null
  br i1 %ok, label %success, label %failure
failure:
  call void @free(ptr %p)
  ret ptr null
success:
"""
memory(nullable + "  ret ptr %new\n")
memory(nullable + release + done, dead)
memory(nullable.replace("ne ptr %new, null", "eq ptr null, %new")
       .replace("%success, label %failure", "%failure, label %success") + offset + read + done, dead)
print("Reallocation, array sizes, GC ownership and nullable failure paths passed")
bits = "  %addr = ptrtoint ptr %p to i64\n"
back = "  %q = inttoptr i64 %next to ptr\n"
plus = bits + "  %next = add nuw i64 %addr, 8\n" + back
memory(stack + plus + store + done)
memory(stack + plus.replace(", 8", ", 9") + store + done, bounds)
memory(stack + bits + "  %next = sub i64 %addr, 1\n" + back + read + done, bounds)
memory(stack + plus + "  ret ptr %q\n", "returning stack address")
memory(heap + plus + "  call void @xfree(ptr %q)\n" + done, "free of interior address")
memory(heap + plus + release + read + done, dead)
tagged = bits + "  %tag = or disjoint i64 4, %addr\n  %next = and i64 %tag, -8\n" + back
memory(heap + tagged + release + read + done, dead)
memory(heap + bits + """  %slot = alloca i64, align 8
  %tag = or disjoint i64 %addr, 4
  store i64 %tag, ptr %slot, align 8
  %saved = load i64, ptr %slot, align 8
  %next = and i64 %saved, -8
""" + back + release + read + done, dead)
merged = memory(stack + bits + """  %h = call ptr @xmalloc(i64 32)
  %other = ptrtoint ptr %h to i64
  %first = add i64 %addr, 8
  %second = sub i64 %other, -16
  %next = select i1 %flag, i64 %first, i64 %second
""" + back + read + done)
assert "select i1 %flag, ptr %p, ptr %h" in merged
assert "call void @__lispect_span(ptr %lp.base." in merged
memory(stack + tagged + end + read + done, dead)
# An integer distance is not a borrowed pointer into either operand.
memory(stack + bits + "  %other = alloca i64, align 8\n"
       "  %rhs = ptrtoint ptr %other to i64\n  %next = sub i64 %addr, %rhs\n"
       + back + "  ret ptr %q\n")
loop = memory(stack + bits + """  br label %loop
loop:
  %cursor = phi i64 [ %addr, %entry ], [ %next, %loop ]
  %q = inttoptr i64 %cursor to ptr
  store i64 1, ptr %q, align 8
  %next = add i64 %cursor, 8
  br i1 %flag, label %loop, label %exit
exit:
  ret ptr null
""")
assert "call void @__lispect_span(ptr %p, ptr %q," in loop
memory(stack + start + offset + store + read + end + done)
memory(stack + offset + start + end + start + read + end + done)
memory(heap + offset + store + release + done)
memory(stack + offset + read + start + done, dead)
memory(stack + offset + start + end + read + done, dead)
memory(stack + offset + "  ret ptr %q\n", "returning stack address")
memory(stack + start.replace("16", "32") + done, "lifetime exceeds allocation")
memory(stack.replace("[2 x i64]", "%struct.opaque") + start +
       offset.replace("i64 8", "i64 12") + read + done, bounds)
memory("  %p = call ptr @calloc(i64 2, i64 8)\n" +
       offset.replace("i64 8", "i64 16") + store + done, bounds)
indexed = "  %q = getelementptr [2 x i64], ptr %p, i64 0, i64 1\n"
memory(stack + indexed + store + done)
memory(stack + indexed.replace("i64 1", "i64 2") + store + done, bounds)
memory(stack + offset.replace("i64 8", "i64 16") +
       "  call void @llvm.memset.p0.i64(ptr %q, i8 0, i64 0, i1 false)\n" + done)
memory(stack + release + done, "free of stack allocation")
memory(heap + offset + release.replace("%p", "%q") + done, "free of interior address")
memory(heap + release + release + done, dead)
memory(heap + offset + release + store + done, dead)
memory(heap + release + "  ret ptr %p\n", dead)
memory(stack + offset.replace("i64 8", "i64 -1") + read + done, bounds)
memory(heap + offset.replace("i64 8", "i64 9") + store + done, bounds)
memory(stack + offset + "  call void @llvm.memcpy.p0.p0.i64(ptr %q, ptr %p, i64 9, i1 false)\n" + done, bounds)
memory(stack + offset + "  call void @llvm.memmove.p0.p0.i64(ptr %p, ptr %q, i64 9, i1 false)\n" + done, bounds)
memory(stack + offset + "  call void @llvm.memset.p0.i64(ptr %q, i8 0, i64 9, i1 false)\n" + done, bounds)
memory(store.replace("%q", "null") + done, "null memory access")
memory(stack + """  %i = ptrtoint ptr %p to i64
  %q = inttoptr i64 %i to ptr
  ret ptr %q
""", "returning stack address")
narrow = """  %i = ptrtoint ptr %p to i32
  %q = inttoptr i32 %i to ptr
"""
assert "call void @__lispect_span(ptr %p, ptr %q" in memory(stack + narrow + read + done)
memory(heap + narrow + release + read + done, dead)
diamond = """  br i1 %flag, label %a, label %b
a:
  br label %join
b:
  br label %join
join:
  %q = phi ptr [ %p, %a ], [ %p, %b ]
"""
memory(heap + diamond + store + release + done)
memory(heap + diamond.replace("b:\n", "b:\n" + release) + store + done, dead)
loop = """  br label %again
again:
  store i8 1, ptr %p, align 1
  call void @free(ptr %p)
  br i1 %flag, label %again, label %exit
exit:
"""
memory(heap + loop + done, dead)
memory(loop.replace("again:\n", "again:\n" + heap) + done)
carried = """  br label %again
again:
  %q = phi ptr [ %p, %entry ], [ %step, %again ]
  %next = getelementptr inbounds i8, ptr %q, i64 1
  %step = select i1 %flag, ptr %next, ptr %p
  br i1 %flag, label %again, label %exit
exit:
"""
memory(stack + carried + store + done)
memory(stack + carried + "  ret ptr %q\n", "returning stack address")
memory(stack + carried + release.replace("%p", "%step") + done, "free of stack allocation")
memory(stack + start + carried + end + read + done, dead)
memory(heap + carried + release + read + done, dead)
memory(heap + carried + release.replace("%p", "%step") + release + done, dead)
# Neither a foreign input nor a distinct allocation belongs to the seed.
# Do not assign the first owner's lifetime to the entire recurrence.
for seed in ["null", "%other"]:
    possible = carried.replace("ptr %next, ptr %p", "ptr %next, ptr " + seed)
    use = """  %present = icmp ne ptr %q, null
  br i1 %present, label %use, label %skip
use:
  %byte = load i8, ptr %q, align 1
  br label %skip
skip:
"""
    code = memory(heap + heap.replace("%p", "%other") + possible + use + done)
    assert "call void @__lispect_span(ptr %p, ptr %q" not in code

# Mutually dependent block parameters can alternate between two cursors
# into one object. No unresolved edge may create an extra lifetime.
pair = """  %start = getelementptr i8, ptr %p, i64 8
  br label %again
again:
  %q = phi ptr [ %p, %entry ], [ %other, %again ]
  %other = phi ptr [ %start, %entry ], [ %q, %again ]
  br i1 %flag, label %again, label %exit
exit:
"""
assert "call void @__lispect_span(ptr %p, ptr %q" in memory(stack + pair + read + done)
memory(heap + pair + release + read + done, dead)
encoded = """  %init = ptrtoint ptr %p to i64
  br label %again
again:
  %raw = phi i64 [ %init, %entry ], [ %bits, %again ]
  %q = inttoptr i64 %raw to ptr
  %next = getelementptr inbounds i8, ptr %q, i64 8
  %bits = ptrtoint ptr %next to i64
  br i1 %flag, label %again, label %exit
exit:
"""
assert "call void @__lispect_span(ptr %p, ptr %q" in memory(stack + encoded + read + done)
memory(heap + encoded + release + read + done, dead)
memory(stack + encoded + "  ret ptr %q\n", "returning stack address")
two_heaps = heap + heap.replace("%p", "%other") + diamond.replace("[ %p, %b ]", "[ %other, %b ]")
memory(two_heaps.replace("a:\n", "a:\n" + release) + read + done, dead)
memory(heap + heap.replace("%p", "%other") + release +
       "  %q = select i1 %flag, ptr %p, ptr %other\n" + store + done, dead)
memory(two_heaps + release.replace("%p", "%q") + read + done, dead)
memory(two_heaps + release.replace("%p", "%q") * 2 + done, dead)
two_stacks = two_heaps.replace(heap, stack).replace(heap.replace("%p", "%other"), stack.replace("%p", "%other"))
memory(two_stacks + "  ret ptr %q\n", "returning stack address")
memory(two_stacks + release.replace("%p", "%q") + done, "free of stack allocation")
print("Allocation bounds, address escape, branch and loop lifetimes passed")

# Reloading a pointer from memory must retain the allocation's identity.
# Exercise both reciprocal uses: freeing the reload invalidates the source,
# and freeing the source invalidates the reload.
cell = "  %cell = alloca [2 x ptr], align 8\n"
save = "  store ptr %p, ptr %cell, align 8\n"
load = "  %q = load ptr, ptr %cell, align 8\n"
spill = cell + save
memory(stack + spill + load + "  ret ptr %q\n", "returning stack address")
memory(heap + spill + release + load + read + done, dead)
memory(heap + spill + load + release.replace("%p", "%q") + release + done, dead)
memory(stack + start + spill + end + load + store + done, dead)
memory(stack + spill + load + "  call void @rpl_free(ptr %q)\n" + done, "free of stack allocation")
memory(heap + offset + cell + save.replace("%p,", "%q,") + load.replace("%q", "%r") +
       "  call void @rpl_free(ptr %r)\n" + done, "free of interior address")
memory(stack + cell + """  %bits = ptrtoint ptr %p to i64
  store i64 %bits, ptr %cell, align 8
  %copy = load i64, ptr %cell, align 8
  %q = inttoptr i64 %copy to ptr
  ret ptr %q
""", "returning stack address")
# Recompute an equivalent GEP and preserve independent field writes.
field = "  %field = getelementptr i8, ptr %cell, i64 8\n"
save_next = cell + field + save.replace("%cell", "%field")
load_next = field.replace("%field", "%again") + load.replace("%cell", "%again")
memory(heap + save_next + "  store i64 1, ptr %cell, align 8\n" + release + load_next + read + done, dead)
# Unknown and overlapping writes, opaque callees, lifetime reuse, and
# volatile accesses must invalidate a previously saved value.
for clobber in [
    "  %byte = getelementptr i8, ptr %cell, i64 7\n  store i8 0, ptr %byte, align 1\n",
    "  %idx = zext i1 %flag to i64\n  %byte = getelementptr i8, ptr %cell, i64 %idx\n"
    "  store i8 0, ptr %byte, align 1\n",
    "  call void @resize(ptr %cell)\n",
    "  call void @llvm.memset.p0.i64(ptr %cell, i8 0, i64 8, i1 false)\n",
    "  store volatile ptr null, ptr %cell, align 8\n",
]:
    memory(heap + spill + clobber + release + load + read + done)
memory(heap + spill + release + load.replace("load ptr", "load volatile ptr") + read + done)
memory(heap + cell + start.replace("%p", "%cell") + save + end.replace("%p", "%cell") +
       start.replace("%p", "%cell") + release + load + read + done)
# Join only identical stores on all incoming paths; never take the first
# path when the other path overwrites the cell.
branches = """  br i1 %flag, label %left, label %right
left:
  br label %join
right:
  br label %join
join:
"""
memory(heap + spill + branches + release + load + read + done, dead)
memory(heap + spill + branches.replace("right:\n", "right:\n  store ptr null, ptr %cell, align 8\n") +
       release + load + read + done)
memory(heap + spill + branches.replace("left:\n", "left:\n" + release) + load + read + done, dead)
memory(stack + spill + """  br label %loop
loop:
  %q = load ptr, ptr %cell, align 8
  store ptr null, ptr %cell, align 8
  br i1 %flag, label %loop, label %out
out:
  ret ptr %q
""")
# Copy complete fields, including an overlapping move. A partial copy
# cannot preserve an old destination or justify a new pointer.
other_cell = "  %dest = alloca [2 x ptr], align 8\n"
transfer = "  call void @llvm.memcpy.p0.p0.i64(ptr %dest, ptr %cell, i64 16, i1 false)\n"
copied = load_next.replace("%cell", "%dest")
memory(heap + save_next + other_cell + transfer + release + copied + read + done, dead)
memory(stack + save_next + other_cell + transfer + copied + "  ret ptr %q\n", "returning stack address")
for change in [transfer.replace("16", "15"), transfer.replace("false", "true")]:
    memory(heap + save_next + other_cell + change + release + copied + read + done)
memory(heap + spill + other_cell + transfer.replace("16", "7").replace("%dest, ptr %cell", "%cell, ptr %dest")
       + release + load + read + done)
memory(heap + spill + field +
       "  call void @llvm.memmove.p0.p0.i64(ptr %field, ptr %cell, i64 8, i1 false)\n" +
       release + load_next + read + done, dead)
overlap = """  %slots = alloca [3 x ptr], align 8
  %mid = getelementptr i8, ptr %slots, i64 8
  store ptr %p, ptr %mid, align 8
  call void @llvm.memmove.p0.p0.i64(ptr %mid, ptr %slots, i64 16, i1 false)
  %last = getelementptr i8, ptr %slots, i64 16
  %q = load ptr, ptr %last, align 8
"""
memory(heap + overlap + release + read + done, dead)
memory(heap + spill + field +
       "  call void @llvm.memset.p0.i64(ptr %field, i8 0, i64 8, i1 false)\n" +
       release + load + read + done, dead)
# Host byte counts must be checked even if the pointer crossed memory.
for call in [
        "ptr @make_string(ptr %q, i64 17)",
        "ptr @make_unibyte_string(ptr %q, i64 17)",
        "ptr @make_multibyte_string(ptr %q, i64 2, i64 17)",
        "ptr @make_string_from_bytes(ptr %q, i64 2, i64 17)",
        "ptr @memchr(ptr %q, i32 0, i64 17)",
        "i32 @memcmp(ptr %q, ptr %cell, i64 17)",
        "i32 @bcmp(ptr %cell, ptr %q, i64 17)"]:
    memory(stack + spill + load + f"  %result = call {call}\n" + done, bounds)
memory(heap + spill + release + load +
       "  %result = call ptr @make_string(ptr %q, i64 1)\n" + done, dead)
memory(stack + spill + load + "  %result = call ptr @make_multibyte_string(ptr %q, i64 17, i64 8)\n" + done)
print("Spilled pointer bounds, ownership, clobbers and branch joins passed")

guarded = """source_filename = "bounds.c"
""" + records + """declare ptr @malloc(i64)
define void @record_access(i64 %n, i64 %i) {
entry:
  %table = alloca %Outer, i64 %n, align 8
  %inner = getelementptr inbounds %Outer, ptr %table, i64 %i, i32 1, i64 1
  store volatile %Inner zeroinitializer, ptr %inner, align 8
  %v = load volatile %Inner, ptr %inner, align 8
  ret void
}
declare void @free(ptr)
declare void @rpl_free(ptr)
declare ptr @make_multibyte_string(ptr, i64, i64)
declare i32 @memcmp(ptr, ptr, i64)
declare void @llvm.memcpy.p0.p0.i64(ptr, ptr, i64, i1 immarg)
declare ptr @calloc(i64, i64)
define void @either(i64 %k, i64 %n, i64 %i, i64 %drop) {
entry:
  %flag = icmp eq i64 %k, 0
  br i1 %flag, label %local, label %dynamic
local:
  %buf = alloca [4 x i8], align 4
  br label %join
dynamic:
  %alloc = call ptr @calloc(i64 %n, i64 2)
  br label %join
join:
  %p = phi ptr [ %buf, %local ], [ %alloc, %dynamic ]
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  store volatile i8 9, ptr %q, align 1
  %dispose = icmp ne i64 %drop, 0
  br i1 %dispose, label %release, label %done
release:
  call void @free(ptr %p)
  br label %done
done:
  ret void
}
define void @choice(i64 %k, i64 %i) {
entry:
  %small = alloca [4 x i8], align 4
  %large = alloca [16 x i8], align 8
  %flag = icmp eq i64 %k, 0
  %p = select i1 %flag, ptr %small, ptr %large
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  store volatile i8 9, ptr %q, align 1
  ret void
}
define void @walk(i64 %n, i64 %stride, i64 %last) {
entry:
  %base = call ptr @malloc(i64 %n)
  br label %loop
loop:
  %p = phi ptr [ %base, %entry ], [ %step, %loop ]
  %i = phi i64 [ 0, %entry ], [ %inc, %loop ]
  store volatile i8 9, ptr %p, align 1
  %step = getelementptr inbounds i8, ptr %p, i64 %stride
  %inc = add i64 %i, 1
  %more = icmp ult i64 %i, %last
  br i1 %more, label %loop, label %exit
exit:
  call void @free(ptr %base)
  ret void
}
define i8 @checked(i64 %i) {
entry:
  %p = alloca [8 x i8], align 8
  %q = getelementptr inbounds [8 x i8], ptr %p, i64 0, i64 %i
  store volatile i8 42, ptr %q, align 1
  %v = load volatile i8, ptr %q, align 1
  ret i8 %v
}
define void @copy_bytes(i64 %n, i64 %i) {
entry:
  %p = alloca [8 x i8], align 8
  %q = alloca [16 x i8], align 8
  %dest = getelementptr inbounds i8, ptr %q, i64 %i
  call void @llvm.memcpy.p0.p0.i64(ptr %dest, ptr %p, i64 %n, i1 true)
  ret void
}
define void @heap_bytes(i64 %n, i64 %i) {
entry:
  %p = call ptr @malloc(i64 %n)
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  store volatile i8 7, ptr %q, align 1
  call void @free(ptr %p)
  ret void
}
define void @reloaded(i64 %n, i64 %i, i64 %bytes) {
entry:
  %slot = alloca ptr, align 8
  %p = call ptr @malloc(i64 %n)
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  store ptr %q, ptr %slot, align 8
  br label %next
next:
  %data = load ptr, ptr %slot, align 8
  %value = call ptr @make_multibyte_string(ptr %data, i64 1, i64 %bytes)
  call void @free(ptr %p)
  ret void
}
define void @compare(i64 %i, i64 %j, i64 %n) {
entry:
  %a = alloca [8 x i8], align 1
  %b = alloca [12 x i8], align 1
  store [8 x i8] zeroinitializer, ptr %a, align 1
  store [12 x i8] zeroinitializer, ptr %b, align 1
  %left = getelementptr inbounds i8, ptr %a, i64 %i
  %right = getelementptr inbounds i8, ptr %b, i64 %j
  %v = call i32 @memcmp(ptr %left, ptr %right, i64 %n)
  ret void
}
define void @reloaded_drop(i64 %i) {
entry:
  %slot = alloca ptr, align 8
  %p = call ptr @malloc(i64 32)
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  store ptr %q, ptr %slot, align 8
  %loaded = load ptr, ptr %slot, align 8
  call void @rpl_free(ptr %loaded)
  ret void
}
define void @tagged(i32 %i) {
entry:
  %p = alloca [16 x i8], align 8
  %a = ptrtoint ptr %p to i64
  %step = sext i32 %i to i64
  %b = add nuw nsw i64 %step, %a
  %tag = or disjoint i64 %b, 4
  %next = and i64 %tag, -8
  %q = inttoptr i64 %next to ptr
  store volatile i64 42, ptr %q, align 8
  ret void
}
define void @drop(i64 %i) {
entry:
  %p = call ptr @malloc(i64 32)
  %q = getelementptr inbounds i8, ptr %p, i64 %i
  call void @free(ptr %q)
  ret void
}
"""
# Replay the same branch and release cases through word-sized addresses.
words = guarded[guarded.index("define void @either("):guarded.index("define void @walk(")]
words = words.replace("@either(", "@either_word(").replace("@choice(", "@choice_word(")
words = words.replace("  br label %join\ndynamic:", "  %a = ptrtoint ptr %buf to i64\n  br label %join\ndynamic:")
words = words.replace("  br label %join\njoin:", "  %b = ptrtoint ptr %alloc to i64\n  br label %join\njoin:")
words = words.replace("  %p = phi ptr [ %buf, %local ], [ %alloc, %dynamic ]",
                      "  %word = phi i64 [ %a, %local ], [ %b, %dynamic ]\n  %p = inttoptr i64 %word to ptr")
words = words.replace("  %p = select i1 %flag, ptr %small, ptr %large", """  %a = ptrtoint ptr %small to i64
  %b = ptrtoint ptr %large to i64
  %word = select i1 %flag, i64 %a, i64 %b
  %p = inttoptr i64 %word to ptr""")
guarded += words + """declare ptr @xpalloc(ptr, ptr, i64, i64, i64)
declare ptr @xnrealloc(ptr, i64, i64)
define void @grow(i64 %i, i64 %j, i64 %n, i64 %w) {
entry:
  %count = alloca i64, align 8
  store i64 0, ptr %count, align 8
  %p = call ptr @xpalloc(ptr null, ptr %count, i64 1, i64 -1, i64 4)
  store i64 1000, ptr %count, align 8
  %q = getelementptr i8, ptr %p, i64 %i
  store volatile i8 1, ptr %q, align 1
  %r = call ptr @xnrealloc(ptr %p, i64 %n, i64 %w)
  %field = getelementptr i8, ptr %r, i64 %j
  store volatile i8 2, ptr %field, align 1
  call void @free(ptr %r)
  ret void
}
"""
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    ir = root / "guards.ll"
    ir.write_text(guarded)
    driver["translate"](str(compiler), ir)
    native = root / "guards.native.ll"
    code = native.read_text()
    assert code.count("call void @__lispect_span(") == 19
    assert code.count("call void @__lispect_span(ptr %table, ptr %inner, i64 %n, i64 64, i64 24)") == 2
    runpy.run_path("tests/emacs-layout.py")["check"](root / "guards.lisp", code)
    assert "call void @__lispect_span(ptr %p, ptr %q, i64 %lp.capacity.5, i64 4, i64 1)" in code
    assert "call void @__lispect_span(ptr %r, ptr %field, i64 %n, i64 %w, i64 1)" in code
    assert "call void @__lispect_tag(i64 %b, i64 4)" in code
    assert "%b = add i64 %step, %a" in code
    reverse = code.replace("tag(i64 %b, i64 4)", "tag(i64 4, i64 %b)")
    driver["verify"](guarded.replace("or disjoint i64 %b, 4", "or disjoint i64 4, %b"),
                     reverse.replace("or disjoint i64 %b, 4", "or disjoint i64 4, %b"))
    assert "call void @__lispect_span(ptr %p, ptr %data, i64 %n, i64 1, i64 %bytes)" in code
    assert "call void @__lispect_drop(ptr %p, ptr %loaded, i64 1)" in code
    assert "call void @__lispect_span(ptr %base, ptr %p, i64 %n, i64 1, i64 1)" in code
    assert code.count("call void @__lispect_drop(") == 4
    assert code.count(" = phi i64 ") == 8
    assert code.count(" = select i1 %flag, i64 ") == 7
    assert "getelementptr inbounds" not in code
    for changed in [code.replace("  %lp.capacity.5 = load i64, ptr %count, align 1\n", ""),
                    code.replace("load i64, ptr %count, align 1", "load i64, ptr %p, align 1"),
                    code.replace("@__lispect_tag(i64 %b, i64 4)", "@__lispect_tag(i64 %a, i64 4)"),
                    code.replace("%overlap = and", "%overlap = or"),
                    code.replace("i64 1, i64 %bytes)", "i64 1, i64 1)", 1),
                    code.replace("ptr %b, ptr %right", "ptr %b, ptr %left", 1),
                    code.replace("phi i64 [ 4, %local ]", "phi i64 [ 4, %dynamic ]", 1),
                    code.replace("select i1 %flag, i64", "select i1 %other, i64", 1),
                    code.replace("icmp ule", "icmp uge", 1),
                    code.replace("ptr %q, i64 8, i64 1", "ptr %q, i32 8, i64 1", 1),
                    code.replace("ptr %base, ptr %p, i64 %n", "ptr %base, ptr %base, i64 %n", 1),
                    code.replace("ptr %p, i64 %n, i64 1, i64 1)", "ptr %p, i64 %n, i64 1, i64 0)", 1),
                    code.replace("store volatile i8 42", "store volatile i8 43")]:
        try:
            driver["verify"](guarded, changed)
        except ValueError:
            continue
        raise AssertionError("accepted changed instrumentation or instruction")
    # Call the private deallocation check with a null result, independent
    # of malloc(0) semantics and overcommit on the host.
    with native.open("a") as probe:
        probe.write("""
define void @null_drop() {
entry:
  call void @__lispect_drop(ptr null, ptr null, i64 1)
  ret void
}
""")
    (root / "main.c").write_text("""
#include <assert.h>
#include <stdlib.h>
#include <signal.h>
extern unsigned char checked(long);
extern void null_drop(void), tagged(int);
extern void reloaded(long, long, long), compare(long, long, long), reloaded_drop(long);
void *make_multibyte_string(void *p, long chars, long bytes) { return p; }
void rpl_free(void *p) { free(p); }
extern void walk(long, long, long);
extern void grow(long, long, long, long), record_access(long, long);
void *xpalloc(void *p, long *count, long inc, long limit, long width) {
  *count = 3;
  return realloc(p, *count * width);
}
void *xnrealloc(void *p, long n, long w) { return realloc(p, n * w); }
extern void either_word(long, long, long, long), choice_word(long, long);
extern void either(long, long, long, long), choice(long, long);
extern void copy_bytes(long, long), heap_bytes(long, long), drop(long);
static void trapped(int signal_number) { _Exit(72); }
int main(int argc, char **argv) {
  signal(SIGTRAP, trapped);
  signal(SIGILL, trapped);
  switch (atoi(argv[1])) {
  case 0: record_access(2, 1); grow(11, 7, 2, 4); tagged(0); tagged(8); reloaded(16,8,8); reloaded(16,16,0); compare(0,4,8); reloaded_drop(0);
          null_drop(); assert(checked(0) == 42 && checked(7) == 42);
          copy_bytes(0,16); copy_bytes(8,8); heap_bytes(8,7); drop(0);
          either_word(0,0,3,0); either_word(1,7,13,1); choice_word(0,3); choice_word(1,15);
          either(0,0,3,0); either(1,7,13,1);
          choice(0,3); choice(1,15); walk(8,1,7); walk(7,2,3); break;
  case 1: checked(-1); break;
  case 2: checked(8); break;
  case 3: copy_bytes(9,0); break;
  case 4: copy_bytes(8,9); break;
  case 5: copy_bytes(-1,0); break;
  case 6: heap_bytes(8,8); break;
  case 7: drop(1); break;
  case 8: either(0,99,4,0); break;
  case 9: either(1,7,14,1); break;
  case 10: either(0,7,0,1); break;
  case 11: choice(0,4); break;
  case 12: choice(1,16); break;
  case 13: walk(8,1,8); break;
  case 14: walk(8,-1,1); break;
  case 15: walk(7,2,4); break;
  case 16: reloaded(16,8,9); break;
  case 17: reloaded(16,-1,1); break;
  case 18: compare(1,0,8); break;
  case 19: compare(0,5,8); break;
  case 20: reloaded_drop(1); break;
  case 21: tagged(4); break;
  case 22: tagged(16); break;
  case 23: tagged(-8); break;
  case 24: either_word(0,99,4,0); break;
  case 25: either_word(1,7,14,1); break;
  case 26: either_word(0,7,0,1); break;
  case 27: choice_word(0,4); break;
  case 28: choice_word(1,16); break;
  case 29: grow(12, 0, 2, 4); break;
  case 30: grow(0, 8, 2, 4); break;
  case 31: grow(-1, 0, 2, 4); break;
  case 32: record_access(2, 2); break;
  case 33: record_access(1, -1); break;
  }
  return 0;
}
""")
    for opt in ["-O0", "-O3"]:
        subprocess.run(["clang", opt, "-Xclang", "-llvm-verify-each", "-Wno-override-module",
                        native, "main.c", "-o", "probe"], cwd=root, check=True)
        for case in range(34):
            result = subprocess.run([root / "probe", str(case)], cwd=root)
            assert result.returncode == (72 if case else 0), (opt, case, result)
print("Dynamic stack, heap, copy and deallocation guards passed at -O0 and -O3")
