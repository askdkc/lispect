"""Run native Lisp, C, C++, Objective-C and saved SSA through the shared selector."""
from pathlib import Path
import os
import runpy
import shlex
import shutil
import signal
import struct
import subprocess
import sys
import tempfile


cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
read_text = runpy.run_path(str(Path(__file__).with_name("emacs-asm.py")))["text"]
series = Path(__file__).with_name("native-series.lir").read_text()
mask = (1 << 64) - 1


def run(*args, **kwargs):
    return subprocess.check_output(args, timeout=20, **kwargs)


def signed(n):
    return ((n + (1 << 63)) & mask) - (1 << 63)


def sum_squares(t):
    return t * (t - 1) * (2 * t - 1) // 6


def check_bounds(root):
    # Use a separate driver so every index comes from the ABI. A read
    # with a mask of 15 needs a full 16 bytes, even through an extension.
    table = """(native-module 1)
(global "@data" constant "[16 x i8]" "internal" (octets "ABCDEFGHIJKLMNOP") "align 1")
(native ("@get" (abi "" "" "")) i64 1
 ((i64 "%arg") (i8 "%byte") (i8 "%bits") (i64 "%i") (ptr "%p") (i8 "%v") (i64 "%out"))
 (block "entry" ()
   (bind 1 (cast trunc "" i64 0))
   (bind 2 (binary and "" 1 "15"))
   (bind 3 (cast zext "" i8 2))
   (bind 4 (offset "" "[16 x i8]" ptr "@data" (i64 "0") (i64 3)))
   (bind 5 (read "" 4 1))
   (bind 6 (cast zext "" i8 5))
   (return 6)))
(newline)
"""
    branch = """(native-module 1)
(native ("@get" (abi "" "" "")) i64 1
 ((i64 "%arg") (ptr "%base") (i1 "%ok") (ptr "%p") (i64 "%v"))
 (block "entry" ()
   (bind 1 (stack "[16 x i64]" 8))
   (bind 2 (compare icmp "ult" i64 0 "16"))
   (branch 2 (1) (2)))
 (block "body" ()
   (bind 3 (offset "" "i64" ptr 1 (i64 0)))
   (write "" i64 "33" 3 8)
   (bind 4 (read "" 3 8))
   (return 4))
 (block "other" () (return "99")))
(newline)
"""
    # Only an unaliased, nonvolatile temporary conveys the mask proof.
    local = """(native-module 1)
(native ("@get" (abi "" "" "")) i64 1
 ((i64 "%arg") (ptr "%base") (i64 "%bits") (ptr "%tmp") (i64 "%key") (ptr "%p") (i64 "%v"))
 (block "entry" ()
   (bind 1 (stack "[16 x i64]" 8))
   (jump (1)))
 (block "body" ()
   (bind 2 (binary and "" 0 "15"))
   (bind 3 (stack "i64" 8))
   (write "" i64 2 3 8)
   (bind 4 (read "" 3 8))
   (bind 5 (offset "" "i64" ptr 1 (i64 4)))
   (write "" i64 4 5 8)
   (bind 6 (read "" 5 8))
   (return 6)))
(newline)
"""
    # Include the false edge, a join, negative signed values, and a
    # multi-byte read whose last byte falls outside the allocation.
    cases = [
        (table, False, [65, 80, 65, 80]),
        (table.replace('"15"', '"31"'), True, [65, 80, None, None]),
        (table.replace('zext "" i8 2', 'sext "" i8 2'), False, [65, 80, 65, 80]),
        (table.replace('zext "" i8 2', 'sext "" i8 1'), True, [65, 80, None, None]),
        (table.replace('(i8 "%v")', '(i16 "%v")').replace('zext "" i8 5', 'zext "" i16 5'),
         True, [65, None, 65, None]),
        (branch, False, [33, 33, 99, 99]),
        (branch.replace('"ult"', '"uge"').replace('(1) (2)', '(2) (1)'), False, [33, 33, 99, 99]),
        (branch.replace('"ult"', '"slt"'), True, [33, 33, 99, None]),
        (branch.replace('(return "99")', '(jump (1))'), True, [33, 33, None, None]),
        (branch.replace('"16"', '"17"'), True, [33, 33, None, 99]),
        (local, False, [0, 15, 0, 15]),
        (local.replace('read "" 3', 'read "volatile " 3'), True, [0, 15, 0, 15]),
    ]
    caller = root / "probe.c"
    caller.write_text("""
extern unsigned long get(unsigned long);
int main(int argc, char **argv) {
    unsigned long args[] = {0, 15, 16, ~0UL};
    return get(args[argc-1]) & 255;
}
""")
    for i, (src, guard, results) in enumerate(cases):
        obj = root / f"probe{i}.o"
        exe = root / f"probe{i}"
        run(unit, "--unit", "-", obj, input=src, text=True)
        code, _ = read_text(obj)
        assert any(w >> 26 == 0b100101 for w in code) == guard, i
        run("clang", caller, obj, "-o", exe)
        for n, expected in enumerate(results):
            rc = subprocess.run([exe, *(["x"] * n)], timeout=5).returncode
            assert rc == (-signal.SIGTRAP if expected is None else expected), (i, n, rc)


