"""Differential arithmetic checks for the full native-module ARM64 emitter."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile


def module():
    slots, body, tests = [], [], []

    def bind(ty, expr):
        index = len(slots)
        slots.append(f'({ty} "%v{index}")')
        body.append(f'(bind {index} ({expr}))')
        return index

    for width in (32, 64):
        ty = f"i{width}"
        limit = 1 << (width - 1)
        for number in (-limit, -4096, -1, 0, 1, 4096, limit - 1):
            for delta in (-4096, -4095, -1, 0, 1, 4095, 4096):
                value = (number + delta + limit) % (2 * limit) - limit
                x = bind(ty, f'binary add "" "{number}" "{delta}"')
                y = bind(ty, f'binary sub "" {x} "{delta}"')
                tests.append(bind("i1", f'compare icmp "eq" {ty} {y} "{number}"'))
                tests.append(bind("i1", f'compare icmp "eq" {ty} {x} "{value}"'))
                pred = "slt" if value < 0 else "sge"
                tests.append(bind("i1", f'compare icmp "{pred}" {ty} {x} "0"'))

    # Exercise W/X MOVN boundaries, logical-immediate runs and fallback
    # masks, signed narrow comparisons and both extremes of each shift.
    for width in (8, 16, 32, 64):
        ty = f"i{width}"
        mask = (1 << width) - 1
        sign = 1 << (width - 1)

        def signed(n):
            return ((n + sign) & mask) - sign

        for number in (-65537, -65536, -1, 0, 127, 4095, 4096):
            a = signed(number)
            for shift in (0, 1, width - 1):
                for op, value in (("shl", a << shift), ("lshr", (a & mask) >> shift),
                                  ("ashr", a >> shift)):
                    x = bind(ty, f'binary {op} "" "{a}" "{shift}"')
                    tests.append(bind("i1", f'compare icmp "eq" {ty} {x} "{signed(value)}"'))
            for bits in (0, 7, 0x30, 0x55, mask >> 1):
                for op, value in (("and", a & bits), ("or", a | bits), ("xor", a ^ bits)):
                    x = bind(ty, f'binary {op} "" "{a}" "{bits}"')
                    tests.append(bind("i1", f'compare icmp "eq" {ty} {x} "{signed(value)}"'))
            for rhs in (1, min(4095, sign - 1), sign - 1):
                pred = "slt" if a < rhs else "sge"
                tests.append(bind("i1", f'compare icmp "{pred}" {ty} "{a}" "{rhs}"'))

    # Distinguish a carry beyond bit 63 from a sign-extended low word.
    for number in (-2**63, -1, 0, 1, 2**63 - 1):
        for delta in (-9, -1, 0, 1, 8):
            wide = bind("i65", f'cast sext "" i64 "{number}"')
            total = bind("i65", f'binary add "" {wide} "{delta}"')
            low = bind("i64", f'cast trunc "" i65 {total}')
            restored = bind("i65", f'cast sext "" i64 {low}')
            pred = "eq" if -2**63 <= number + delta < 2**63 else "ne"
            tests.append(bind("i1", f'compare icmp "{pred}" i65 {total} {restored}'))

    ok = tests[0]
    for check in tests[1:]:
        ok = bind("i1", f'binary and "" {ok} {check}')
    result = bind("i32", f'choose i1 {ok} "0" "1"')
    return (f'(native-module 1)\n(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
            f'  (block "entry" () {" ".join(body)} (return {result})))\n(newline)\n'), len(tests)


def branches():
    # Both outcomes of every integer predicate, on empty edges.
    # One wrong transfer takes the shared error exit.
    slots, blocks = [], []
    cases = []
    for a, b in ((-1, 1), (1, 1), (2, 1)):
        for pred, answer in (("eq", a == b), ("ne", a != b), ("sgt", a > b),
                             ("sge", a >= b), ("slt", a < b), ("sle", a <= b),
                             ("ugt", a % 256 > b), ("uge", a % 256 >= b),
                             ("ult", a % 256 < b), ("ule", a % 256 <= b)):
            cases.append((pred, a, b, answer))
    fail = len(cases) + 1
    for i, (pred, a, b, answer) in enumerate(cases):
        slots.append(f'(i1 "%test{i}")')
        yes, no = (i + 1, fail) if answer else (fail, i + 1)
        blocks.append(f'(block "test{i}" () (bind {i} (compare icmp "{pred}" i8 "{a}" "{b}")) '
                      f'(branch {i} ({yes}) ({no})))')
    blocks.extend(['(block "ok" () (return "0"))', '(block "fail" () (return "1"))'])
    return (f'(native-module 1)\n(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
            f'  {" ".join(blocks)})\n(newline)\n'), len(cases)


def register_pressure():
    """All nine callee-saved values must survive a call and a block edge."""
    def function(name, base, nested):
        slots, blocks, body = [], [], []

        def bind(ty, expr):
            index = len(slots)
            slots.append(f'({ty} "%v{index}")')
            body.append(f'(bind {index} ({expr}))')
            return index

        # A call-free block can keep eight more live values in x0..x7.
        # Fill that bank too so @other still exercises all nine saved GPRs.
        values = [bind("i64", f'binary add "" "{base}" "{i}"') for i in range(9 if nested else 17)]
        if nested:
            total = bind("i64", 'invoke "" "" "" "@other" ""')
        else:
            total = bind("i64", 'binary add "" "0" "0"')
        blocks.append(f'(block "entry" () {" ".join(body)} (jump (1)))')
        body.clear()
        for _ in range(7):
            for val in values:
                total = bind("i64", f'binary add "" {total} {val}')
        if nested:
            # Include both sums and exercise a small leaf defined after the caller.
            result = bind("i64", f'invoke "" "" "" "@small" "" (i64 "" {total})')
            expect = (7 * (sum(range(base, base + 9)) + sum(range(100, 117))) + 5) ^ 127
            ok = bind("i1", f'compare icmp "eq" i64 {result} "{expect}"')
            total = bind("i32", f'choose i1 {ok} "0" "1"')
        blocks.append(f'(block "sum" () {" ".join(body)} (return {total}))')
        result_type = "i32" if nested else "i64"
        return (f'(native ("@{name}" (abi "" "")) {result_type} 0 ({" ".join(slots)})\n'
                f'  {" ".join(blocks)})\n(newline)\n')

    leaf = """(native ("@small" (abi "internal" "alwaysinline" "")) i64 1
  ((i64 "%a") (i64 "%b") (i64 "%c"))
  (block "entry" ()
    (bind 1 (binary add "" 0 "5"))
    (bind 2 (binary xor "" 1 "127"))
    (return 2)))
