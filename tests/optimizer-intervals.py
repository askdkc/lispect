"""Differential tests for two independent exclusions. Requires a real Z3."""
import json
from pathlib import Path
from random import Random
import sys
import tempfile

from optimizer_driver import DARWIN_ARM, ROOT, build, compare, digest, run, script

LP = Path(sys.argv[1]).resolve(strict=True)
TWO = (ROOT / "bench/solid/two-holes.lisp").read_text()
RULE = "interval.two-exclusions"
ENABLE = ["--opt-in", RULE]
PLANE = """(defun layers ((depth i64) (end i64) (u i64) (l i64) (v i64) (r i64)) i64
 (fold (p 0 (shl 1 (+ depth depth))) (acc 0)
  (let* ((z (shr p depth)) (t (- z u)) (far (- z v)))
    (+ (if (and (>= end (* z z))
                (< l (* t t))
                (> (* far far) r))
            1 0) acc))))
(print (layers (arg-int 0) (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4) (arg-int 5)))
"""


def square(n):
    return (n*n + (1 << 63)) % (1 << 64) - (1 << 63)


def count(bits, radius, bore):
    """Direct enumeration. No projection, radii, clipping or interval arithmetic."""
    side = 1 << bits
    axis = range(-(side // 2), side - side // 2)
    rr, hh = square(radius), square(bore)
    total = common = 0
    for x in axis:
        aa = (x + 3)**2
        for y in axis:
            bb = (y - 5)**2
            if aa + bb <= hh:
                continue
            xy = x*x + y*y
            for z in axis:
                if xy + z*z <= rr:
                    b = bb + (z + 7)**2 <= hh
                    c = (z - 9)**2 + aa <= hh
                    total += not (b or c)
                    common += b and c
    return total, common


def wide(bits, radius, bore):
    """Explicit membership bits for the two largest grids. No interval endpoints."""
    mid = 1 << (bits - 1)
    axis = range(-mid, mid)
    masks = {}

    def members(limit, offset):
        key = limit, offset
        if key not in masks:
            masks[key] = sum(1 << (z + mid) for z in axis if (z + offset)**2 <= limit)
        return masks[key]

    rr, hh = radius**2, bore**2
    # The sphere's z^2 test only has side/2+1 different thresholds.
    # Generate its truth table directly, one point at a time.
    active = [0] * (rr+1)
    for z in axis:
        if z*z <= rr:
            active[z*z] |= 1 << (z + mid)
    for t in range(1, len(active)):
        active[t] |= active[t-1]
    answer = 0
    for x in axis:
        a = (x + 3)**2
        c = members(hh - a, -9)
        for y in axis:
            b = (y - 5)**2
            budget = rr - x*x - y*y
            if budget >= 0 and a+b > hh:
                answer += bin(active[budget] & ~(c | members(hh-b, 7))).count("1")
    return answer


def c_cases(work, jobs, inputs, expected):
    # Only this differential-test translation unit contains counters. Check
    # each decision outside the parallel workers, before threads are launched.
    report = work/f"c{jobs}.json"
    c = run(LP, "emit-c", "--jobs", str(jobs), *ENABLE, "--opt-report", report, "-", source=TWO)
    region, = json.loads(report.read_text())["regions"]
    assert region["authorized"] and region["selected"] == "interval"
    assert "w_root20(" in c
    for k in (0, 1):
        call = f"dispatch(reduce{k},tasks,n);"
        assert c.count(call) == 1
        c = c.replace(call, f"calls[{k}]++; threads=n; " + call)
    c = "#define main compiled_main\nstatic unsigned calls[2],threads;\n" + c + r"""
#undef main
int main(void) {
    int64_t a,b,c;
    while(scanf("%" SCNd64 "%" SCNd64 "%" SCNd64, &a, &b, &c) == 3) {
        calls[0]=calls[1]=threads=0;
        V result=f0(num(0),(V[]){num(a),num(b),num(c)});
        printf("%" PRId64 " %u %u %u\n", result.n, calls[0], calls[1], threads);
    }
    return ferror(stdin);
}
"""
    exe = work / f"c{jobs}"
    run("clang", "-std=c11", "-O3", "-I", ROOT/"compiler", "-pthread", "-x", "c",
        "-", "-o", exe, source=c)
    lines = run(exe, source="".join("%d %d %d\n" % row for row in inputs)).splitlines()
    assert len(lines) == len(inputs)
    fast = threads = 0
    for row, answer, line in zip(inputs, expected, lines):
        got, selected, original, n = map(int, line.split())
        bits, r, h = row
        eligible = 1 <= bits <= 9 and abs(r) <= 256 and abs(h) <= 256
        assert (got, selected, original) == (answer, int(eligible), int(not eligible)), (row, line, answer)
        fast += selected
        threads = max(threads, n)
    assert threads == jobs and 0 < fast < len(inputs)
    return dict(interval=fast, original=len(inputs)-fast, max_workers=threads)


def batches(work, tag, source, name, inputs, expected, wide_count=0):
    batch = script(source, name, len(inputs[0]))
    results = {}
    modes = [("reference", ["--arm64-reference"]), ("raw", ["--arm64", "--no-interval"]),
             ("direct", ["--arm64", *ENABLE])] if DARWIN_ARM else []
    for mode, flags in modes:
        exe, events = build(LP, work, tag+mode, flags, batch)
        assert events[0]["region"] == "function-0/fold-0"
        assert events[0]["authorized"] == (mode == "direct")
        if mode == "direct":
            assert events[0]["rule"] == RULE
        n = len(inputs) - (0 if mode == "direct" else wide_count)
        compare(exe, inputs[:n], expected[:n])
        results[mode] = n
    return results


def solids(work, rng):
    inputs = [(rng.randint(1, 5), rng.randint(-32, 32), rng.randint(-16, 16))
              for _ in range(2000)]
    inputs.extend([(5, 256, -256), (1, 0, 0), (0, 7, 1), (4, 257, 1), (3, -257, 0),
                   (3, 9, -257), (3, 9, 257), (3, -(1 << 63), 0), (3, (1 << 63)-1, 1),
                   (4, 11, -(1 << 63)), (5, 10, (1 << 63)-1)])
    answers = [count(*row)[0] for row in inputs]
    for point, expected in [((5, 13, 4), (6987, 0)), ((6, 28, 7), (71928, 0)),
                            ((7, 55, 13), (549950, 44))]:
        assert count(*point) == expected and wide(*point) == expected[0]
        inputs.append(point)
        answers.append(expected[0])
    assert answers[-1] - expected[1] == 549906
    for point in [(8, 112, 28), (9, 224, 56)]:
        inputs.append(point)
        answers.append(wide(*point))
    result = batches(work, "solid", TWO, "pierced", inputs, answers, 2)
    for jobs in (1, 4):
        result[f"c{jobs}"] = c_cases(work, jobs, inputs, answers)
    result.update(sha256=digest([inputs, answers]), fixed=answers[-5:])
    return result


def planes(work, rng):
    # Empty, singleton, negative budgets, contact, separate, partial overlap,
    # nesting, identical centers, clipping, out-of-grid and guard failure.
    values = [(-1, 1, 1, 2, 4), (0, 0, -1, 3, -1), (16, 0, -1, 2, 0),
              (121, 2, 4, 6, 4), (121, 2, 4, 7, 4), (121, 2, 4, 5, 4),
              (121, 4, 16, 5, 1), (121, 5, 9, 5, 16), (225, -3, 16, 16, 9),
              (225, 255, 1, -255, 1)]
    inputs = [(4, *row) for row in values] + [(10, 225, 3, 4, 8, 4)]
    inputs += [(rng.randint(1, 6), *(rng.randint(-4, 19) for _ in range(5)))
               for _ in range(500)]
    answers = [(1 << b) * sum(z*z <= e and (z-u)**2 > l and (z-v)**2 > r
                              for z in range(1 << b)) for b, e, u, l, v, r in inputs]
    result = batches(work, "plane", PLANE, "layers", inputs, answers)
    # The inner name shadows a parameter. The RHS sees the old binding.
    nested = PLANE.replace("layers", "scan").replace("(t (- z u))", "(u (- z u))")
    nested = nested.replace("(* t t)", "(* u u)")
    assert "root20" in run(LP, "optimize", *ENABLE, "-", source=nested)
    assert int(run(LP, "run", "--c", *ENABLE, "-", *map(str, inputs[5]), source=nested)) == answers[5]
    # Two distinct terms at one syntactic center are one legacy exclusion.
    concentric = PLANE.replace("(- z v)", "(- z u)")
    assert "root20" in run(LP, "optimize", "-", source=concentric)
    result.update(sha256=digest([inputs, answers]), extra_shapes=2)
    return result


def reject():
    def shifted(k):
        return f"(<= (* (- z {k}) (- z {k})) 200)"

    last = "(> (* far far) r)"
    kinds = {
        "three": PLANE.replace(last, last + " (> (* z z) 1)"),
        "seven": PLANE.replace(last, last + " " + " ".join(map(shifted, range(1, 5)))),
        "nonunit": PLANE.replace("1 0) acc", "2 0) acc"),
        "effect": PLANE.replace("(shr p depth)", "(progn (print p) (shr p depth))"),
    }
    for kind, src in kinds.items():
        assert src != PLANE
        run(LP, "optimize", *ENABLE, "-", source=src, error="E_UNSUPPORTED")
        assert run(LP, "emit-c", *ENABLE, "-", source=src) == run(
            LP, "emit-c", "--no-interval", "-", source=src), kind
        back = "--arm64" if DARWIN_ARM else "--c"
        args = ["-", "2", "9", "0", "0", "1", "0"]
        got = run(LP, "run", back, *ENABLE, *args, source=src)
        assert got == run(LP, "run", back, "--no-interval", *args, source=src)
        if kind == "effect":
            assert list(map(int, got.splitlines()))[:-1] == list(range(16))
    return list(kinds)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="lispect-interval-") as tmp:
        work = Path(tmp)
        rng = Random(443)
        result = dict(seed=443, random_3d=2000, solids=solids(work, rng),
                      planes=planes(work, rng), rejected=reject())
        print(json.dumps(result, sort_keys=True))
