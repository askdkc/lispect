"""Exercise window narrowing and ordered IDs independently and through emitted code."""
import itertools
import json
from pathlib import Path
from random import Random
import sys
import tempfile

from optimizer_driver import DARWIN_ARM, ROOT, build, compare, digest, run, script

LP = Path(sys.argv[1]).resolve(strict=True)
SOURCE = (ROOT / "bench/solid/window.lisp").read_text()
RULE = "window.residual"
FLAGS = ["--opt-in", RULE]
MAX = (1 << 63) - 1


def signed(x):
    return ((x + (1 << 63)) % (1 << 64)) - (1 << 63)


def reference(n, i, w, ids, seed):
    def read(j):
        return (ids >> (2*j & 63)) & 3
    return signed(seed + sum(1 << (j & 63) for j in range(n)
                             if j <= i and signed(i-j) < w and read(i) == read(j)))


def fixed_and_random(work):
    data = [(3, 2, 3, 4, 0), (3, 2, 2, 4, 0), (0, 0, 1, 0, 37),
            (1, 0, 2, 0, 0), (2, -1, 2, 0, 0), (3, 4, 3, 0, -9),
            (7, 5, 0, 0, 64), (7, 5, -1, 0, 64), (7, 5, 1, 0, MAX),
            (7, 5, 7, 0, -64), (7, 5, 8, 0, 1), (7, 0, MAX, 0, 0),
            (4, MAX, MAX, 0, -1), (-1, 0, MAX, 0, MAX),
            (7, -MAX-1, MAX, 0, 1), (130, 129, MAX, -1, -MAX-1)]
    rng = Random(443)
    for k in range(2000):
        n = rng.randint(0, 384)
        data.append((n, rng.randint(-3, n+3), rng.randint(-3, n+2),
                     signed(rng.getrandbits(64)), signed(rng.getrandbits(64))))
    expected = [reference(*row) for row in data]
    assert expected[:2] == [5, 4]  # [0,1,0] at i=2 => [0,2] vs [2].
    src = script(SOURCE, "visible", 5)
    cases = {"c": ["--c", *FLAGS], "original": ["--c", "--disable-rule", RULE]}
    if DARWIN_ARM:
        cases.update(direct=["--arm64", *FLAGS], reference=["--arm64-reference"])
    for tag, flags in cases.items():
        exe, logs = build(LP, work, tag, flags, src)
        first, driver = logs
        assert not driver["authorized"]
        if tag in ("c", "direct"):
            assert first["authorized"] and first["rule"] == RULE and first["selected"] == "window"
            assert first["obligations"] == {"expected": 4, "passed": 4}
        else:
            assert not first["authorized"]
        compare(exe, data, expected)
    return dict(modes=list(cases), inputs=len(data), answers=digest(expected))


def check_compiler(work):
    result = run(LP, "optimize", *FLAGS, "-", source=SOURCE)
    assert "(+ row 1)" in result and "(shr ids " in result
    proof = run(LP, "emit-proof", *FLAGS, "-", source=SOURCE, env={"PATH": "/nonexistent"})
    assert run("z3", "-in", source=proof).splitlines() == ["sat", "unsat"]*4
    raw = run(LP, "emit-c", "-", source=SOURCE)
    assert raw == run(LP, "emit-c", "--disable-rule", RULE, "-", source=SOURCE)
    assert raw == run(LP, "emit-c", *FLAGS, "-", source=SOURCE, env={"PATH": "/nonexistent"})
    run(LP, "optimize", *FLAGS, "-", source=SOURCE, env={"PATH": "/nonexistent"}, error="E_PROOF")
    run(LP, "emit-kernel", *FLAGS, "-", source=SOURCE, error="E_USAGE")
    for flags in [["--no-interval", *FLAGS], [*FLAGS, "--disable-rule", RULE]]:
        run(LP, "emit-c", *flags, "-", source=SOURCE, error="E_USAGE")
    reverse = SOURCE.replace("visible", "span").replace("(<= j row)", "(>= row j)")
    reverse = reverse.replace("(< (- row j) width)", "(> width (- row j))")
    assert run(LP, "run", "--c", *FLAGS, "-", "3", "2", "3", "4", "0",
               source=reverse).strip() == "5"
    assert "(+ row 1)" in run(LP, "optimize", *FLAGS, "-", source=reverse)
    nested = """(defun sweep ((length i64) (width i64) (initial i64)) i64
  (fold (position 0 length) (sum initial)
    (fold (column 0 length) (s sum)
      (if (and (<= column position) (< (- position column) width) (= (logand column 1) 1))
          (+ s column) s))))
(print (sweep (arg-int 0) (arg-int 1) (arg-int 2)))"""
    exe, rows = build(LP, work, "nested", ["--arm64" if DARWIN_ARM else "--c", *FLAGS], nested)
    assert [r["authorized"] for r in rows] == [False, True]
    for n, width in [(0, 1), (11, 0), (11, 4), (7, MAX)]:
        expected = 42 + sum(j for i in range(n) for j in range(n)
                            if j <= i and i-j < width and j % 2 == 1)
        assert int(run(exe, str(n), str(width), "42")) == expected
    wrong = [
        ("(<= j row)", "(< j row)"),
        ("(- row j)", "(- j row)"),
        ("(- row j)", "(+ row j)"),
        ("(j 0 n)", "(j 1 n)"),
        ("(j 0 n)", "(j 0 (+ 1 n))"),
        ("(- row j) width", "(- row j) j"),
        ("(- row j) width", "(- row j) bits"),
        ("bits)))", "(+ bits 1))))"),
        ("(shl 1 j)", "(/ 1 j)"),
        ("(shl 1 j)", "(progn (print j) j)"),
        ("(shl 1 j)", "(arg-int j)"),
        ("(<= j row)", "(or (<= j row) (= row 0))"),
        ("(and (<= j row)", "(or (<= j row)"),
    ]
    for old, new in wrong:
        assert SOURCE.count(old) == 1
        negative = SOURCE.replace(old, new)
        run(LP, "optimize", *FLAGS, "-", source=negative, error="E_UNSUPPORTED")
        assert run(LP, "emit-c", *FLAGS, "-", source=negative) == run(LP, "emit-c", "-", source=negative)
    return dict(proofs=4, rejected=len(wrong), batch=fixed_and_random(work))