(newline)
"""
    return "(native-module 1)\n" + function("main", 10, True) + function("other", 100, False) + leaf, 1


def scalar_passes():
    # The two stores feed different reads. Only the repeated multiply
    # is redundant. Its one remaining copy feeds both inputs of the add.
    return """(native-module 1)
(native ("@main" (abi "" "")) i32 0
 ((ptr "%p") (i64 "%a") (i64 "%b") (i64 "%c") (i64 "%d") (i64 "%dead")
  (i64 "%dead2") (i64 "%sum") (i64 "%total") (i1 "%ok") (i32 "%ret"))
 (block "entry" ()
   (bind 0 (stack "i64" 8))
   (write "" i64 "7" 0 8)
   (bind 1 (read "" 0 8))
   (write "" i64 "2" 0 8)
   (bind 2 (read "" 0 8))
   (bind 3 (binary mul "" 1 "3"))
   (bind 4 (binary mul "" 1 "3"))
   (bind 5 (binary mul "" 2 "11"))
   (bind 6 (binary mul "" 5 "5"))
   (bind 7 (binary add "" 3 4))
   (bind 8 (binary sub "" 7 2))
   (bind 9 (compare icmp "eq" i64 8 "40"))
   (bind 10 (choose i1 9 "0" "1"))
   (return 10)))
(newline)
""", 1


def ambiguous_store():
    # An entry value and a conditional overwrite reach the same load.
    # A linear source-order scan must not pick either value at the join.
    return """(native-module 1)
(native ("@main" (abi "" "" "" "")) i32 2
 ((i32 "%argc") (ptr "%argv") (ptr "%p") (i1 "%first") (i32 "%v") (i32 "%result"))
 (block "entry" ()
   (bind 2 (stack "i32" 4))
   (write "" i32 "1" 2 4)
   (bind 3 (compare icmp "eq" i32 0 "1"))
   (branch 3 (2) (1)))
 (block "overwrite" ()
   (write "" i32 "2" 2 4)
   (jump (2)))
 (block "join" ()
   (bind 4 (read "" 2 4))
   (bind 5 (binary sub "" 4 0))
   (return 5)))
(newline)
""", 2


def disjoint_intervals():
    # Each new seed has two uses and expires before the next seed.
    # The running sum overlaps the seeds and must stay intact.
    slots, body = [], []

    def bind(ty, expr):
        index = len(slots)
        slots.append(f'({ty} "%x{index}")')
        body.append(f'(bind {index} ({expr}))')
        return index

    total = '"0"'
    for n in range(1, 13):
        seed = bind("i64", f'binary add "" "{n}" "17"')
        square = bind("i64", f'binary mul "" {seed} {seed}')
        total = bind("i64", f'binary add "" {square} {total}')
    expected = sum((n + 17) ** 2 for n in range(1, 13))
    ok = bind("i1", f'compare icmp "eq" i64 {total} "{expected}"')
    result = bind("i32", f'choose i1 {ok} "0" "1"')
    return (f'(native-module 1)\n(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
            f'  (block "entry" () {" ".join(body)} (return {result})))\n(newline)\n'), 1


def zero_storage():
    # The last page must be writable and zeroed, with no file-backed
    # payload. Signed extension, shift and CSEL exercise scalar lowering.
    return """(native-module 1)
(global "@scratch" mutable "[65536 x i64]" "internal" "zeroinitializer" "align 16")
(native ("@main" (abi "" "" "")) i32 1
 ((i32 "%argc") (ptr "%last") (i64 "%before") (i8 "%byte") (i32 "%wide")
  (i32 "%shifted") (i1 "%good") (i32 "%rc") (i64 "%stored") (i64 "%after")
  (i64 "%all") (i32 "%status"))
 (block "entry" ()
   (bind 1 (offset "" "i64" ptr "@scratch" (i64 "65535")))
   (bind 2 (read "volatile " 1 8))
   (bind 3 (cast trunc "" i32 0))
   (bind 4 (cast sext "" i8 3))
   (bind 5 (binary shl "" 4 "31"))
   (bind 6 (compare icmp "slt" i32 5 "0"))
   (bind 7 (choose i1 6 "0" "1"))
   (bind 8 (cast zext "" i32 7))
   (write "volatile " i64 8 1 8)
   (bind 9 (read "volatile " 1 8))
   (bind 10 (binary or "" 2 9))
   (bind 11 (cast trunc "" i64 10))
   (return 11)))
