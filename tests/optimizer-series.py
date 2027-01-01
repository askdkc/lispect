"""Read-only series projection and the two direct ARM64 output paths."""
import json
import os
from pathlib import Path
from random import Random
import runpy
import sys
from tempfile import TemporaryDirectory

from optimizer_driver import ROOT, build, compare, run, script

LP = Path(sys.argv[1]).resolve(strict=True)
UNIT = Path(sys.argv[2]).resolve(strict=True)
AFFINE = (ROOT / "tests/native-series.lir").read_text()
SQUARES = AFFINE.replace("@series", "@squares").replace('mul "" 3 "3"', 'mul "" 3 3')
SOURCE = """(defun integrate ((lo i64) (hi i64) (seed i64)) i64
  (fold (position lo hi) (state seed) (+ state (+ (* position 3) 11))))
(print (integrate (arg-int 0) (arg-int 1) (arg-int 2)))"""
OBJECT = runpy.run_path(str(ROOT / "tests/emacs-asm.py"))["text"]
NO_TOOL = dict(os.environ, PATH="/nonexistent")
ENABLE = ["--opt-in", "series.quadratic"]
MIN, MAX = -(1 << 63), (1 << 63)-1


def report(file):
    parsed = json.loads(file.read_text())
    assert parsed["schema"] == 1
    region, = parsed["regions"]
    return region


def ssa_pair(d, label, text, flags=(), *, env=NO_TOOL):
    packet, obj = d/(label+"-packet.json"), d/(label+"-object.json")
    output = d/(label+".o")
    words = run(UNIT, "--arm64", *flags, "--opt-report", packet, source=text, env=env)
    run(UNIT, "--unit", "-", output, *flags, "--opt-report", obj, source=text, env=env)
    a, b = report(packet), report(obj)
    assert a["path"] == "ssa/packet" and b["path"] == "ssa/object"
    for key in ("rule", "selected", "authorized", "arithmetic", "decision", "reason"):
        assert a[key] == b[key], (key, a, b)
    if a["authorized"]:
        assert [int(x) for x in words.split()[1:]] == OBJECT(output)[0]
    return output, words, a


def projection(d):
    cases = [(SOURCE, AFFINE, "series.affine", 69),
             (SOURCE.replace("position 3", "position position"), SQUARES, "series.quadratic", 65)]
    for i, (source, lir, name, expected) in enumerate(cases):
        old, notes = build(LP, d, "native"+str(i), ["--arm64"], source)
        plain = d/"plain"
        run(LP, "build", "--arm64", "-", "-o", plain, source=source)
        assert old.read_bytes() == plain.read_bytes(), "a log changed the executable"
        new, disabled = build(LP, d, "stopped"+str(i), ["--arm64", "--disable-rule", name], source)
        assert disabled[0]["selected"] == "original" and not disabled[0]["authorized"]
        assert old.read_bytes() != new.read_bytes()
        for exe in (old, new):
            assert int(run(exe, "0", "4", "7")) == expected, name
            assert run(exe, "4", "-1", "-9") == "-9\n"
        obj, packet, row = ssa_pair(d, str(i), lir)
        for record in (notes[0], row):
            assert record["rule"] == name and record["selected"] == "series"
            assert record["agreement"] and record["authorized"] and record["emitted"]
            assert record["arithmetic"] == "i64-wrap" and record["order"] == "ascending"
            assert record["domain"] == "signed-half-open" and record["step"] == 1
        assert packet == run(UNIT, "--arm64", source=lir, env=NO_TOOL)
        plain_obj = d/f"plain{i}.o"
        run(UNIT, "--unit", "-", plain_obj, source=lir, env=NO_TOOL)
        assert obj.read_bytes() == plain_obj.read_bytes()
        disabled_obj, disabled_code, log = ssa_pair(d, "off"+str(i), lir, ["--disable-rule", name])
        assert not log["authorized"] and log["selected"] == "original"
        assert disabled_obj.read_bytes() != obj.read_bytes() and disabled_code != packet
    for j, (a, b) in enumerate([
            ('mul "" 3 3', 'mul "" 3 4'),
            ('mul "" 3 3', 'mul "nsw " 3 3'),
            ('add "" 3 "1"', 'add "nuw " 3 "1"'),
            ('add "" 3 "1"', 'add "" 3 "2"'),
            ('"slt"', '"ult"'),
            ('add "" 4 7', 'add "" 4 4'),
            ('(return 4)', '(return 3)'),
    ]):
        assert SQUARES.count(a) == 1
        _, _, row = ssa_pair(d, "invalid"+str(j), SQUARES.replace(a, b))
        assert not row["authorized"] and not row["emitted"], (a, b, row)
    prior = d/"prior.o"
    prior.write_bytes(b"prior")
    run(UNIT, "--unit", "-", prior, "--opt-report", prior, source=SQUARES, error="E_USAGE")
    run(UNIT, "--arm64", "--opt-in", "window.residual", source=SQUARES, error="E_USAGE")
    assert prior.read_bytes() == b"prior"
    print("shared decisions 2/2 on Lispect and both SSA encoders, 7 non-series retained")


