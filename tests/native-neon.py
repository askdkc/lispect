"""Exercise checked ARM64 byte vectors without using Clang to compile the test module."""
import ctypes as ct
import operator
from pathlib import Path
import random
import runpy
import subprocess
import sys
import tempfile

unit = Path(sys.argv[1]).resolve()
native = runpy.run_path("tools/native-unit.py")
empty = {"PATH": "/nonexistent"}
V, D, M = "<16 x i8>", "<8 x i8>", "<16 x i1>"
table = [255, 69, 0, 8, 127, 128, 91, 10, 151, 249, 14, 30, 1, 9, 82, 201]
predicates = {"eq": operator.eq, "ne": operator.ne, "ult": operator.lt, "ule": operator.le,
              "ugt": operator.gt, "uge": operator.ge, "slt": operator.lt, "sle": operator.le,
              "sgt": operator.gt, "sge": operator.ge}
mask64 = (1 << 64) - 1
rbit = '''define i64 @reverse(i64 %x) {
entry:
  %r = tail call i64 asm "rbit $0, $1", "=r,r"(i64 %x)
  ret i64 %r
}
'''
invariant = '''declare ptr @llvm.invariant.start.p0(i64, ptr)
define ptr @marker(ptr %p) {
entry:
  %tag = call ptr @llvm.invariant.start.p0(i64 4, ptr %p)
  ret ptr %p
}
'''


def vector(bits, values):
    return "<" + ", ".join(f"i{bits} {n}" for n in values) + ">"


def widening_examples():
    lines = []
    for bits in (8, 16, 32):
        n = 128 // bits
        vec, out = f"<{n} x i{bits}>", f"<{n//2} x i{2*bits}>"
        fn = f"@llvm.aarch64.neon.uaddlp.v{n//2}i{2*bits}.v{n}i{bits}"
        lines.append(f"""declare {out} {fn}({vec})
define void @widen_{bits}(ptr %p, ptr %dst) {{
entry:
  %a = load {vec}, ptr %p, align 1
  %b = call {out} {fn}({vec} %a)
  store {out} %b, ptr %dst, align 1
  ret void
}}
""")
    return "".join(lines) + f"""declare {V} @llvm.aarch64.neon.uabd.v16i8({V}, {V})
define void @abs_bytes(ptr %p, ptr %q, ptr %dst) {{
entry:
  %a = load {V}, ptr %p, align 1
  %b = load {V}, ptr %q, align 1
  %v = call {V} @llvm.aarch64.neon.uabd.v16i8({V} %a, {V} %b)
  store {V} %v, ptr %dst, align 1
  ret void
}}
"""


def widening_results(lib):
    rng = random.Random(443)
    for i in range(4096):
        sample = [0, (1 << 128)-1, 1 << 127][i] if i < 3 else rng.getrandbits(128)
        a, b = sample.to_bytes(16, "little"), rng.getrandbits(128).to_bytes(16, "little")
        buf = ct.create_string_buffer(18)
        for size in (1, 2, 4):
            fn = getattr(lib, f"widen_{size*8}")
            src = ct.create_string_buffer(b"." + a)
            fn(ct.byref(src, 1), ct.byref(buf, 1))
            words = [int.from_bytes(a[j:j+size], "little") for j in range(0, 16, size)]
            expected = b"".join((l+r).to_bytes(2*size, "little") for l, r in zip(words[::2], words[1::2]))
            assert buf.raw == b"\0" + expected + b"\0", (i, size)
        lib.abs_bytes(a, b, ct.byref(buf, 1))
        assert buf.raw == b"\0" + bytes(abs(x-y) for x, y in zip(a, b)) + b"\0"
    print("122880 widened pair sums and unsigned absolute differences passed")


def dispatch_examples():
    functions = ['declare i64 @llvm.ctpop.i64(i64)']
    for width, lanes in ((32, 4), (64, 2)):
        ty = f"i{width}"
        vt = f"<{lanes} x {ty}>"
        for lane in range(lanes):
            functions.append(f"""define {ty} @extract_{width}_{lane}(ptr %p, {ty} %x) {{
entry:
  %v = load {vt}, ptr %p, align 1
  %a = extractelement {vt} %v, i32 {lane}
  %b = xor {ty} %a, %x
  ret {ty} %b
}}""")
        # Vector extraction takes the framed path. A reversed SUB must
        # keep its operand order.
        for shift in ("lshr", "shl"):
            for op in ("and", "or", "xor", "add", "sub"):
                for first in (0, 1):
                    lhs, rhs = ("%v", "%x") if first else ("%x", "%v")
                    functions.append(f"""define {ty} @{op}_{width}_{shift}_{first}(ptr %p, {ty} %x) {{
entry:
  %packed = load {vt}, ptr %p, align 1
  %a = extractelement {vt} %packed, i32 0
  %v = {shift} {ty} %a, {width//2-1}
  %r = {op} {ty} {lhs}, {rhs}
  ret {ty} %r
}}""")
    for index in ("i64", "i32"):
        extend = "" if index == "i64" else "  %wide = zext i32 %idx to i64\n"
        k = "%idx" if index == "i64" else "%wide"
        functions.append(f"""define i64 @lookup_{index}(ptr %p, {index} %idx) {{
entry:
{extend}  %addr = getelementptr {D}, ptr %p, i64 {k}
  %a = load {D}, ptr %addr, align 1
  %sum = add {D} %a, splat (i8 5)
  %x = bitcast {D} %sum to i64
  ret i64 %x
}}""")
    for mode, args, mid, value in (
            ("free", "", "", "%n"),
            ("pop", "", "  %k = call i64 @llvm.ctpop.i64(i64 %i)\n", "%k"),
            ("float", ", double %scale", "  %fp = fadd double %scale, %scale\n  %k = bitcast double %fp to i64\n", "%k"),
            ("call", ", ptr %dst", "  call void @overwrite(ptr %dst)\n", "%n")):
        stages = []
        for j in range(7):
            op = "xor" if j % 2 else "add"
            stages.append(f"  %v{j+1} = {op} {V} %v{j}, {vector(8, table[j:]+table[:j])}\n")
        functions.append(f"""define i64 @tables_{mode}(ptr %x, ptr %out, i64 %n{args}) {{
entry:
  br label %loop
loop:
  %i = phi i64 [ %n, %entry ], [ %dec, %loop ]
  %acc = phi i64 [ 0, %entry ], [ %r, %loop ]
  %p = phi ptr [ %x, %entry ], [ %p1, %loop ]
  %v0 = load {V}, ptr %p, align 1
{''.join(stages[:4])}{mid}{''.join(stages[4:])}  store {V} %v7, ptr %out, align 1
  %p1 = getelementptr i8, ptr %p, i64 16
  %r = add i64 %acc, {value}
  %dec = sub i64 %i, 1
  %more = icmp ne i64 %dec, 0
  br i1 %more, label %loop, label %done
done:
  ret i64 %r
}}""")
    return "\n".join(functions)+"\n"