(newline)
""", 1


def volatile_intervals():
    # x+17 is read twice in a call-free run. x+19 survives a call
    # with five arguments, so it cannot share the volatile x4 home.
    return """(native-module 1)
(native ("@main" (abi "" "" "")) i32 1
 ((i32 "%argc") (i32 "%a") (i32 "%b") (i32 "%c") (i32 "%d") (i32 "%e")
  (i32 "%call") (i32 "%answer") (i32 "%status"))
 (block "entry" ()
   (bind 1 (binary add "" 0 "17"))
   (bind 2 (binary add "" 0 "19"))
   (bind 3 (binary lshr "" 1 "1"))
   (bind 4 (binary add "" 1 3))
   (bind 5 (binary lshr "" 4 "1"))
   (bind 6 (invoke "" "" "" "@fifth" "" (i32 "" "1") (i32 "" "2") (i32 "" "3") (i32 "" "4") (i32 "" 5)))
   (bind 7 (binary add "" 2 6))
   (bind 8 (binary sub "" 7 "33"))
   (return 8)))
(newline)
(native ("@fifth" (abi "" "noinline" "" "" "" "" "")) i32 5
 ((i32 "%a") (i32 "%b") (i32 "%c") (i32 "%d") (i32 "%e"))
 (block "entry" () (return 4)))