def check_call_facts(root):
    # The first and last reads use the same checked address. The middle
    # read relies on a masked input *and* a separate function's body.
    src = """(native-module 1)
(global "@data" mutable "[8 x i8]" "internal" (octets "ABCDEFGH") "align 1")
(native ("@look" (abi "" "" "" "")) i64 2
 ((i64 "%i") (i64 "%x") (ptr "%p") (i8 "%a") (i64 "%small") (i64 "%key")
  (ptr "%q") (i8 "%b") (i8 "%c") (i8 "%diff") (i8 "%res") (i64 "%n"))
 (block "entry" ()
   (bind 2 (offset "" "i8" ptr "@data" (i64 0)))
   (bind 3 (read "" 2 1))
   (bind 4 (binary and "" 1 "63"))
   (bind 5 (invoke "" "" "" "@bucket" "" (i64 "" 4)))
   (bind 6 (offset "" "i8" ptr "@data" (i64 5)))
   (bind 7 (read "" 6 1))
   (bind 8 (read "" 2 1))
   (bind 9 (binary sub "" 8 3))
   (bind 10 (binary add "" 7 9))
   (bind 11 (cast zext "" i8 10))
   (return 11)))
(newline)
(native ("@bucket" (abi "internal" "noinline" "")) i64 1
 ((i64 "%x") (i64 "%high") (i64 "%low") (i64 "%key") (i1 "%zero"))
 (block "entry" ()
   (bind 1 (binary lshr "" 0 "3"))
   (bind 2 (binary and "" 0 "7"))
   (bind 3 (binary xor "" 1 2))
   (bind 4 (compare icmp "eq" i64 0 "0"))
   (branch 4 (1) (2)))
 (block "zero" () (return "0"))
 (block "other" () (return 3)))
(newline)
"""
    caller = root / "call.c"
    caller.write_text("""
extern unsigned long look(unsigned long, unsigned long);
int main(int argc, char **argv) {
    unsigned long args[] = {0, 10, 64};
    return look(argc == 4 ? 8 : 0, args[(argc-1) % 3]);
}
""")
    trap = -signal.SIGTRAP
    # Count the call itself as well as each remaining span call.
    for i, (module, calls, expected) in enumerate([
        (src, 2, [65, 68, 65, trap]),
        (src.replace('"63"', '"127"'), 3, [65, 68, trap, trap]),
        (src.replace('(return "0")', '(return "8")'), 3, [trap, 68, trap, trap]),
        (src.replace('"internal" "noinline"', '"" "noinline"'), 4, [65, 68, 65, trap]),
        (src.replace('(bind 1 (binary lshr', '(write "" i8 "66" "@data" 1) (bind 1 (binary lshr'),
         4, [67, 69, 67, trap]),
    ]):
        obj = root / f"calls{i}.o"
        exe = root / f"calls{i}"
        run(unit, "--unit", "-", obj, input=module, text=True)
        code, _ = read_text(obj)
        assert sum(w >> 26 == 0b100101 for w in code) == calls, i
        run("clang", caller, obj, "-o", exe)
        for n, value in enumerate(expected):
            rc = subprocess.run([exe, *(["x"] * n)], timeout=5).returncode
            assert rc == value, (i, n, rc)


