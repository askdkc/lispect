"""Check the optional single-call NEON x-axis table on actual ARM64."""
import json
from pathlib import Path
import random
import sys
import tempfile

from optimizer_driver import ROOT, build, compare, run, script

LP = Path(sys.argv[1]).resolve(strict=True)
TWO = (ROOT/"bench/solid/two-holes.lisp").read_text()
VOLUME = (ROOT/"bench/solid/volume.lisp").read_text()
FLAGS = ["--opt-in", "interval.two-exclusions"]
AXIS = ["--opt-in", "interval.axis-cache"]


def numerical(work):
    run(LP, "emit-c", *AXIS, "-", source=TWO, error="E_USAGE")
    cases = [(1, 2, 0), (1, 1, 256), (2, 1, 0), (2, 256, 0), (3, 257, 1),
             (0, 3, 0), (5, 13, 4), (7, 55, 13), (8, 112, 28), (9, 224, 56), (9, 1, 256)]
    rng = random.Random(443)
    cases.extend((rng.randint(1, 9), rng.randint(-256, 256), rng.randint(-256, 256))
                 for _ in range(512))
    swapped = TWO.replace("(a (+ x 3)) (b (- y 5))", "(a (+ y 3)) (b (- x 5))")
    assert swapped != TWO
    for k, source in enumerate([TWO, swapped]):
        src = script(source, "pierced", 3)
        base, report = build(LP, work, f"base{k}", ["--arm64", *FLAGS], src)
        fast, records = build(LP, work, f"fast{k}", ["--arm64", *FLAGS, *AXIS], src)
        assert report[0]["selected"] == "interval"
        assert records[0]["rule"] == "interval.axis-cache" and records[0]["selected"] == "axis-cache"
        assert records[0]["base_rule"] == "interval.two-exclusions"
        assert records[0]["authorized"] and records[0]["emitted"]
        assert base.read_bytes() != fast.read_bytes()
        baseline = []
        for start in range(0, len(cases), 128):
            text = run(base, *(str(x) for row in cases[start:start+128] for x in row))
            baseline.extend(map(int, text.split()))
        assert len(baseline) == len(cases) and baseline[7:10] == [549950, 4508566, 36038776]
        compare(fast, cases, baseline)
        if not k:
            other, _ = build(LP, work, "order", ["--arm64", *AXIS, *AXIS, *FLAGS], src)
            off, _ = build(LP, work, "off", ["--arm64", *FLAGS, "--disable-rule", AXIS[1]], src)
            assert fast.read_bytes() == other.read_bytes() and base.read_bytes() == off.read_bytes()
    normal, _ = build(LP, work, "normal", ["--arm64"], VOLUME)
    untouched, records = build(LP, work, "no-root", ["--arm64", *AXIS], VOLUME)
    assert records[0]["reason"] == "no_x_root" and records[0]["selected"] == "interval"
    assert normal.read_bytes() == untouched.read_bytes()
    return len(cases)*2


def counts(work):
    # Separate diagnostic emitter only. The checked region has no calls,
    # and x13 is free until the result is copied out of this prefix.
    # Preserve the real preheader, loop, masks and control flow.
    source = (ROOT/"compiler/lispect.lisp").read_text()
    for old, new in [
        ("(ao-vectors-begin f)\n    (ao-rr f 1319115776 0 28 28)",
         "(ao-vectors-begin f) (arm-imm f 13 0)\n    (ao-rr f 1319115776 0 28 28)"),
        ("; The interval proof bounds the nonnegative radicand",
         "(when (= (ao-deps v) 1) (arm-word f 2432700845)) ; add x13,x13,#4\n"
         "           ; The interval proof bounds the nonnegative radicand"),
        ("(ao-vectors-end f true)\n    (arm-add f 0 1 0)",
         "(ao-vectors-end f true) (arm-word f 2852979682)\n    (arm-add f 0 1 0)")]:
        assert source.count(old) == 1, old
        source = source.replace(old, new)
    compiler = work/"instrument"
    run(LP, "build", "--arm64", "-", "-o", compiler, source=source)
    base, _ = build(compiler, work, "visits", ["--arm64", *FLAGS], TWO)
    fast, _ = build(compiler, work, "cached", ["--arm64", *FLAGS, *AXIS], TWO)
    rows = []
    for bits in range(2, 9):
        actual = [int(run(exe, str(bits), "256", "0")) for exe in (base, fast)]
        assert actual == [1 << (bits*2), 1 << bits], (bits, actual)
        rows.append(actual)
    return rows


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="lispect-axis-") as tmp:
        place = Path(tmp)
        print(json.dumps(dict(comparisons=numerical(place), root_evaluations=counts(place))))