(newline)
""", 1


def loop_phis():
    # Two loop-carried locals. The invariant product must precede the
    # loop header and both original allocation addresses must disappear.
    return Path(__file__).with_name("emacs-ssa-loop.lir").read_text(), 2


def repeated_guard():
    return Path(__file__).with_name("emacs-ssa-guards.lir").read_text(), 1


def guard_barrier():
    # The first proof also covers the store. The store invalidates it
    # before the final load, so that load must have its own proof.
    source, _ = repeated_guard()
    return source.replace('(jump (1))', '(write "" i64 4 3 8) (jump (1))'), 1


def span_predicate(code, compiler, linker, tmp, env, static=False):
    """Run the actual emitted span predicate on integers without dereferencing them."""
    start = code.index(0x9BC37C49)  # UMULH X9,X2,X3
    stop = code.index(0xAA0A0129, start) + 1  # ORR X9,X9,X10
    words = code[start:stop]
    assert len(words) == 12
    if static:
        # Extract the generated unsigned order/non-null/limit chain.
        # Return the carry flag in X9 with the dynamic path's CSET HS.
        last = code.index(0xFA4B2040)
        assert code[last + 1] == 0x54000042
        words = code[last - 2:last + 1] + [words[8]]
    shorts = [f".short {w & 65535}, {w >> 16}" for w in words]
    asm = "\n".join([".text", ".globl _predicate", "_predicate:", *shorts, "mov x0, x9", "ret", ""])
    prefix = "static" if static else "dynamic"
    predicate = tmp / (prefix + "-predicate.o")
    subprocess.run([compiler, "--asm", "-", predicate], input=asm, text=True, env=env, check=True)
    high = 1 << 64
    slots, body = [], []

    def bind(ty, expr):
        index = len(slots)
        slots.append(f'({ty} "%v{index}")')
        body.append(f'(bind {index} ({expr}))')
        return index

    ok = '"true"'
    count = 0
    for base, address in ((0, 0), (0, 1), (1, 0), (1, 1), (1, 8), (8, 16),
                          (high - 4, 4), (high - 8, high - 1)):
        dims = ((1, 1), (8, 1), (16, 1), (65536, 1)) if static else (
            (0, 1), (2, 4), (high - 1, 1), (high // 2, 2), (high - 1, 3))
        for n, stride in dims:
            for width in (0, 1, 8, high - 1):
                if static and not 0 < width <= n:
                    continue
                # Exact unbounded arithmetic, independent of machine flags.
                fits = (width == 0 or (0 < base <= address and
                        address - base + width <= n * stride < high))
                args = " ".join(f'(i64 "" "{v if v < high // 2 else v - high}")'
                                for v in (base, address, n - width if static else n, stride, width))
                result = bind("i64", f'invoke "" "" "" "@predicate" "" {args}')
                test = bind("i1", f'compare icmp "eq" i64 {result} "{int(fits)}"')
                ok = bind("i1", f'binary and "" {ok} {test}')
                count += 1
    ret = bind("i32", f'choose i1 {ok} "0" "1"')
    src = ('(native-module 1)\n(extern "@predicate" i64 "" ""' + ' (i64 "")' * 5 + ')\n'
           f'(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
           f'(block "entry" () {" ".join(body)} (return {ret})))\n(newline)\n')
    obj, app = tmp / (prefix + "-bounds.o"), tmp / (prefix + "-bounds")
    subprocess.run([compiler, "--unit", "-", obj], input=src, text=True, env=env, check=True)
    manifest = f"obj {obj}\nobj {predicate}\nlib /usr/lib/libSystem.B.dylib\n"
    subprocess.run([linker, "-", app], input=manifest, text=True, env=env, check=True)
    subprocess.run([app], env=env, check=True)
    return count


def packed_values():
    """Check every lane against scalar wrapping arithmetic, including multi-Q vectors."""
    import operator

    slots, body, externs = [], [], []
    count = 0
    ok = '"true"'

    def bind(ty, expr):
        i = len(slots)
        slots.append(f'({ty} "%v{i}")')
        body.append(f'(bind {i} ({expr}))')
        return i

    ops = dict(add=operator.add, sub=operator.sub, mul=operator.mul,
               xor=operator.xor, **{"and": operator.and_, "or": operator.or_})
    for bits, lanes in ((8, 16), (16, 8), (32, 4), (64, 2), (32, 8), (64, 4), (8, 8)):
        ty, vector = f"i{bits}", f'"<{lanes} x i{bits}>"'
        mod = 1 << bits

        def signed(v):
            return (v + mod // 2) % mod - mod // 2

        def values(items):
            literal = ", ".join(f"{ty} {signed(x)}" for x in items)
            return bind(vector, f'freeze "<{literal}>"')

        a = [signed((mod // 2 - 1) ^ (j * 197)) for j in range(lanes)]
        b = [signed(31 - j * 107) for j in range(lanes)]
        left, right = values(a), values(b)
        for op, operation in ops.items():
            for arg, data in ((right, b), (f'"splat ({ty} -3)"', [-3] * lanes)):
                result = bind(vector, f'binary {op} "" {left} {arg}')
                for j, (x, y) in enumerate(zip(a, data)):
                    actual = bind(ty, f'extractelement {vector} {result} (i64 "{j}")')
                    match = bind("i1", f'compare icmp "eq" {ty} {actual} "{signed(operation(x, y))}"')
                    ok = bind("i1", f'binary and "" {ok} {match}')
                    count += 1
        for kind in ("add", "umax", "umin", "smax", "smin"):
            name = f"@llvm.vector.reduce.{kind}.v{lanes}{ty}"
            externs.append(f'(extern "{name}" {ty} "" "" ({vector} ""))')
            result = bind(ty, f'invoke "" "" "" "{name}" "" ({vector} "" {left})')
            if kind == "add":
                expected = signed(sum(a))
            else:
                extreme = min if kind.endswith("min") else max
                expected = signed(extreme(x % mod if kind.startswith("u") else x for x in a))
            match = bind("i1", f'compare icmp "eq" {ty} {result} "{expected}"')
            ok = bind("i1", f'binary and "" {ok} {match}')
            count += 1
    for ty, suffix in (("float", "f32"), ("double", "f64")):
        vector = f'"<2 x {ty}>"'
        for op in ("fmuladd", "fma"):
            name = f"@llvm.{op}.v2{suffix}"
            externs.append(f'(extern "{name}" {vector} "" ""' + f' ({vector} "")' * 3 + ')')
            factor = bind(vector, f'freeze "<{ty} 2.000000e+00, {ty} -4.000000e+00>"')
            value = bind(vector, f'invoke "" "" "" "{name}" "" ({vector} "" {factor}) '
                         f'({vector} "" "<{ty} -3.000000e+00, {ty} 5.000000e+00>") ({vector} "" "splat ({ty} 2.000000e+00)")')
            for lane, expected in enumerate((-4, -18)):
                actual = bind(ty, f'extractelement {vector} {value} (i64 "{lane}")')
                match = bind("i1", f'compare fcmp "oeq" {ty} {actual} "{expected}.000000e+00"')
                ok = bind("i1", f'binary and "" {ok} {match}')
                count += 1
    ret = bind("i32", f'choose i1 {ok} "0" "1"')
    return ('(native-module 1)\n' + '\n'.join(externs) +
            f'\n(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
            f'  (block "entry" () {" ".join(body)} (return {ret})))\n(newline)\n'), count


def fill_tail():
    # Dynamic trip counts cover zero, full Q chunks, and each scalar
    # remainder. Check every word including the untouched suffix.
    slots = ['(i32 "%argc")', '(ptr "%argv")', '(i32 "%n")', '(i64 "%count")']
    body = ['(bind 2 (binary sub "" 0 "1"))', '(bind 3 (cast zext "" i32 2))',
            '(do (invoke "" "" "" "@llvm.experimental.memset.pattern.p0.i32.i64" "" '
            '(ptr "" "@data") (i32 "" "-100") (i64 "" 3) (i1 "" "false")))']

    def bind(ty, expr):
        i = len(slots)
        slots.append(f'({ty} "%v{i}")')
        body.append(f'(bind {i} ({expr}))')
        return i

    ok = '"true"'
    for i in range(11):
        val = bind("i32", f'read "" (global-at "@data" {4*i}) 4')
        inside = bind("i1", f'compare icmp "ugt" i32 2 "{i}"')
        expect = bind("i32", f'choose i1 {inside} "-100" "23"')
        same = bind("i1", f'compare icmp "eq" i32 {val} {expect}')
        ok = bind("i1", f'binary and "" {ok} {same}')
    ret = bind("i32", f'choose i1 {ok} "0" "1"')
    return ('(native-module 1)\n(global "@data" mutable "[11 x i32]" "internal" (array'
            + ' (i32 "23")' * 11 + ') "align 4")\n'
            '(extern "@llvm.experimental.memset.pattern.p0.i32.i64" void "" "" '
            '(ptr "") (i32 "") (i64 "") (i1 "immarg"))\n'
            f'(native ("@main" (abi "" "" "" "")) i32 2 ({" ".join(slots)})\n'
            f'  (block "entry" () {" ".join(body)} (return {ret})))\n(newline)\n'), 12


def narrow_leaf():
    # Each odd-width write starts with a full 64-bit sentinel. Verify
    # both the reassembled low bits and the untouched adjacent bytes.
    src = ['(native-module 1)', '(global "@word" mutable i64 "internal" "0" "align 8")']
    slots, body = [], []

    def bind(ty, expr):
        i = len(slots)
        slots.append(f'({ty} "%v{i}")')
        body.append(f'(bind {i} ({expr}))')
        return i

    ok = '"true"'
    for width in (24, 40, 48, 56):
        ty = f'i{width}'
        low = 0x123456789abcde & ((1 << width) - 1)
        expected = low - (1 << width)
        src.append(f"""(native ("@leaf{width}" (abi "" "" "")) {ty} 1
 ((ptr "%ptr") ({ty} "%v"))
 (block "entry" () (bind 1 (read "" 0 1)) (return 1)))