def check_sparse_switch(root):
    # Empty edges can branch directly. The two edges to the same block
    # must still select different arguments, including a negative label.
    src = """(native-module 1)
(native ("@dispatch" (abi "" "" "")) i32 1
 ((i32 "%key") (i32 "%value"))
 (block "entry" ()
   (case i32 0 (3) ("40" (1)) ("-1" (2 "11")) ("70000" (2 "12")) ("4095" (1)) ("0" (1))))
 (block "match" () (return "10"))
 (block "merge" (1) (return 1))
 (block "other" () (return "13")))
(newline)
"""
    obj, exe = root / "dispatch.o", root / "dispatch"
    run(unit, "--unit", "-", obj, input=src, text=True)
    code, _ = read_text(obj)
    selector = next(w & 31 for w in code if w & 0xFF000000 == 0x34000000)
    for label in (40, 4095):
        pos = code.index(0x7100001F | selector << 5 | label << 10)  # cmp Wn, #label
        assert code[pos + 1] & 0xFF00001F == 0x54000000  # b.eq
    assert selector < 31
    caller = root / "switch.c"
    caller.write_text("""
extern int dispatch(int);
int main(void) {
    return dispatch(40)!=10 || dispatch(4095)!=10 || dispatch(-1)!=11 ||
           dispatch(70000)!=12 || dispatch(0)!=10 || dispatch(4096)!=13;
}
""")
    run("clang", caller, obj, "-o", exe)
    run(exe)


def check_guarded_dispatch(root):
    # A matching ABI alone does not prove that a helper checks p < end.
    src = """(native-module 1)
(native ("@dispatch_bytes" (abi "" "" "" "" "" "")) i32 4
 ((ptr "%ctx") (ptr "%p") (ptr "%end") (i32 "%kind") (i1 "%ok") (i32 "%v"))
 (block "entry" () (bind 4 (compare icmp "ult" ptr 1 2)) (branch 4 (1) (2)))
 (block "choices" () (case i32 3 (3) ("4" (4)) ("5" (5)) ("6" (6))))
 (block "empty" () (return "0"))
 (block "fallback" () (return "1"))
 (block "low" () (return "2"))
 (block "mid" ()
   (bind 5 (invoke "" "" "" "@unchecked" "" (ptr "" 0) (ptr "" 1) (ptr "" 2)))
   (return 5))
 (block "high" () (return "4")))
(newline)
(native ("@unchecked" (abi "internal" "" "" "" "")) i32 3
 ((ptr "%ctx") (ptr "%p") (ptr "%end"))
 (block "entry" () (return "3")))
(newline)
"""
    obj, exe = root / "guarded.o", root / "guarded"
    run(unit, "--unit", "-", obj, input=src, text=True)
    caller = root / "guarded.c"
    caller.write_text("""
extern int dispatch_bytes(void *, char *, char *, int);
int main(void) {
    char a[2] = {0};
    int expected[] = {1,2,3,4,1};
    for (int k=3; k<=7; ++k)
        if (dispatch_bytes(0,a,a,k) || dispatch_bytes(0,a+1,a,k) ||
            dispatch_bytes(0,a,a+1,k)!=expected[k-3]) return 1;
    return 0;
}
""")
    run("clang", caller, obj, "-o", exe)
    run(exe)


