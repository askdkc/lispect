"""Regenerate native code without a C checkout and exercise failure cases."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

driver = runpy.run_path("tools/emacs-unit.py")
compiler = Path(sys.argv[1]).resolve()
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


def memory(body, reason=None):
    """Check imported SSA before any native code is emitted or executed."""
    header = "define ptr @probe(i1 %flag) {"
    source = driver["Function"](header, "entry:\n" + body, {}).source()
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp, "memory.lisp")
        path.write_text(source)
        result = subprocess.run([compiler, path], capture_output=True, text=True)
        if reason is None:
            assert result.returncode == 0, (source, result.stderr)
        else:
            assert result.returncode > 0 and "unit: " + reason in result.stderr, (source, result)
            assert not result.stdout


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
print("Allocation bounds, address escape, branch and loop lifetimes passed")