(native ("@store{width}" (abi "" "" "" "")) void 2
 ((ptr "%ptr") ({ty} "%v"))
 (block "entry" () (write "" {ty} 1 0 1) (return)))""")
        body.extend(['(write "" i64 "-1" "@word" 8)',
                     f'(do (invoke "" "" "" "@store{width}" "" (ptr "" "@word") ({ty} "" "{low}")))'])
        val = bind(ty, f'invoke "" "" "" "@leaf{width}" "" (ptr "" "@word")')
        wide = bind("i64", 'read "" "@word" 8')
        for value, kind, want in ((val, ty, low), (wide, "i64", expected)):
            same = bind("i1", f'compare icmp "eq" {kind} {value} "{want}"')
            ok = bind("i1", f'binary and "" {ok} {same}')
    ret = bind("i32", f'choose i1 {ok} "0" "1"')
    src.append(f'(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})\n'
               f'  (block "entry" () {" ".join(body)} (return {ret})))\n(newline)\n')
    return "\n".join(src), 8


def forwarding_thunks():
    return Path(__file__).with_name("emacs-ssa-thunks.lir").read_text(), 1


def wide_backedge():
    # The maximum register tuple rotates 14 values while decrementing
    # the counter. A sequential copy would overwrite a live input.
    slots = [f'(i64 "%arg{i}")' for i in range(15)] + ['(i1 "%done")', '(i64 "%n")']
    args = " ".join(map(str, range(15)))
    initial = " ".join(f'"{i}"' for i in range(14)) + ' "3"'
    rotated = " ".join(map(str, range(1, 14))) + " 0 16"
    body, ok = [], '"true"'
    for i in range(14):
        j = len(slots)
        slots.extend([f'(i1 "%ok{j}")', f'(i1 "%all{j}")'])
        body.extend([f'(bind {j} (compare icmp "eq" i64 {i} "{(i + 3) % 14}"))',
                     f'(bind {j + 1} (binary and "" {ok} {j}))'])
        ok = j + 1
    status = len(slots)
    slots.append('(i32 "%exit")')
    return f"""(native-module 1)
(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})
 (block "entry" () (jump (1 {initial})))
 (block "loop" ({args})
   (bind 15 (compare icmp "eq" i64 14 "0"))
   (branch 15 (3) (2)))
 (block "rotate" ()
   (bind 16 (binary sub "" 14 "1"))
   (jump (1 {rotated})))
 (block "result" ()
   {" ".join(body)}
   (bind {status} (choose i1 {ok} "0" "1"))
   (return {status})))
(newline)
""", 14


def dense_dispatch():
    # Unsorted case labels all target the same block with distinct phi
    # inputs. The default handles both an out-of-range and a wrapped key.
    arms = ' '.join(f'("{i}" (1 "{i}"))' for i in (4, 1, 5, 0, 3, 2))
    return f"""(native-module 1)
(native ("@main" (abi "" "" "" "")) i32 2
 ((i32 "%argc") (ptr "%argv") (i32 "%index") (i1 "%valid") (i32 "%expect")
  (i32 "%actual") (i32 "%diff"))
 (block "entry" ()
   (bind 2 (binary sub "" 0 "2"))
   (bind 3 (compare icmp "ult" i32 2 "6"))
   (bind 4 (choose i1 3 2 "77"))
   (case i32 2 (1 "77") {arms}))
 (block "result" (5)
   (bind 6 (binary sub "" 5 4))
   (return 6)))