def check_dispatch(lib, code):
    import mmap
    import re
    p, u64 = ct.c_void_p, ct.c_uint64
    rng = random.Random(3501)
    ops = dict(add=operator.add, sub=operator.sub, xor=operator.xor, or_=operator.or_, and_=operator.and_)
    # The function bodies are checked in addition to the numerical
    # oracle. In particular, guard-page success alone could mean fallback.
    def body(symbol):
        return code.split("_" + symbol + ":\n", 1)[1].split("\n_", 1)[0]

    for bits in (32, 64):
        ty = ct.c_uint32 if bits == 32 else u64
        mask = (1 << bits) - 1
        for lane in range(128 // bits):
            name = f"extract_{bits}_{lane}"
            assert ("mov.s" if bits == 32 else "mov.d") in body(name)
            fn = getattr(lib, name)
            fn.argtypes, fn.restype = (p, ty), ty
            for _ in range(128):
                packed = rng.getrandbits(128)
                arg = rng.getrandbits(bits)
                assert fn(packed.to_bytes(16, "little"), arg) == arg ^ ((packed >> (lane*bits)) & mask)
        for shift in ("lshr", "shl"):
            n = bits//2 - 1
            suffix = ("lsl" if shift == "shl" else "lsr") + f" #{n}"
            for label, op in ops.items():
                for first in (0, 1):
                    name = f"{label.rstrip('_')}_{bits}_{shift}_{first}"
                    assert (suffix in body(name)) == (not first or label != "sub"), name
                    fn = getattr(lib, name)
                    fn.argtypes, fn.restype = (p, ty), ty
                    for i in range(128):
                        word = rng.getrandbits(bits) if i > 2 else (0, mask, 1 << (bits-1))[i]
                        arg = rng.getrandbits(bits)
                        shifted = (word << n) & mask if shift == "shl" else word >> n
                        expected = op(shifted, arg) if first else op(arg, shifted)
                        assert fn(word.to_bytes(16, "little"), arg) == (expected & mask), (name, word, arg)
    # D, never Q, even at the final aligned or unaligned entry.
    page = mmap.PAGESIZE
    with mmap.mmap(-1, 2 * page) as m:
        start = ct.addressof(ct.c_char.from_buffer(m))
        protect = ct.CDLL(None).mprotect
        protect.argtypes, protect.restype = (p, ct.c_size_t, ct.c_int), ct.c_int
        m[:page] = bytes(i & 255 for i in range(page))
        assert protect(start + page, page, 0) == 0
        try:
            for name, ty in (("lookup_i32", ct.c_uint32), ("lookup_i64", u64)):
                assert re.search(r"ldr\s+d\d+, \[x\d+, x\d+, lsl #3\]", body(name))
                fn = getattr(lib, name)
                fn.argtypes, fn.restype = (p, ty), u64
                for i in range(8, page+1):
                    idx = (i - 8) // 8
                    off = page - i + idx*8
                    val = bytes((x + 5) & 255 for x in m[off:off+8])
                    assert fn(start + page - i, idx) == int.from_bytes(val, "little")
        finally:
            assert protect(start + page, page, mmap.PROT_READ | mmap.PROT_WRITE) == 0

    for mode in ("free", "pop", "float", "call"):
        name = "tables_" + mode
        assert len(re.findall(r"ldr\s+q[012],", body(name))) == (3 if mode == "free" else 0), mode
        fn = getattr(lib, name)
        fn.argtypes = [p, p, u64] + {"float": [ct.c_double], "call": [p]}.get(mode, [])
        fn.restype = u64
        out = ct.create_string_buffer(16)
        scratch = ct.create_string_buffer(16)
        for n in range(1, 41):
            buf = bytes(rng.getrandbits(8) for _ in range(n*16))
            v = buf[-16:]
            for j in range(7):
                op = operator.xor if j % 2 else operator.add
                v = bytes(op(c, table[(j+i) % 16]) & 255 for i, c in enumerate(v))
            expected = n**2
            if mode == "float":
                expected = n * 0x4000000000000000  # bits of 1.0 + 1.0
            if mode == "pop":
                expected = sum(bin(i).count("1") for i in range(1, n+1))
            scratch.raw = b"." * 16
            extra = {"float": [1.0], "call": [scratch]}.get(mode, [])
            assert fn(buf, out, n, *extra) == (expected & mask64), (mode, n)
            assert out.raw == v and scratch.raw == (bytes(16) if mode == "call" else b"."*16), (mode, n)
    print(f"768 extracts, 5120 shifted operations, {2*(page-7)} bounded D loads and 160 table loops passed")


def fixture():
    declarations = f"""declare {V} @llvm.aarch64.neon.tbl1.v16i8({V}, {V})
declare {D} @llvm.aarch64.neon.tbl1.v8i8({V}, {D})
declare {V} @llvm.aarch64.neon.uqsub.v16i8({V}, {V})
declare {V} @llvm.aarch64.neon.addp.v16i8({V}, {V})
declare {D} @llvm.ctpop.v8i8({D})
declare {V} @llvm.ctpop.v16i8({V})
declare i8 @llvm.vector.reduce.add.v8i8({D})
declare i8 @llvm.vector.reduce.umax.v16i8({V})
declare i64 @llvm.ctlz.i64(i64, i1 immarg)
declare void @overwrite(ptr)
"""
    functions = [declarations, rbit, invariant, f"""define i64 @high(i64 %x, i64 %y) {{
entry:
  %a = zext i64 %x to i128
  %b = zext i64 %y to i128
  %mul = mul nuw i128 %a, %b
  %shr = lshr i128 %mul, 64
  %r = trunc i128 %shr to i64
  ret i64 %r
}}
define i64 @leading(i64 %x) {{
entry:
  %r = tail call range(i64 0, 65) i64 @llvm.ctlz.i64(i64 %x, i1 false)
  ret i64 %r
}}
define i64 @bytes(ptr %x, ptr %y, ptr %result) {{
entry:
  %a = load {V}, ptr %x, align 1
  %b = load {V}, ptr %y, align 1
  %shuf = shufflevector {V} %a, {V} %b, <16 x i32> {vector(32, range(13, 29))}
  %shift = lshr {V} %shuf, splat (i8 4)
  %tab = call {V} @llvm.aarch64.neon.tbl1.v16i8({V} {vector(8, table)}, {V} %shift)
  %diff = call {V} @llvm.aarch64.neon.uqsub.v16i8({V} %tab, {V} %b)
  %cnt = call {V} @llvm.ctpop.v16i8({V} %a)
  %pair = call {V} @llvm.aarch64.neon.addp.v16i8({V} %diff, {V} %cnt)
  store {V} %pair, ptr %result, align 1
  %out8 = getelementptr i8, ptr %result, i64 16
  %short = load {D}, ptr %y, align 1
  %index = add {D} %short, splat (i8 8)
  %t = call {D} @llvm.aarch64.neon.tbl1.v8i8({V} %a, {D} %index)
  store {D} %t, ptr %out8, align 1
  %bits = call {D} @llvm.ctpop.v8i8({D} %t)
  %sum = call i8 @llvm.vector.reduce.add.v8i8({D} %bits)
  %max = call i8 @llvm.vector.reduce.umax.v16i8({V} %b)
  %wide = zext i8 %sum to i64
  %m = zext i8 %max to i64
  %msb = shl i64 %m, 8
  %r = or i64 %msb, %wide
  ret i64 %r
}}
define void @swap(ptr %x, ptr %y, ptr %out, i64 %n) {{
entry:
  %a = load {V}, ptr %x, align 1
  %b = load {V}, ptr %y, align 1
  br label %loop
loop:
  %left = phi {V} [ %a, %entry ], [ %right, %loop ]
  %right = phi {V} [ %b, %entry ], [ %left, %loop ]
  %i = phi i64 [ %n, %entry ], [ %dec, %loop ]
  %dec = sub i64 %i, 1
  %more = icmp ne i64 %dec, 0
  br i1 %more, label %loop, label %exit
exit:
  %v = sub {V} %left, %right
  store {V} %v, ptr %out, align 1
  ret void
}}
define void @call_barrier(ptr %x, ptr %y, ptr %out) {{
entry:
  %a = load volatile {V}, ptr %x, align 1
  %b = load {V}, ptr %y, align 1
  %k = xor {V} %b, {vector(8, table)}
  %c = icmp ult {V} %a, %b
  call void @overwrite(ptr %x)
  %v = select {M} %c, {V} %a, {V} %k
  %res = xor {V} %v, {vector(8, table)}
  store {V} %res, ptr %out, align 1
  ret void
}}
"""]
    for width in (32, 64):
        ty = f"<{128//width} x i{width}>"
        functions.append(f"""define void @words{width}(ptr %x, ptr %y, ptr %out, i64 %n) {{
entry:
  %a = load {ty}, ptr %x, align 1
  %b = load {ty}, ptr %y, align 1
  br label %loop
loop:
  %left = phi {ty} [ %a, %entry ], [ %right, %loop ]
  %right = phi {ty} [ %b, %entry ], [ %sum, %loop ]
  %i = phi i64 [ %n, %entry ], [ %dec, %loop ]
  %sum = add {ty} %left, %right
  %dec = sub i64 %i, 1
  %more = icmp ne i64 %dec, 0
  br i1 %more, label %loop, label %exit
exit:
  store {ty} %sum, ptr %out, align 1
  ret void
}}
""")
    for cast, operation, shift in (("zext", "mul", 1), ("sext", "mul", 1), ("zext", "add", 64),
                                   ("sext", "add", 64), ("sext", "mul", 64), ("sext", "add", 33)):
        functions.append(f"""define i64 @{cast}_{operation}_{shift}(i64 %x, i64 %y) {{
entry:
  %a = {cast} i64 %x to i65
  %b = {cast} i64 %y to i65
  %m = {operation} i65 %a, %b
  %s = lshr i65 %m, {shift}
  %v = trunc i65 %s to i64
  ret i64 %v
}}
""")
    functions.append(f"""define void @pinned(ptr %x, ptr %out, i64 %n) {{
entry:
  br label %loop
loop:
  %p = phi ptr [ %x, %entry ], [ %p1, %loop ]
  %i = phi i64 [ %n, %entry ], [ %dec, %loop ]
  %acc = phi {V} [ zeroinitializer, %entry ], [ %sum, %loop ]
  %z = load {V}, ptr %p, align 1
  %v = xor {V} %z, {vector(8, table)}
  %sum = add {V} %v, %acc
  %dec = sub i64 %i, 1
  %p1 = getelementptr i8, ptr %p, i64 16
  %more = icmp ne i64 %dec, 0
  br i1 %more, label %loop, label %exit
exit:
  store {V} %sum, ptr %out, align 1
  ret void
}}
define void @late_clobber(ptr %x, ptr %out, i64 %n) {{
entry:
  br label %loop
loop:
  %i = phi i64 [ %n, %entry ], [ %dec, %clobber ]
  %a = load {V}, ptr %x, align 1
  %b = xor {V} %a, {vector(8, table)}
  %more = icmp ugt i64 %i, 1
  br i1 %more, label %clobber, label %done
clobber:
  call void @overwrite(ptr %x)
  %dec = sub i64 %i, 1
  br label %loop
done:
  store {V} %b, ptr %out, align 1
  ret void
}}
define i64 @paired(i64 %x, i64 %y) {{
entry:
  %less = icmp ult i64 %x, %y
  %min = select i1 %less, i64 %x, i64 %y
  %max = select i1 %less, i64 %y, i64 %x
  %r = sub i64 %max, %min
  ret i64 %r
}}
""")
    for pred in predicates:
        functions.append(f"""define void @test_{pred}(ptr %x, ptr %y, ptr %out) {{
entry:
  %a = load {V}, ptr %x, align 1
  %b = load {V}, ptr %y, align 1
  %c = icmp {pred} {V} %a, %b
  %r = select {M} %c, {V} %a, {V} %b
  store {V} %r, ptr %out, align 1
  ret void
}}
""")
    masks = {0, mask64, 0x1122ff33ee006699}
    for width in (2, 4, 8, 16, 32, 64):
        for length in {1, width // 2, width - 1}:
            for start in {0, 1, width - 1, width // 2}:
                run = ((1 << length) - 1) << start
                part = (run | (run >> width)) & ((1 << width) - 1)
                masks.add(sum(part << i for i in range(0, 64, width)))
    for i, mask in enumerate(sorted(masks)):
        val = mask if mask < 1 << 63 else mask - (1 << 64)
        functions.append(f"""define i64 @mask_{i}(i64 %x) {{
entry:
  %v = xor i64 %x, {val}
  ret i64 %v
}}
""")
    return "".join(functions), sorted(masks)


def translate(text):
    return subprocess.run([unit, "--import-checked"], input=text.encode(),
                          capture_output=True, env=empty)


def assemble(text, out):
    packet = translate(text)
    if packet.returncode:
        raise ValueError(packet.stderr)
    lir, _, _ = native["checked_module"](text, Path("neon.ll"), packet.stdout)
    return subprocess.run([unit, "--unit", "-", out], input=lir, capture_output=True, env=empty)


def expect_rejection(text):
    imp = translate(text)
    if imp.returncode == 0:
        obj = assemble(text, "-")
        assert obj.returncode > 0 and obj.stderr, obj.returncode
    else:
        assert imp.returncode > 0 and imp.stderr


def run(lib, masks):
    u64 = ct.c_uint64
    rng = random.Random(866)
    for name, nargs in (("reverse", 1), ("high", 2), ("leading", 1)):
        proc = getattr(lib, name)
        proc.restype = u64
        proc.argtypes = [u64] * nargs
    for i, mask in enumerate(masks):
        proc = getattr(lib, f"mask_{i}")
        proc.restype, proc.argtypes = u64, [u64]
        for x in [0, 1, mask64, rng.getrandbits(64)]:
            assert proc(x) == x ^ mask, (i, mask)
    lib.bytes.restype = u64
    lib.swap.argtypes = [ct.c_void_p] * 3 + [u64]
    for k in range(512):
        x, y = rng.getrandbits(64), rng.getrandbits(64)
        if k < 65:
            x = (1 << k) - 1
        assert lib.reverse(x) == int(f"{x:064b}"[::-1], 2)
        assert lib.leading(x) == 64 - x.bit_length()
        assert lib.high(x, y) == x * y >> 64
        a = bytes(rng.getrandbits(8) for _ in range(16))
        b = bytes(rng.randrange(248, 264) & 255 if k % 2 else rng.getrandbits(8) for _ in range(16))
        buf = ct.create_string_buffer(b"." * 27)
        src = ct.create_string_buffer(b"." + a)
        dst = ct.byref(buf, 1)
        ans = lib.bytes(ct.byref(src, 1), b, dst)
        values = [max(0, table[p >> 4] - q) for p, q in zip((a + b)[13:], b)]
        values.extend(bin(p).count("1") for p in a)
        pair = bytes((l + r) & 255 for l, r in zip(values[::2], values[1::2]))
        short = bytes(a[i] if i < 16 else 0 for i in [(v + 8) & 255 for v in b[:8]])
        assert buf.raw == b"." + pair + short + b"..\x00"
        assert ans == (max(b) << 8) + sum(bin(p).count("1") for p in short)
        lib.swap(a, b, dst, k + 1)
        assert buf.raw[1:17] == bytes(((q - p) if k % 2 else (p - q)) & 255 for p, q in zip(a, b))
        for pred, compare in predicates.items():
            fn = getattr(lib, "test_" + pred)
            fn(a, b, dst)
            key = ct.c_int8 if pred.startswith("s") else ct.c_uint8
            assert buf.raw[1:17] == bytes(p if compare(key(p).value, key(q).value) else q for p, q in zip(a, b))
        lib.call_barrier(ct.byref(src, 1), b, dst)
        assert src.raw[1:17] == bytes(16)
        assert buf.raw[1:17] == bytes((p ^ t) if p < q else q for p, q, t in zip(a, b, table))



def wide_and_loops(lib):
    u64, p = ct.c_uint64, ct.c_void_p
    rng = random.Random(571)
    ops = [('zext', 'mul', 1), ('sext', 'mul', 1), ('zext', 'add', 64),
           ('sext', 'add', 64), ('sext', 'mul', 64), ('sext', 'add', 33)]
    pairs = [(a, b) for a in [0, 1, mask64, 1 << 63, (1 << 63)-1]
             for b in [0, 1, mask64, 1 << 63, (1 << 63)-1]]
    pairs += [(rng.getrandbits(64), rng.getrandbits(64)) for _ in range(4096)]
    lib.paired.argtypes, lib.paired.restype = [u64, u64], u64
    for a, b in pairs:
        assert lib.paired(a, b) == abs(a-b)
    for cast, op, shift in ops:
        fn = getattr(lib, f'{cast}_{op}_{shift}')
        fn.argtypes, fn.restype = [u64, u64], u64
        for a, b in pairs:
            if cast == 'sext':
                a, b = ct.c_int64(a).value, ct.c_int64(b).value
            expected = (a*b if op == 'mul' else a+b) & ((1 << 65)-1)
            assert fn(a, b) == (expected >> shift) & mask64, (cast, op, a, b, shift)
    for n in (1, 2, 3, 5, 7, 8, 18, 127):
        data = bytes(rng.getrandbits(8) for _ in range(16*n))
        x, y = data[:16], data[-16:]
        buf = ct.create_string_buffer(b'.'*18)
        dst = ct.byref(buf, 1)
        for width in (32, 64):
            fn = getattr(lib, f'words{width}')
            fn.argtypes, fn.restype = [p, p, p, u64], None
            fn(x, y, dst, n)
            step, result = width//8, b''
            for off in range(0, 16, step):
                a, b = (int.from_bytes(v[off:off+step], 'little') for v in (x, y))
                for _ in range(n):
                    a, b = b, (a+b) % (1 << width)
                result += b.to_bytes(step, 'little')
            assert buf.raw == b'.' + result + b'.\0', (width, n)
        lib.pinned.argtypes, lib.pinned.restype = [p, p, u64], None
        lib.pinned(data, dst, n)
        assert buf.raw[1:17] == bytes(sum(x ^ v for x in data[j::16]) & 255 for j, v in enumerate(table))
        tmp = ct.create_string_buffer(x)
        lib.late_clobber.argtypes, lib.late_clobber.restype = [p, p, u64], None
        lib.late_clobber(tmp, dst, n)
        assert buf.raw[1:17] == bytes(a ^ b for a, b in zip(x if n == 1 else bytes(16), table))


def assembler_operands(folder):
    """Compare the register fields and signed address modes byte for byte."""
    asm = runpy.run_path(str(Path(__file__).with_name('emacs-asm.py')))
    lines = [".text", ".globl _forms", "_forms:", "ret", "stp d8, d9, [sp, #-16]!",
             "ldp d8, d9, [sp], #16", "stp xzr,xzr,[sp]", "ldr q31, [sp, #32]"]
    for i in range(31):
        lines.extend((f"ret x{i}", f"blr x{i}"))
    for op in ("ldrb", "strb"):
        for address in ("[x2],#1", "[x2] , #1", "[x2], #2", "[x2], #-256", "[x2,#255]!",
                        "[x2, #1]", "[x2, x3]", "[sp, #4095]"):
            lines.append(f"{op} w0, {address}")
    for lanes in ("8b", "16b"):
        lines.extend([f"cnt v31.{lanes},v17.{lanes}", f"add v7.{lanes},v22.{lanes},v31.{lanes}",
                      f"addp v21.{lanes},v11.{lanes},v2.{lanes}"])
        for op in ("tbl", "tbx"):
            lines.extend(f"{op} v31.{lanes},{{{registers}}},v5.{lanes}" for registers in
                         ("v3.16b", " v20.16b, v21.16b ", "v28.16b,v29.16b,v30.16b,v31.16b"))
    lines.extend(["fmov s27,w8", "fmov d6,xzr", "ldrh w17,[x4,xzr]", "ldrh w0,[x3,x2,lsl #1]"])
    for r, size in (("x", 64), ("w", 32)):
        # Enumerate rotated, repeated bit runs independently of the
        # compiler. Include negative immediates and runs crossing bit 0.
        masks = set()
        for lane in (2, 4, 8, 16, 32, 64):
            if lane > size:
                break
            limit = (1 << lane) - 1
            for length in range(1, lane):
                bits = (1 << length) - 1
                for start in range(lane):
                    run = ((bits << start) | (bits >> (lane-start))) & limit
                    mask = run * (((1 << size) - 1) // limit)
                    masks.add(mask if mask < 1 << (size-1) else mask - (1 << size))
        assert len(masks) == (1302 if size == 32 else 5334)
        lines.extend(f"and {r}0,{r}1,#{mask}" for mask in sorted(masks))
        lines.extend(f"ubfx {r}2,{r}5,#{low},#{count}" for low in (0, 3, size-1)
                     for count in (1, size-low))
        lines.extend([f"mvn {r}1,{r}0", f"bic {r}21,{r}16,{r}11"])
        for op in ("and", "orr", "eor", "bic", "add", "sub", "adds", "subs"):
            lines.extend(f"{op} {r}5,{r}0,{r}6,lsl #{shift}" for shift in (0, 3, size-1))
        for op in ("add", "adds", "sub", "subs", "mul", "sdiv", "udiv", "lsr", "lsl", "asr",
                   "and", "orr", "eor"):
            lines.append(f"{op} {r}11,{r}21,{r}3")
        for op in ("add", "adds", "sub", "subs"):
            lines.extend(f"{op} {r}0,{r}2,#{imm}" for imm in (0, 1, 17, 4095))
        for op in ("lsr", "asr", "lsl"):
            lines.extend(f"{op} {r}13,{r}11,#{amount}" for amount in (0, 1, size-1))
        for op in ("and", "orr", "eor"):
            lines.extend(f"{op} {r}9,{r}10,#{mask}" for mask in (-16, 127, 61440))
        lines.extend([f"mov {r}8,{r}9", f"mov {r}10,{r}zr", f"mov {r}12,#639",
                      f"movk {r}12,#515,lsl #{size-16}", f"cmp {r}4,#5", f"cmp {r}4,{r}7",
                      f"tst {r}3,#-16", f"cset {r}5,ne", f"ccmp {r}0,{r}3,#4,ne",
                      f"madd {r}2,{r}3,{r}4,{r}5", f"msub {r}11,{r}13,{r}14,{r}15",
                      f"clz {r}0,{r}5", f"rbit {r}1,{r}6", f"cbz {r}4,1f", f"cbnz {r}12,1f",
                      f"tbnz {r}14,#{size-1},1f", f"tbz {r}14,#2,1f", "1:"])
    lines.extend(["fmov w1,s3", "fmov x2,d4", "sxtw x8,w1", "mov wsp,w30", "mov w30,wsp"])
    for prefix, step in (("w", 4), ("x", 8), ("s", 4), ("d", 8), ("q", 16)):
        for op in ("stp", "ldp"):
            for delta in (-64, -1, 0, 1, 63):
                offset = delta * step
                for addr in (f"[sp,#{offset}]", f"[x19,#{offset}]!", f"[x5],#{offset}"):
                    lines.append(f"{op} {prefix}8,{prefix}9,{addr}")
        if prefix != 'q':
            lines.extend([f"str {prefix}7,[sp,#{4095*step}]", f"ldr {prefix}8,[x20],#8",
                          f"str {prefix}9,[x10,#-16]!", f"str {prefix}26,[sp,x1]",
                          f"ldr {prefix}5,[x17, x25, lsl #{step.bit_length()-1}]"])
    sample = ("\n".join(lines) + "\n").encode()
    trial, oracle = folder/"trial.o", folder/"apple.o"
    subprocess.run([unit, "--asm", "-", trial], input=sample, env=empty, check=True)
    subprocess.run(["clang", "-arch", "arm64", "-x", "assembler", "-c", "-", "-o", oracle],
                   input=sample, check=True)
    assert asm["text"](trial) == asm["text"](oracle)
    for bad in ("ret x0,x4", "ret w4", "ret sp", "ret x31", "blr w3", "blr x0,x1",
                "stp d8,x9,[sp]", "ldp q8,d9,[sp]", "stp w2,w3,[w0]",
                "ldp d2,d3,[x1,#512]", "stp d2,d3,[x1,#-520]", "ldp s2,s3,[x0,#2]",
                "ldp x1,x1,[sp]", "ldp x3,x4,[x3],#16", "stp x3,x4,[x4,#16]!",
                "ldr d8,[sp,#7]", "str w1,[x1],#4", "ldr x0,[x1,#4],#8",
                "cmp w0,x0", "cmp w0,#4096", "and w0,w1,#-1", "eor w0,x0,#7",
                "add w2,w3,x4", "sub w2,x3,#8", "orr w0,w1,#0", "mov x0,w0",
                "movk w4,#2,lsl #32", "lsl w2,w3,#32", "sxtw x2,x3", "clz w2,x4",
                "msub w0,w1,w2,x3", "mul x1,w0,w2", "and w0,w1,#4294967297",
                "ccmp x0,x1,#16,eq", "fmov w2,d2", "cmp xzr,#1", "add xzr,x0,#1",
                "fmov d0,w2", "fmov s3,x3", "ldr d1,[x2,x3]!", "ldr d1,[x2],x3",
                "str d0,[x1, x2, lsl #2]", "ldr s0,[x1,x2],lsl #2", "ldr w0,[x3,w4]",
                "ldrh x0,[x1,x2,lsl #1]", "ldr d1,[x1,x3,lsr #3]", "ldr d0,[x2,,x3]",
                "tbl v3.8b,{v4.16b},v0.16b", "tbl v2.16b,{v0.8b},v1.16b",
                "tbx v1.8b,{v0.16b,v2.16b},v7.8b", "cnt v8.8b,v7.16b",
                "addp v1.16b,v2.8b,v1.16b", "add v0.8b,v1.8b,v2.16b",
                "mvn w0,x2", "bic x0,w0,x0", "ubfx w2,w1,#31,#2", "ubfx x0,x1,#-1,#1",
                "ubfx x1,x2,#0,#0", "ubfx x1,x2,#1,#9223372036854775807",
                "eor x1,x2,x3,lsl #64", "eor w0,w1,w2,lsl #32", "mul w2,w1,w0,lsl #2",
                "add w1,w2,w3,lsl #-1", "eor x1,x2,x3,lsr #1",
                "ldrb w0,[x1] , #256", "strb w0,[x1,#-257]!", "ldrb w0,[x0],#1",
                "ldrb w0,[x1],x2", "strb w0,[x1,x2]!", "strb w1,[x2,#2],#3"):
        result = subprocess.run([unit, "--asm", "-", folder/"invalid.o"],
                                input=(bad + "\n").encode(), env=empty, capture_output=True)
        assert result.returncode > 0 and not (folder/"invalid.o").exists(), bad
    print(f"{sum(not s.endswith(':') for s in lines[3:])} ARM64 register and address forms matched the Apple assembler")


def scalar_arithmetic(lib):
    # Read all 64 bits after a W write. Compare signed and unsigned
    # conditions with operands whose high words deliberately disagree.
    for name in ("inc32", "sub32", "lt32", "lo32", "eq32", "zero32", "align16"):
        fn = getattr(lib, name)
        fn.restype = ct.c_uint64
        fn.argtypes = (ct.c_uint64, ct.c_uint64)
    inputs = [0, 1, 5, 0x7fffffff, 0x80000000, 0xffffffff, 1 << 32, 1 << 63, mask64]
    gen = random.Random(443)
    inputs.extend(gen.getrandbits(64) for _ in range(1015))
    for x in inputs:
        low = x & 0xffffffff
        assert lib.inc32(x, 0) == (low + 1) & 0xffffffff
        assert lib.sub32(x, 0) == (low - 17) & 0xffffffff
        assert lib.zero32(x, 0) == (low == 0)
        assert lib.align16(x, 0) == x & -16
        for y in (x ^ (1 << 32), 0, 0x80000000, 0xffffffff, gen.getrandbits(64)):
            assert lib.lt32(x, y) == (ct.c_int32(x).value < ct.c_int32(y).value)
            assert lib.lo32(x, y) == (low < y & 0xffffffff)
            assert lib.eq32(x, y) == (low == y & 0xffffffff)


def call_edges():
    """Direct, indirect and non-result calls before a phi read."""
    program = ["declare void @erase()", "declare i64 @eraser()"]
    checks = []
    calls = ("  call void @erase()", "  %ignored = call i64 @eraser()",
             "  %ignored = call i64 %fn()", "  call void @erase()\n  call void @erase()")
    for origin in ("entry", "local", "argument"):
        for extra in range(1, 7):
            for index, call in enumerate(calls[:3]):
                for side in ("left", "right"):
                    for adjustment in (0, 113):
                        name = f"cross{len(checks)}"
                        direct = index != 2
                        params = ["ptr %p", "i64 %flag"] + [f"i64 %a{i}" for i in range(extra)]
                        if not direct:
                            params.append("ptr %fn")
                        program.extend([f"define i64 @{name}({', '.join(params)}) {{", "entry:"])
                        if origin == "entry":
                            program.append("  %bits = ptrtoint ptr %p to i64")
                        program.extend(["  %test = icmp ne i64 %flag, 0",
                                        "  br i1 %test, label %left, label %right"])
                        incoming = []
                        for arm in ("left", "right"):
                            program.append(arm + ":")
                            source = "%bits" if origin == "entry" else "%a0"
                            if origin == "local":
                                source = "%bits." + arm
                                program.append(f"  {source} = ptrtoint ptr %p to i64")
                            incoming.append(f"[ {source}, %{arm} ]")
                            if arm == side:
                                program.append(call)
                            program.append("  br label %merge")
                        program.extend(["merge:", "  %v = phi i64 " + ", ".join(incoming)])
                        if adjustment:
                            program.append(f"  %out = add i64 %v, {adjustment}")
                        program.extend(["  ret i64 " + ("%out" if adjustment else "%v"), "}"])
                        checks.append((name, extra, direct, origin, adjustment))
    # The largest tuple exceeds both the temporary and the saved banks.
    # Change the source order on each taken backedge.
    for pattern in ("branch", "relay", "loop"):
        for width in (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 15, 16, 21, 29):
            for call in calls:
                name = f"cross{len(checks)}"
                program.extend([f"define i64 @{name}(ptr %p, i64 %n, ptr %fn) {{", "entry:"])
                for i in range(width):
                    program.append(f"  %q{i} = getelementptr i8, ptr %p, i64 {i*17}")
                    program.append(f"  %d{i} = ptrtoint ptr %q{i} to i64")
                if pattern == "loop":
                    program.extend(["  br label %head", "head:",
                                    "  %count = phi i64 [ %n, %entry ], [ %next, %body ]"])
                    for i in range(width):
                        program.append(f"  %v{i} = phi i64 [ %d{i}, %entry ], [ %d{(i+1)%width}, %body ]")
                    program.extend(["  %more = icmp ne i64 %count, 0",
                                    "  br i1 %more, label %body, label %exit",
                                    "body:", call, "  %next = sub i64 %count, 1",
                                    "  br label %head", "exit:"])
                else:
                    program.extend(["  %test = icmp ne i64 %n, 0",
                                    "  br i1 %test, label %a, label %b", "a:", call])
                    if pattern == "relay":
                        program.extend(["  br label %via", "via:"])
                    pred = "via" if pattern == "relay" else "a"
                    program.extend(["  br label %exit", "b:", "  br label %exit", "exit:"])
                    for i in range(width):
                        program.append(f"  %v{i} = phi i64 [ %d{i}, %{pred} ], [ %d{i}, %b ]")
                prev = "%v0"
                for i in range(1, width):
                    program.extend([f"  %x{i} = mul i64 {prev}, 31", f"  %z{i} = add i64 %x{i}, %v{i}"])
                    prev = f"%z{i}"
                program.extend(["  ret i64 " + prev, "}"])
                checks.append((name, 0, False, pattern, width))
    return "\n".join(program) + "\n", checks


def validate_edges(lib, checks):
    p, word = ct.c_void_p, ct.c_uint64
    bank = ct.create_string_buffer(1024)
    start = ct.addressof(bank)
    count = 0
    for name, extra, direct, origin, n in checks:
        fn = getattr(lib, name)
        fn.argtypes = [p, word] + [word]*extra + ([] if direct else [p])
        fn.restype = word
        for flag in ((0, 1) if extra else (0, 1, 2, 17)):
            if extra:
                expected = (733 if origin == "argument" else start) + n
            else:
                expected = 0
                shift = int(flag != 0 and origin == "loop")
                for j in range(n):
                    expected = (expected*31 + start + ((j+shift) % n)*17) & mask64
            actual = fn(start, flag, *range(733, 733+extra), *([] if direct else [lib.eraser]))
            assert actual == expected, (name, flag, actual, expected)
            count += 1
    assert count == 1200


if __name__ == "__main__":
    for orig, invalid in [("rbit", "rev"), ("=r,r", "=r,r,~{memory}"),
                          ("$0, $1", "$1, $0"), ("asm ", "asm sideeffect ")]:
        expect_rejection(rbit.replace(orig, invalid))
    expect_rejection(invariant.replace("ret ptr %p", "ret ptr %tag"))
    expect_rejection(rbit.replace("i64", "i32"))
    text, masks = fixture()
    extra, edges = call_edges()
    wide = widening_examples()
    expect_rejection(wide.replace("uaddlp.v8i16.v16i8", "uaddlp.v4i32.v8i16"))
    expect_rejection(wide.replace("uabd.v16i8", "uabd.v8i8"))
    text += extra + dispatch_examples() + wide
    with tempfile.TemporaryDirectory(prefix="native-neon-") as temp:
        assembler_operands(Path(temp))
        out = Path(temp) / "test.o"
        result = assemble(text, out)
        assert result.returncode == 0, result.stderr
        code = subprocess.check_output(["otool", "-tv", out], text=True)
        for op in ("cnt.8b", "cnt.16b", "tbl.8b", "tbl.16b", "addp.16b", "uqsub.16b", "ext.16b", "bsl.16b", "rbit"):
            assert op in code
        # A real call clobbers all caller-saved vector registers and the
        # input. The second use of the constant must reload its value.
        zero = [0x4f00e400 + i for i in (*range(8), *range(16, 32))]
        asm = ".text\n.globl _overwrite\n_overwrite:\n" + "".join(
            f".short {v & 65535},{v >> 16}\n" for v in zero) + "stp xzr,xzr,[x0]\nret\n"
        # Caller-saved integer registers, including the indirect-call
        # scratch registers. x18 belongs to the platform.
        asm += ".globl _erase\n.globl _eraser\n_erase:\n_eraser:\n"
        asm += "".join(f"mov x{i},#{300+i}\n" for i in range(18)) + "ret\n"
        for name, op in {"inc32": "add w0,w0,#1", "sub32": "sub w0,w0,#17",
                         "align16": "and x0,x0,#-16",
                         "zero32": "cbz w0,1f\nmov x0,#0\nret\n1:\nmov x0,#1",
                         **{cc+"32": "cmp w0,w1\ncset x0,"+cc for cc in ("lt", "lo", "eq")}}.items():
            asm += f".globl _{name}\n_{name}:\n{op}\nret\n"
        for invalid in ('ldr q0,[x1,#65536]', 'str q3,[x1,#24]', 'umull v1.2d,v2.4s,v3.4s',
                        'uadalp v3.2d,v4.2d', 'eor v1.16b,v2.16b,v3.8b', 'shrn v0.8b,v1.8h,#9'):
            err = subprocess.run([unit, '--asm', '-', '-'], input=(invalid+'\n').encode(),
                                 capture_output=True, env=empty)
            assert err.returncode and err.stderr, invalid
        callback = Path(temp) / "overwrite.o"
        subprocess.run([unit, "--asm", "-", callback], input=asm.encode(), env=empty, check=True)
        dll = Path(temp) / "native.dylib"
        subprocess.run(["clang", "-dynamiclib", out, callback, "-o", dll], check=True)
        lib = ct.CDLL(str(dll))
        run(lib, masks)
        widening_results(lib)
        check_dispatch(lib, code)
        wide_and_loops(lib)
        validate_edges(lib, edges)
        scalar_arithmetic(lib)
    print(f"NEON, mixed register cycles, call barriers, 65-bit math, 1200 phi inputs, RBIT and {len(masks)} logical masks passed")