def layouts(contiguous):
    for n in range(1, 13 if contiguous else 10):
        if contiguous:
            for cuts in itertools.product((0, 1), repeat=n-1):
                yield list(itertools.accumulate((0, *cuts)))
        else:
            yield from itertools.product(range(3), repeat=n)


def model(contiguous):
    conditions = positions = rows = visible = visits = 0
    for ids in layouts(contiguous):
        n = len(ids)
        for w in range(1, n + (1 if contiguous else 3)):
            conditions += 1
            positions += n*n
            rows += n
            for i, identity in enumerate(ids):
                reference = [j for j in range(n) if j <= i and i-j < w and ids[j] == identity]
                window = range(max(0, i-w+1), i+1)
                narrowed = [j for j in window if ids[j] == identity]
                assert reference == narrowed, (ids, w, i, reference, narrowed)
                visible += len(reference)
                visits += len(window)
    return [conditions, positions, rows, visible, visits, 0]


def ordered(work):
    # Pack four-bit document IDs so contiguous layouts can use 12 distinct
    # documents. Hook only the contribution, not either predicate or bound.
    source = SOURCE.replace("(* row 2)) 3", "(* row 4)) 15").replace("(* j 2)) 3", "(* j 4)) 15")
    log = work/"ordered.json"
    code = run(LP, "emit-c", *FLAGS, "--opt-report", log, "-", source=source)
    assert json.loads(log.read_text())["regions"][0]["authorized"]
    assert code.count("p_shl(") == 2
    code = code.replace("p_shl(", "observe_shift(")
    lines = code.splitlines(keepends=True)
    loops = [i for i, s in enumerate(lines) if s.startswith("for(;")]
    assert len(loops) == 2
    for line, counter in zip(loops, ("visits", "fallback")):
        lines[line] += f"++{counter};\n"
    wrapper = (ROOT/"tests/window-order.c").read_text()
    exe = work/"ordered"
    run("clang", "-std=c11", "-O3", "-I", ROOT/"compiler", "-x", "c", "-", "-o", exe,
        source=wrapper.replace("/* GENERATED */", "".join(lines)))
    compiled = [list(map(int, line.split())) for line in run(exe).splitlines()]
    expected = [model(True), model(False)]
    assert [x[:2] for x in expected] == [[45057, 5697549], [310005, 22962681]]
    assert compiled == expected, (compiled, expected)
    return dict(fields=["conditions", "positions", "rows", "visible", "visits", "fallback"],
                compiler=compiled, model=expected)


def unsigned():
    # The unsigned variant is an independent model, never used as evidence
    # for the signed compiler transformation.
    bad = (0 - 2 + 1) % (1 << 64)
    assert bad > 0  # omits j=0 at i=0, w=2
    proof = """(set-option :timeout 4000)
(set-logic QF_BV)
(define-sort W () (_ BitVec 64))
(declare-const i W) (declare-const n W) (declare-const w W) (declare-const j W)
(define-fun back () W (bvsub w (_ bv1 64)))
(define-fun lo () W (ite (bvult i back) (_ bv0 64) (bvsub i back)))
(define-fun hi () W (bvadd i (_ bv1 64)))
(assert (and (bvult i n) (bvult j n) (bvugt w (_ bv0 64))))
(check-sat)
(assert (not (and (bvugt hi i) (bvule hi n)
 (= (and (bvule lo j) (bvult j hi)) (and (bvule j i) (bvult (bvsub i j) w))))))
(check-sat)
"""
    assert run("z3", "-in", source=proof).splitlines() == ["sat", "unsat"]
    return dict(unsaturated_counterexample=[0, 0, 2], saturated_proofs=1)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="lispect-window-") as tmp:
        result = {} if "--order-only" in sys.argv else check_compiler(Path(tmp))
        result.update(ordered=ordered(Path(tmp)), unsigned_model=unsigned())
        print(json.dumps(result, sort_keys=True))