(newline)
""", 8


def dump_hints():
    # Run the actual port's lookup on an isolated, sorted relocation
    # table. Offsets 8 and 2056 alias in the direct-mapped hint array.
    text = (Path(__file__).resolve().parents[1] / "ports/emacs-31.1.90/core/pdumper.lisp").read_text()
    start = text.index('(native ("@pdumper_find_object_type_impl"')
    lookup = text[start:text.index('(newline)', start)]
    hints = next(line for line in text.splitlines() if line.startswith('(global "@lp_dump_hints"'))
    slots, body = [], []

    def bind(ty, expr):
        i = len(slots)
        slots.append(f'({ty} "%v{i}")')
        body.append(f'(bind {i} ({expr}))')
        return i

    def write(ty, val, obj, offset):
        body.append(f'(write "" {ty} {val} (global-at "@{obj}" {offset}) 4)')

    base = bind('i64', 'cast ptrtoint "" ptr "@region"')
    write('i64', base, 'dump_public', 0)
    write('i32', '"3072"', 'dump_private', 72)
    entries = [(8, 3), (16, 0), (64, 12), (2056, 7), (4096, 1)]
    write('i32', f'"{len(entries)}"', 'dump_private', 76)
    for i, (off, kind) in enumerate(entries):
        write('i32', f'"{(kind << 27) | (off >> 2)}"', 'region', 3072 + 4 * i)

    ok, count = '"true"', 0

    def probe(off, expected):
        nonlocal ok, count
        obj = bind('ptr', f'offset "" "i8" ptr "@region" (i64 "{off}")')
        got = bind('i32', f'invoke "" "" "" "@pdumper_find_object_type_impl" "" (ptr "" {obj})')
        test = bind("i1", f'compare icmp "eq" i32 {got} "{expected}"')
        ok = bind("i1", f'binary and "" {ok} {test}')
        count += 1

    for off in (0, 8, 8, 9, 16, 24, 64, 72, 2056, 8, 2056, 4096, 4104):
        probe(off, dict(entries).get(off, -1))
    write("i32", '"-1"', "lp_dump_hints", 4)
    probe(8, 3)
    # A hint must not survive a change of kind or an unset mark bit.
    write('i32', '"2"', 'region', 3072)
    probe(8, 0)
    write('ptr', '"@marks"', 'dump_private', 120)
    write('i32', '"64"', 'dump_private', 88)
    probe(8, -1)
    write('i32', '"2"', 'marks', 0)
    probe(8, 0)
    write('i32', '"0"', 'dump_private', 76)
    probe(8, -1)
    result = bind("i32", f'choose i1 {ok} "0" "1"')
    return f"""(native-module 1)
(record "%struct.dump_reloc" natural i32)
(global "@dump_public" mutable i64 "internal" "0" "align 8")
(global "@dump_private" mutable "[16 x i64]" "internal" "zeroinitializer" "align 8")
(global "@region" mutable "[1024 x i64]" "internal" "zeroinitializer" "align 8")
(global "@marks" mutable i32 "internal" "0" "align 4")
{hints}
{lookup}
(native ("@main" (abi "" "")) i32 0 ({" ".join(slots)})
 (block "entry" () {" ".join(body)} (return {result})))
(newline)
""", count


def indexed(n):
    # A zero-extended byte fits exactly 256 elements. Removing even
    # one entry must restore the dynamic guard.
    data = ' '.join(f'(i64 "{i * 3}")' for i in range(n))
    return f"""(native-module 1)
(global "@values" constant "[{n} x i64]" "internal" (array {data}) "align 8")
(native ("@main" (abi "" "" "" "")) i32 2
 ((i32 "%argc") (ptr "%argv") (i32 "%ix") (i8 "%byte") (i64 "%n")
  (ptr "%p") (i64 "%val") (i64 "%expected") (i64 "%delta") (i32 "%ret"))
 (block "entry" ()
   (bind 2 (binary sub "" "256" 0))
   (bind 3 (cast trunc "" i32 2))
   (bind 4 (cast zext "" i8 3))
   (bind 5 (offset "inbounds nuw " "[{n} x i64]" ptr "@values" (i64 "0") (i64 4)))
   (bind 6 (read "" 5 8))
   (bind 7 (binary mul "" 4 "3"))
   (bind 8 (binary sub "" 6 7))
   (bind 9 (cast trunc "" i64 8))
   (return 9)))
(newline)
"""


def check_indexed(compiler, linker, tmp, env, read_text):
    import signal
    for n in (256, 255):
        obj, exe = tmp / f"table-{n}.o", tmp / f"table-{n}"
        source = indexed(n)
        subprocess.run([compiler, "--unit", "-", obj], input=source, text=True, env=env, check=True)
        code, _ = read_text(obj)
        # The first function ends before the generated span helper.
        main = code[:code.index(0xD65F03C0)]
        assert any(w >> 26 == 0b100101 for w in main) == (n == 255)
        if n == 256:
            assert any(w & 0xFFE0FC00 == 0xF8607800 for w in main)  # LDR Xt,[Xn,Xm,LSL #3]
        subprocess.run([linker, "-", exe], input=f"obj {obj}\nlib /usr/lib/libSystem.B.dylib\n",
                       text=True, env=env, check=True)
        for argc in (1, 2, 19):
            status = subprocess.run([exe, *(["x"] * (argc - 1))], env=env, timeout=5).returncode
            assert status == (-signal.SIGTRAP if n == 255 and argc == 1 else 0), (n, argc, status)
    return 6


def scalar_controls():
    # A local integer helper, negative immediate comparison, wrapped
    # logical mask, shifts in variable registers and two scalar edges.
    return """(native-module 1)