def signed(n):
    return (n-MIN) % (1 << 64) + MIN


def exact(lo, hi, seed, a, b, c):
    if hi <= lo:
        return seed

    def prefix(x):
        return (a*x*(x-1)*(2*x-1)//6 + b*x*(x-1)//2 + c*x)

    return signed(seed+prefix(hi)-prefix(lo))


def small_inputs():
    rng = Random(443)
    cases = []
    for i in range(10008):
        lo = rng.choice([MIN, MAX-100, signed(rng.getrandbits(64)), rng.randint(-40, 40)])
        n = i % 97 - 4
        hi = max(MIN, min(MAX, lo+n))
        seed, a, b, c = (signed(rng.getrandbits(64)) for _ in range(4))
        cases.append((lo, hi, seed, a, b, c))
    return cases


def large_inputs():
    cases = [(MIN, MAX, -14, MAX, MIN, -7), (MAX-1, MAX, MIN, -1, 1, MAX),
             (MAX-2, MAX, 11, MIN, MAX, MIN), (MAX, MIN, 0, 91, 4, 1)]
    for n in [0, 1, 2, 3, 4, 5, 6, *((1 << 31)+x for x in range(-7, 3)), (1 << 63)+1]:
        cases.append((MIN, MIN+n, signed(n*7), signed(n*10001), MAX, MIN))
        cases.append((MAX-n, MAX, MAX, MIN, -17, signed(971*n)))
    return cases


def direct(d, short, wide):
    source = """(defun reduce-poly ((l i64) (u i64) (z i64) (a i64) (b i64) (c i64)) i64
 (fold (j l u) (s z) (+ s (* a j j) (* b j) c)))
(print (reduce-poly (arg-int 0) (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4) (arg-int 5)))"""
    smt = run(LP, "emit-proof", *ENABLE, "-", source=source, env=NO_TOOL)
    assert run("z3", "-in", source=smt).splitlines() == ["sat", "unsat"]*12
    src = script(source, "reduce-poly", 6)
    disabled, _ = build(LP, d, "loop", ["--arm64", "--disable-rule", "series.quadratic"], src)
    standard, _ = build(LP, d, "default", ["--arm64"], src)
    fast, info = build(LP, d, "exact", ["--arm64", *ENABLE], src)
    assert info[0]["selected"] == "bounded-series", info[0]
    assert info[0]["obligations"] == {"expected": 12, "passed": 12}
    assert fast.read_bytes() != standard.read_bytes()
    assert info[0]["guard"]["width"] == [1, 2147483647]
    short_expected = [signed(z + sum(a*i*i + b*i + c for i in range(lo, hi)))
                      for lo, hi, z, a, b, c in short]
    assert short_expected == [exact(*row) for row in short]
    compare(disabled, short, short_expected)
    for exe in (standard, fast):
        compare(exe, short+wide, short_expected + [exact(*row) for row in wide])
    fallback = d/"no-z3"
    log = d/"no-z3.json"
    run(LP, "build", "--arm64", *ENABLE, "--opt-report", log, "-", "-o", fallback, source=src, env=NO_TOOL)
    assert fallback.read_bytes() == standard.read_bytes()
    decision = json.loads(log.read_text())["regions"][0]
    assert not decision["authorized"] and decision["selected"] == "series"
    cubic = src.replace("(* a j j)", "(* a j j j)")
    third, log = build(LP, d, "third", ["--arm64", *ENABLE], cubic)
    assert log[0]["rule"] == "series.cubic" and log[0]["selected"] == "series"

    def cube(l, h, z, a, b, c):
        def prefix(t):
            return a*(t*(t-1)//2)**2 + b*t*(t-1)//2 + c*t
        return signed(z + prefix(max(h, l))-prefix(l))

    compare(third, short+wide, [cube(*row) for row in short+wide])
    # Equal operands are identified by their DAG node, independently
    # of their spelling. Exercise both operand orders and the base 1.
    for k, expr in enumerate(["(let ((y (+ (* j a) b))) (+ s (+ (* y y) c)))",
                              "(+ (+ c (* (+ b (* a j)) (+ (* a j) b))) s)",
                              "(+ (+ (* (+ j b) (+ j b)) c) s)",
                              "(+ s (* (* a j) (* a j)))"]):
        variant = src.replace("(+ s (* a j j) (* b j) c)", expr)
        square, info = build(LP, d, "affine-square"+str(k), ["--arm64", *ENABLE], variant)
        assert info[0]["selected"] == "bounded-series"
        def shifted(l, h, z, a, b, c):
            if k == 2:
                a = 1
            if k == 3:
                b = c = 0
            return exact(l, h, z, a*a, 2*a*b, b*b+c)
        compare(square, short+wide, [shifted(*row) for row in short+wide])
    print("shifted squares", 4*(len(short)+len(wide)), "signed and full-width inputs")
    print("ARM64 direct", len(short), "short and", len(wide), "boundary intervals, quadratic and cubic")


def objects(d, short, wide):
    obj, _, record = ssa_pair(d, "boundary", SQUARES, ENABLE, env=os.environ)
    assert record["selected"] == "bounded-series" and record["obligations"]["passed"] == 12
    old, _, record = ssa_pair(d, "no-solver", SQUARES, ENABLE)
    assert not record["authorized"] and record["selected"] == "series"
    assert old.read_bytes() == (d/"1.o").read_bytes()
    code = OBJECT(obj)[0]
    i = code.index(0xD35FFC6A)  # unsigned width shifted right by 31
    assert code[i+1] == 0xB500014A and code[i+2:i+10] == [
        0xB201F3E9, 0x91000529, 0x9B097CEA, 0x9B097D0E,
        0xF100015F, 0x9A8A40EA, 0x9A8841C8, 0x9B087D48]
    cube_source = SQUARES.replace("@squares", "@cubes").replace(
        'add "" 6 "11"', 'mul "" 6 3')
    cube, _, record = ssa_pair(d, "cubic", cube_source, ENABLE)
    assert record["rule"] == "series.cubic" and record["selected"] == "series"
    # Same bytes in both emission paths. Execute through the system ABI.
    main = d/"call.c"
    main.write_text(r"""
#include <inttypes.h>
#include <stdio.h>
extern int64_t squares(int64_t, int64_t, int64_t);
extern int64_t cubes(int64_t, int64_t, int64_t);
int main(void) {
    int64_t l, h, s;
    while (scanf("%" SCNd64 "%" SCNd64 "%" SCNd64, &l, &h, &s) == 3)
        printf("%" PRId64 " %" PRId64 "\n", squares(l,h,s), cubes(l,h,s));
    return ferror(stdin);
}
""")
    exe = d/"abi"
    run("clang", "-O3", main, obj, cube, "-o", exe)
    data = [row[:3] for row in short+wide]
    answers = run(exe, source="".join("%d %d %d\n" % row for row in data)).splitlines()
    assert len(answers) == len(data)
    for index, ((l, h, s), answer) in enumerate(zip(data, answers)):
        square, cubic = map(int, answer.split())
        if index < len(short):
            expected = (signed(s+sum(i*i+11 for i in range(l, h))),
                        signed(s+sum(i*i*i for i in range(l, h))))
        else:
            end = max(h, l)
            expected = (exact(l, h, s, 1, 0, 11), signed(s+(end*(end-1)//2)**2-(l*(l-1)//2)**2))
        assert (square, cubic) == expected, (index, l, h, s, square, cubic, expected)
    print("SSA paired bytes and ABI", len(answers), "input triples for both degrees")


if __name__ == "__main__":
    with TemporaryDirectory(prefix="lispect-series-") as folder:
        place = Path(folder)
        projection(place)
        if "--projection-only" not in sys.argv:
            short = small_inputs()
            wide = large_inputs()
            direct(place, short, wide)
            objects(place, short, wide)