def check_tail_exit(root):
    # The slow path swaps the incoming registers. A sequential argument
    # shuffle would compute x-x. The fast path has no reason to save LR.
    src = """(native-module 1)
(native ("@select_value" (abi "" "" "" "")) i64 2
 ((i64 "%x") (i64 "%y") (i1 "%ok") (i64 "%r"))
 (block "entry" () (bind 2 (compare icmp "eq" i64 0 "0")) (branch 2 (1) (2)))
 (block "fast" () (return "41"))
 (block "slow" () (bind 3 (invoke "" "" "" "@difference" "" (i64 "" 1) (i64 "" 0))) (return 3)))
(newline)
(native ("@difference" (abi "internal" "" "" "")) i64 2
 ((i64 "%a") (i64 "%b") (i64 "%r"))
 (block "entry" () (jump (1)))
 (block "body" () (bind 2 (binary sub "" 0 1)) (return 2)))
(newline)
"""
    caller = root / "tail.c"
    caller.write_text("""
extern long select_value(long, long);
int main(void) {
    return select_value(0,11) != 41 || select_value(4,11) != 7 || select_value(9,1) != -8;
}
""")
    for eligible in (True, False):
        obj = root / f"tail-{eligible}.o"
        exe = root / f"tail-{eligible}"
        program = src if eligible else src.replace('(abi "internal"', '(abi ""')
        run(unit, "--unit", "-", obj, input=program, text=True)
        code, _ = read_text(obj)
        assert any(w >> 26 == 0b100101 for w in code) != eligible
        run("clang", caller, obj, "-o", exe)
        run(exe)


def check_loop_paths(root):
    # A full incoming register bank, a seven-way parallel copy, and a
    # backedge. The outgoing tuple rotates several still-live words.
    program = """(native-module 1)
(global "@data" mutable "[16 x i64]" "internal" "zeroinitializer" "align 8")
(native ("@rotate" (abi "" "" "" "" "" "" "" "" "" "")) i64 8
 ((i64 "%a") (i64 "%b") (i64 "%c") (i64 "%d") (i64 "%e") (i64 "%f") (i64 "%g") (i64 "%n")
  (i64 "%left") (i64 "%right") (i64 "%x") (i64 "%y") (i64 "%z") (i64 "%u") (i64 "%v") (i64 "%w") (i64 "%t")
  (i1 "%done") (i64 "%next") (i64 "%sum") (i64 "%p") (i64 "%q") (i64 "%r") (i64 "%s") (i64 "%vw") (i64 "%result"))
 (block "entry" ()
   (bind 8 (binary add "" 0 5))
   (bind 9 (binary sub "" 1 6))
   (jump (1 8 9 2 3 4 5 7)))
 (block "test" (10 11 12 13 14 15 16)
   (bind 17 (compare icmp "eq" i64 16 "0"))
   (branch 17 (3) (2)))
 (block "step" ()
   (bind 18 (binary sub "" 16 "1"))
   (bind 19 (binary add "" 10 11))
   (jump (1 11 12 13 14 15 19 18)))
 (block "exit" ()
   (bind 20 (binary sub "" 10 11))
   (bind 21 (binary mul "" 12 "3"))
   (bind 22 (binary add "" 20 21))
   (bind 23 (binary sub "" 22 13))
   (bind 24 (binary sub "" 14 15))
   (bind 25 (binary add "" 23 24))
   (return 25)))
(newline)
(native ("@fill" (abi "" "" "" "" "")) i64 3
 ((ptr "%row") (i64 "%limit") (i64 "%seed") (ptr "%field") (i64 "%i") (i64 "%sum")
  (i1 "%again") (i64 "%v") (ptr "%dst") (i64 "%next") (i64 "%total"))
 (block "entry" ()
   (bind 3 (offset "" "i8" ptr 0 (i64 "8")))
   (jump (1 "0" 2)))
 (block "test" (4 5)
   (bind 6 (compare icmp "ult" i64 4 1))
   (branch 6 (2) (3)))
 (block "body" ()
   (bind 7 (read "" 3 8))
   (bind 8 (offset "" "[16 x i64]" ptr "@data" (i64 "0") (i64 4)))
   (write "" i64 7 8 8)
   (bind 9 (binary add "" 4 "1"))
   (bind 10 (binary add "" 5 7))
   (write "" i64 10 3 8)
   (jump (1 9 10)))
 (block "exit" () (return 5)))
(newline)
"""
    obj = root / "paths.o"
    run(unit, "--unit", "-", obj, input=program, text=True)
    code, _ = read_text(obj)
    # The fixed span check must still trap, even when the call is inlined.
    assert any(code[i:i + 3] == [0xFA4B2180, 0x54000042, 0xD42AA240]
               for i in range(len(code) - 2))
    caller = root / "paths.c"
    caller.write_text("""
typedef unsigned long u64;
extern u64 rotate(u64,u64,u64,u64,u64,u64,u64,u64), fill(u64*,u64,u64);
int main(int argc, char **argv) {
  u64 row[] = {47, 5, 23};
  if (argc > 1) return fill(row,17,8) == 1;
  u64 x=14, y=-3, z=17, u=31, v=8, w=11;
  for (u64 n=0;n<400;n++) {
    if (rotate(3,2,17,31,8,11,5,n) != x-y+3*z-u+v-w) return 1;
    u64 next=x+y;
    x=y; y=z; z=u; u=v; v=w; w=next;
  }
  if (fill(row,0,7)!=7 || row[1]!=5) return 2;
  if (fill(row,16,7)!=(12UL<<15) || row[1]!=(12UL<<15)) return 3;
  return row[0]!=47 || row[2]!=23;
}
""")
    exe = root / "paths"
    run("clang", caller, obj, "-o", exe)
    run(exe)
    assert subprocess.run([exe, "overflow"], timeout=5).returncode == -signal.SIGTRAP