(native ("@main" (abi "" "" "" "")) i32 2
 ((i32 "%argc") (ptr "%argv") (i64 "%n") (i64 "%raw") (i64 "%aligned")
  (i64 "%shift") (i64 "%neg") (i64 "%back") (i1 "%ok") (i64 "%jump")
  (i64 "%answer") (i64 "%diff") (i32 "%status"))
 (block "entry" ()
  (bind 2 (cast zext "" i32 0))
  (bind 3 (binary add "" 2 "12"))
  (bind 4 (invoke "" "" "" "@align" "" (i64 "" 3)))
  (bind 5 (binary shl "" 4 2))
  (bind 6 (binary sub "" "0" 5))
  (bind 7 (binary ashr "" 6 2))
  (bind 8 (compare icmp "slt" i64 7 "-7"))
  (branch 8 (1 7) (2 "0")))
 (block "through" (9) (jump (2 9)))
 (block "end" (10)
  (bind 11 (binary add "" 10 "8"))
  (bind 12 (cast trunc "" i64 11))
  (return 12)))
(native ("@align" (abi "internal" "alwaysinline" "")) i64 1
 ((i64 "%raw") (i64 "%aligned"))
 (block "entry" () (bind 1 (binary and "" 0 "-8")) (return 1)))
(newline)
""", 1


def guarded_chain():
    return """(native-module 1)
(extern "@abort" void "" "")
(native ("@main" (abi "" "" "")) i32 1
 ((i32 "%argc") (i32 "%n") (i32 "%status"))
 (block "entry" ()
  (bind 1 (invoke "" "" "" "@outer" "" (i32 "" 0) (i32 "" "4")))
  (bind 2 (binary sub "" 1 "19"))
  (return 2)))
(native ("@outer" (abi "internal" "alwaysinline" "" "")) i32 2
 ((i32 "%a") (i32 "%b") (i32 "%n") (i32 "%s") (i32 "%v"))
 (block "entry" ()
  (bind 2 (invoke "" "" "" "@inner" "" (i32 "" 0)))
  (bind 3 (binary shl "" 1 "2"))
  (bind 4 (binary or "" 2 3))
  (return 4)))
(native ("@inner" (abi "internal" "alwaysinline" "")) i32 1
 ((i32 "%x") (i1 "%bad") (i32 "%v"))
 (block "entry" ()
  (bind 1 (compare icmp "ne" i32 0 "1"))
  (branch 1 (1) (2)))
 (block "reject" () (do (invoke "" "" "" "@abort" "")) (unreachable))
 (block "pass" () (bind 2 (binary add "" 0 "2")) (return 2)))
(newline)
""", 2


def successor_arguments():
    # The entry branch and its successor's first CALL have the same
    # definition cursor. Keeping a and b in x0/x1 until that call would
    # let the first outgoing move destroy the second argument.
    return """(native-module 1)
(native ("@main" (abi "" "")) i32 0 ((i64 "%x") (i64 "%d") (i32 "%status"))
 (block "entry" ()
  (bind 0 (invoke "" "" "" "@swap" "" (i64 "" "5") (i64 "" "12") (i1 "" "1")))
  (bind 1 (binary sub "" 0 "7"))
  (bind 2 (cast trunc "" i64 1))
  (return 2)))
(native ("@swap" (abi "internal" "noinline" "" "" "")) i64 3
 ((i64 "%a") (i64 "%b") (i1 "%flag") (i64 "%answer"))
 (block "entry" () (branch 2 (1) (2)))
 (block "left" ()
  (bind 3 (invoke "" "" "" "@diff" "" (i64 "" 1) (i64 "" 0)))
  (return 3))
 (block "right" () (return "0")))
(native ("@diff" (abi "internal" "noinline" "" "")) i64 2
 ((i64 "%x") (i64 "%y") (i64 "%d"))
 (block "entry" () (bind 2 (binary sub "" 0 1)) (return 2)))
(newline)
""", 1


def register_cycle():
    return """(native-module 1)
(native ("@main" (abi "" "" "")) i32 1
 ((i32 "%n") (i32 "%a") (i32 "%b") (i32 "%i") (i32 "%k") (i1 "%more") (i32 "%r"))
 (block "entry" () (jump (1 "0" "23" 0)))
 (block "again" (1 2 3)
  (bind 4 (binary sub "" 3 "1"))
  (bind 5 (compare icmp "ne" i32 4 "0"))
  (branch 5 (1 2 1 4) (2 1)))
 (block "done" (6) (return 6)))
(newline)
""", 6


def check(compiler, linker):
    count = 0
    with tempfile.TemporaryDirectory() as tmp:
        env = {"PATH": "/nonexistent"}
        read_text = runpy.run_path(str(Path(__file__).with_name("emacs-asm.py")))["text"]
        count += check_indexed(compiler, linker, Path(tmp), env, read_text)
        for generate in (module, scalar_controls, guarded_chain, successor_arguments, register_cycle, zero_storage, branches, register_pressure, scalar_passes,
                         ambiguous_store, disjoint_intervals, volatile_intervals, loop_phis, repeated_guard, guard_barrier, packed_values,
                         fill_tail, narrow_leaf, forwarding_thunks, dense_dispatch, dump_hints,
                         wide_backedge):
            source, checks = generate()
            count += checks
            app = Path(tmp) / f"values-{count}"
            obj = app.with_suffix(".o")
            subprocess.run([compiler, "--unit", "-", obj], input=source, text=True, env=env, check=True)
            if generate is scalar_controls:
                code, _ = read_text(obj)
                assert not any(w >> 26 == 0b100101 for w in code)
                assert any(w & 0xFFFFFC1F == 0xB1001C1F for w in code)  # CMN Xn,#7
                assert any(w & 0xFFE0FC00 == 0x9AC02000 for w in code)  # LSLV
                assert any(w & 0xFFE0FC00 == 0x9AC02800 for w in code)  # ASRV
            if generate is dense_dispatch:
                code, _ = read_text(obj)
                assert 0xD61F0140 in code  # BR X10 after the unsigned range test
            if generate is forwarding_thunks:
                code, _ = read_text(obj)
                calls = [pc for pc, word in enumerate(code) if word >> 26 == 0b100101]
                assert len(calls) == 1
                pc = calls[0]
                # Main bypasses the wrapper. The wrapper's B and the
                # leaf at the end both omit the frame and LR save.
                assert pc + (code[pc] & 0x3ffffff) == len(code) - 2
                # B +4, ADD X0,X0,#3, RET. No move into the return register.
                assert code[-3:] == [0x14000001, 0x91000c00, 0xd65f03c0]
            if generate is packed_values:
                code, _ = read_text(obj)
                assert 0x4EB18610 in code and 0x4E31BA10 in code  # ADD.4S and ADDV.16B
            if generate is fill_tail:
                code, _ = read_text(obj)
                assert 0x4E040D50 in code and 0x3C810530 in code  # DUP and post-index STR Q
            if generate is register_pressure:
                code, _ = read_text(obj)
                # Only @other needs a BL. The forward reference to @small
                # must inline. Both callers save and restore x27/x28.
                assert sum(word >> 26 == 0b100101 for word in code) == 1
                assert code.count(0xA9BF73FB) == code.count(0xA97B73BB) == 2
            if generate is scalar_passes:
                code, _ = read_text(obj)
                # x*3 is one shifted ADD, shared between both uses.
                assert sum(word & 0xFFE0FC00 == 0x8B000400 and
                           (word >> 5 & 31) == (word >> 16 & 31) for word in code) == 1
                assert not any(word & 0xFFE0FC00 == 0x9B007C00 for word in code)
                # No stack address should be materialized by ADD X9,X19,#imm.
                assert not any(word & 0xFFC003FF == 0x91000269 for word in code)
            if generate is volatile_intervals:
                code, _ = read_text(obj)
                assert any(word >> 26 == 0b100101 for word in code)
                assert any(word & 0xFFFFFC00 == 0x11004400 and 4 <= word & 31 <= 7 for word in code)
                assert not any(word & 0xFFFFFC00 == 0x11004C00 and 4 <= word & 31 <= 7 for word in code)
            if generate is disjoint_intervals:
                code, _ = read_text(obj)
                # ADD Xd,Xn,#17. Check physical reuse, not just arithmetic.
                dests = [word & 31 for word in code if word & 0xFFFFFC00 == 0x91004400]
                assert len(dests) == 12 and all(r < 8 for r in dests)
                assert 0xA9BF7BFD not in code  # No frame record in the leaf.
                assert len(set(dests)) < len(dests)
            if generate in (loop_phis, ambiguous_store):
                code, _ = read_text(obj)
                assert not any(word & 0xFFC003FF == 0x91000269 for word in code)
                if generate is loop_phis:
                    # The final multiply may be fused with the subtraction.
                    products = [pc for pc, word in enumerate(code)
                                if word & 0xFFE0FC00 == 0x1B007C00 or word & 0xFFE08000 == 0x1B008000]
                    headers = [pc + (word & 0x3FFFFFF) - (1 << 26)
                               for pc, word in enumerate(code) if word >> 25 == 0b0001011]
                    assert len(products) == 2 and len(headers) == 1
                    assert products[0] < headers[0] < products[1]
            if generate in (repeated_guard, guard_barrier):
                code, _ = read_text(obj)
                assert sum(word >> 26 == 0b100101 for word in code) == (2 if generate is guard_barrier else 1)
            if generate is repeated_guard:
                count += span_predicate(code, compiler, linker, Path(tmp), env)
                count += span_predicate(code, compiler, linker, Path(tmp), env, static=True)
            manifest = f"obj {obj}\nlib /usr/lib/libSystem.B.dylib\n"
            subprocess.run([linker, "-", app], input=manifest, text=True, env=env, check=True)
            subprocess.run([app], env=env, check=True)
            if generate is guarded_chain:
                import signal
                assert subprocess.run([app, "invalid"], env=env, timeout=5).returncode == -signal.SIGABRT
            if generate is register_cycle:
                code, _ = read_text(obj)
                assert 0xA9BF7BFD not in code
                for n in range(1, checks):
                    assert subprocess.run([app, *(["x"] * n)], env=env, timeout=5).returncode == (n % 2) * 23
            if generate is zero_storage:
                assert app.stat().st_size < 524288
                assert subprocess.run([app, "even"], env=env).returncode == 1
            if generate in (fill_tail, dense_dispatch):
                for n in range(1, checks):
                    subprocess.run([app, *(["x"] * n)], env=env, check=True, timeout=5)
            if generate in (ambiguous_store, loop_phis):
                subprocess.run([app, "second"], env=env, check=True)
    print(f"{count} arithmetic, control-flow and SSA checks passed")


if __name__ == "__main__":
    check(*sys.argv[1:])