with tempfile.TemporaryDirectory(prefix="shared arm64 ") as tmp:
    root = Path(tmp)
    check_bounds(root)
    check_call_facts(root)
    check_loop_paths(root)
    check_sparse_switch(root)
    check_guarded_dispatch(root)
    check_tail_exit(root)
    no_tool = {"PATH": "/nonexistent"}
    # Only permit Clang as a source frontend or linker.
    clang = shutil.which("clang")
    for driver in ("clang", "clang++"):
        wrapper = root / driver
        wrapper.write_text(f"""#!/bin/sh
case " $* " in
  *" -c "*|*" -fno-vectorize "*|*" -fno-slp-vectorize "*) exit 81 ;;
  *" -emit-llvm "*|*"native.o "*) exec {shlex.quote(shutil.which(driver))} "$@" ;;
  *) exit 82 ;;
esac
""")
        wrapper.chmod(0o755)
    # No Python packet packing or per-source make on the prepared path.
    for name in ("python3", "make", "as"):
        blocked = root / name
        blocked.write_text("#!/bin/sh\nexit 83\n")
        blocked.chmod(0o755)
    env = dict(os.environ, PATH=f"{root}:{os.environ['PATH']}")
    native = root / "native"
    source = root / "native.lisp"
    source.write_text("""(defun mix ((x i64) (y i64) (z i64)) i64 (+ (* x y) z))
(print (mix (arg-int 0) (arg-int 1) (arg-int 2)))
""")
    run(cli, "build", "--arm64", source, "-o", native, env=no_tool)
    assert struct.pack("<I", 0x9B051887) in native.read_bytes()  # madd x7,x4,x5,x6
    for x, y, z in [(7, 11, 5), (-3, 17, -4), (2**62, 5, 1), (2**63 - 1, 2, 2)]:
        assert int(run(native, str(x), str(y), str(z))) == signed(x * y + z)

    objects = []
    declarations = []
    results = []
    for ext in ("c", "m", "cpp"):
        src = root / f"mix.{ext}"
        obj = root / f"mix-{ext}.o"
        body = []
        for ty, name, expr, args, value in (
                ("unsigned long", "mix", "a*b+c", "~0UL,2,1", "~0UL"),
                ("long", "signed_mix", "a*b+c", "-3,17,4", "-47"),
                ("int", "small", "a*b+c", "3,-11,-7", "-40"),
                ("int", "diff", "c-a*b", "-3,17,4", "55")):
            sig = f"{ty} {name}_{ext}({ty} a, {ty} b, {ty} c)"
            declarations.append(f"extern {sig};")
            body.append(f"{sig} {{ return {expr}; }}")
            results.append(f"if ({name}_{ext}({args}) != {value}) return 90;")
        if ext == "cpp":
            body = ['extern "C" {', *body, '}']
        src.write_text("\n".join(body) + "\n")
        run(cli, "compile", src, "-c", "-o", obj, env=env)
        code, _ = read_text(obj)
        assert len(code) == 8 and code[1::2] == [0xD65F03C0] * 4, code
        assert [v & 0xFFE0801F for v in code[::2]] == [
            0x9B000000, 0x9B000000, 0x1B000000, 0x1B008000], code
        objects.append(obj)

    # The same native series reduction must be selected in both object paths.
    obj = root / "series.o"
    run(unit, "--unit", "-", obj, input=series, text=True, env=no_tool)
    code, _ = read_text(obj)
    packet = run(unit, "--arm64", input=series, text=True, env=no_tool)
    assert code == [int(word) for word in packet.split()[1:]]
    assert 2600861824 in code  # triangular number from ao-series
    objects.append(obj)
    # A quadratic step uses the same forward differences in both emitters.
    nonlinear = series.replace("@series", "@squares").replace('mul "" 3 "3"', 'mul "" 3 3')
    square = root / "square.o"
    run(unit, "--unit", "-", square, input=nonlinear, text=True, env=no_tool)
    code, _ = read_text(square)
    packet = run(unit, "--arm64", input=nonlinear, text=True, env=no_tool)
    assert code == [int(word) for word in packet.split()[1:]]
    assert 2600995362 in code  # madd x2,x17,x8,x2 for the second difference
    objects.append(square)
    # Products involving the carry must remain loops.
    dependent = nonlinear.replace("@squares", "@dependent").replace('mul "" 3 3', 'mul "" 3 4')
    loop = root / "dependent.o"
    run(unit, "--unit", "-", loop, input=dependent, text=True, env=no_tool)
    assert 2600995362 not in read_text(loop)[0]
    objects.append(loop)
    cases = [(0, 0, 7), (13, 1, -1), (-2, 7, 3), (0, 1, 0), (-9, -1, 9),
             (-(2**63), 2**63 - 1, 13), (0, 2**63 - 1, 2**63 - 1)]
    checks = []
    for i, (lo, hi, seed) in enumerate(cases):
        n = max(0, hi - lo)
        expected = seed + 3 * (n * (lo + hi - 1) // 2) + 11 * n
        args = ",".join(f"(long)0x{v & mask:x}UL" for v in (lo, hi, seed))
        checks.append(f"if ((unsigned long)series({args}) != 0x{expected & mask:x}UL) return {i+1};")
        expected = seed + sum_squares(lo + n) - sum_squares(lo) + 11 * n
        checks.append(f"if ((unsigned long)squares({args}) != 0x{expected & mask:x}UL) return {i+11};")
    main = root / "caller.c"
    main.write_text("\n".join(declarations) + """
extern long series(long,long,long), squares(long,long,long), dependent(long,long,long);
int main(void) {
  if (squares(0,4,7)!=65) return 91;
  if (dependent(0,3,7)!=152) return 92;
""" + "\n".join(results + checks) + "\nreturn 0; }\n")
    caller = root / "caller.o"
    run(cli, "compile", main, "-c", "-o", caller, env=env)
    run(clang, caller, *objects, "-o", root / "test")
    run(root / "test", env=no_tool)
print("Shared ARM64 bounds, call facts, sparse switches, tail transfers, MADD/MSUB and series passed")
