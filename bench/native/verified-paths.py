"""Paired CLI measurements of opt-in reductions. Never load the test counters."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import platform
import subprocess
from tempfile import TemporaryDirectory, TemporaryFile
import time

from optimizer_stats import paired

ROOT = Path(__file__).resolve().parents[2]
SOLID = (ROOT / "bench/solid/two-holes.lisp").read_text()
WINDOW = (ROOT / "bench/solid/window.lisp").read_text()
ARM = platform.system() == "Darwin" and platform.machine() == "arm64"
TWO = ["--opt-in", "interval.two-exclusions"]
AXIS = ["--opt-in", "interval.axis-cache"]


def digest(data):
    return sha256(data).hexdigest()


def process(args, source=None, *, env=None):
    # Return the resource use of this child only, separately from other builds.
    with TemporaryFile() as out, TemporaryFile() as err, TemporaryFile() as inp:
        if source is not None:
            inp.write(source)
            inp.seek(0)
        start = time.perf_counter_ns()
        with subprocess.Popen(args, stdin=inp, stdout=out, stderr=err, env=env) as proc:
            _, status, usage = os.wait4(proc.pid, 0)
            elapsed = (time.perf_counter_ns() - start) / 1e6
            proc.returncode = os.waitstatus_to_exitcode(status)
            if proc.returncode:
                err.seek(0)
                raise RuntimeError((args, proc.returncode, err.read(512)))
        out.seek(0)
        return out.read(), elapsed, usage.ru_maxrss / (1024 if platform.system() == "Darwin" else 1)


def build(lp, directory, name, source, flags, selected):
    exe = directory/name
    report = directory/(name+".json")
    _, elapsed, peak = process([lp, "build", *flags, "--opt-report", report, "-", "-o", exe],
                               source.encode())
    decision = json.loads(report.read_text())["regions"][0]
    if decision["selected"] != selected or (selected != "original" and not decision["authorized"]):
        raise ValueError((name, decision))
    return dict(sha256=digest(exe.read_bytes()), source_sha256=digest(source.encode()), flags=flags,
                bytes=exe.stat().st_size, decision=decision, compile_ms=elapsed, compile_peak_kib=peak)


def test_pair(directory, pair, args, expected, rounds):
    times = {name: [] for name in pair}
    first = {}
    peak = {}
    answer = None if expected is None else f"{expected}\n".encode()
    for index in range(-1, rounds):
        for name in (pair if index % 2 == 0 or index < 0 else pair[::-1]):
            out, elapsed, rss = process([directory/name, *map(str, args)])
            if answer is None:
                if not out.strip().isdigit():
                    raise ValueError((name, args, out))
                answer = out
            if out != answer:
                raise ValueError((name, args, answer, out))
            if index >= 0:
                times[name].append(elapsed)
            else:
                first[name] = elapsed
            peak[name] = max(peak.get(name, 0), rss)
    return dict(args=args, pair=pair, result=int(answer), first_ms=first, peak_kib=peak, wall_ms=times,
                statistics=paired(*times.values()))


def copy_objects(unit, work, builds):
    source = (ROOT/"bench/native/last-use.ll").read_bytes()
    env = dict(os.environ, PATH="/nonexistent")
    ir, _, _ = process([unit, "--import"], source, env=env)
    harness = b"""
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
extern uint64_t transform(uint64_t);
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    uint64_t x=strtoull(argv[1],0,10), n=strtoull(argv[2],0,10), s=0;
    for (uint64_t j=0; j<n; ++j) s+=transform(x+j);
    printf("%" PRIu64 "\\n", s);
    return 0;
}
"""
    driver = work/"driver.o"
    process(["clang", "-O3", "-x", "c", "-c", "-", "-o", driver], harness)
    for flag, key in [("--disable-rule", "transfer"), ("--opt-in", "forward")]:
        obj, report = work/(key+".o"), work/(key+".json")
        flags = [flag, "copy.last-use"]
        _, elapsed, peak = process([unit, "--unit", "-", obj, *flags, "--opt-report", report],
                                   ir, env=env)
        region, = json.loads(report.read_bytes())["regions"]
        if region["authorized"] != (flag == "--opt-in"):
            raise ValueError("unexpected copy decision")
        process(["clang", driver, obj, "-o", work/key])
        builds[key] = dict(source_sha256=digest(source), ir_sha256=digest(ir),
                           unit_sha256=digest(unit.read_bytes()), driver_sha256=digest(driver.read_bytes()),
                           sha256=digest((work/key).read_bytes()), object_sha256=digest(obj.read_bytes()),
                           bytes=obj.stat().st_size, flags=flags, decision=region, compile_ms=elapsed,
                           compile_peak_kib=peak)


def experiments(lp, work, rounds, sections, unit):
    results, builds = {}, {}

    def variant(name, source, flags, selected):
        builds[name] = build(lp, work, name, source, flags, selected)
        return name

    def record(key, old, new, inputs):
        if builds[old]["source_sha256"] != builds[new]["source_sha256"]:
            raise ValueError("different sources")
        results[key] = [test_pair(work, (old, new), args, expected, rounds) for args, expected in inputs]

    if "two" in sections:
        modes = [("c", ["--c"]), ("c4", ["--c", "--jobs", "4"])]
        if ARM:
            modes.append(("arm", ["--arm64"]))
        for label, flags in modes:
            base = variant(label+"-raw", SOLID, flags+["--no-interval"], "original")
            new = variant(label+"-two", SOLID, flags+TWO, "interval")
            record(label+"-two", base, new, [([7, 55, 13], 549950), ([9, 224, 56], 36038776)])
            if label == "arm":
                ref = variant("reference", SOLID, ["--arm64-reference"], "original")
                record("reference", ref, new, [([7, 55, 13], 549950)])
    if "window" in sections:
        # The row varies on every call. Original bounds and actuals are
        # identical on both sides. For these all-zero IDs, each contributing
        # j adds 1 << (j mod 64), with the final sum taken modulo 2^64.
        batch = WINDOW.rsplit("(print ", 1)[0] + """
(let ((len (arg-int 0)) (width (arg-int 1)) (calls (arg-int 2)))
  (print (fold (k 0 calls) (sum 0)
    (+ sum (visible len (- (- len 1) k) width 0 0)))))
"""
        inputs = []
        for n, width, calls in [(2048, 17, 1024), (524288, 33, 32), (512, 512, 256)]:
            total = sum(1 << (j % 64) for i in range(n-calls, n) for j in range(max(0, i-width+1), i+1))
            inputs.append(([n, width, calls], (total+(1 << 63)) % (1 << 64) - (1 << 63)))
        for label in (["c", "arm64"] if ARM else ["c"]):
            base = variant(label+"-full", batch, ["--"+label], "original")
            new = variant(label+"-window", batch, ["--"+label, "--opt-in", "window.residual"], "window")
            record(label+"-window", base, new, inputs)
    if "axis" in sections and ARM:
        source = SOLID.rsplit("(print ", 1)[0].replace("(a (+ x 3)) (b (- y 5))",
                                                      "(a (+ y 3)) (b (- x 5))")
        source = source.replace("(+ z 7)", "(+ z 4)").replace("(- z 9)", "(- z 11)") + """
(let ((b (arg-int 0)) (r (arg-int 1)) (h (arg-int 2)) (n (arg-int 3)))
  (print (fold (k 0 n) (sum 0) (+ sum (pierced b r h)))))
"""
        base = variant("rows", source, ["--arm64", *TWO], "interval")
        new = variant("axis", source, ["--arm64", *TWO, *AXIS], "axis-cache")
        # Held-out reference values come from the same proved projection,
        # independently tested against direct enumeration on other shapes.
        record("axis", base, new, [([9, 211, 37, 64], None), ([1, 0, 0, 2048], None),
                                   ([9, 2, 256, 128], 0), ([6, 25, 6, 2048], None)])
    if "series" in sections and ARM:
        source = (ROOT/"bench/native/squared-error.lisp").read_text().rsplit("(print ", 1)[0] + """
(let ((l (arg-int 0)) (h (arg-int 1)) (calls (arg-int 2)))
  (print (fold (k 0 calls) (sum 0)
    (+ sum (squared-error (+ l k) (+ h k) 357 -1023 7)))))
"""
        legacy = variant("polynomial", source, ["--arm64"], "series")
        loop = variant("disabled", source, ["--arm64", "--disable-rule", "series.quadratic"], "original")
        fast = variant("bounded", source, ["--arm64", "--opt-in", "series.quadratic"], "bounded-series")

        def oracle(lo, hi, calls):
            def prefix(n):
                return (357**2*n*(n-1)*(2*n-1)//6 - 357*1023*n*(n-1) + n*1023**2)

            # Sum differences of a cubic over shifts k. Its second
            # difference is constant after subtracting the two endpoints.
            def at(k):
                return 7 + prefix(hi+k) - prefix(lo+k)
            x, y, z = map(at, range(3))
            total = calls*x + (y-x)*calls*(calls-1)//2
            total += (z-2*y+x)*calls*(calls-1)*(calls-2)//6
            return ([lo, hi, calls], (total+(1 << 63)) % (1 << 64) - (1 << 63))

        record("quadratic-loop", loop, fast, [oracle(-17, 524271, 48)])
        record("quadratic-existing", legacy, fast, [oracle(-17, 524271, 524288)])
    if "copy" in sections and ARM:
        copy_objects(unit, work, builds)
        record("copy", "transfer", "forward", [([709, 8388608], None)])
    return dict(compiler=digest(lp.read_bytes()), platform=platform.platform(), rounds=rounds,
                unit="ms per process including startup and all calls", builds=builds, results=results)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("compiler", type=Path)
    parser.add_argument("--unit", type=Path, help="sibling lispect-unit unless specified")
    parser.add_argument("--rounds", type=int, default=24)
    parser.add_argument("--section", choices=["two", "axis", "window", "series", "copy"], action="append")
    args = parser.parse_args()
    if args.rounds < 2 or args.rounds % 2:
        parser.error("choose a positive even number of rounds")
    if not ARM and args.section and set(args.section).intersection(("axis", "series", "copy")):
        parser.error("selected measurement requires Darwin ARM64")
    with TemporaryDirectory(prefix="lispect-paths-") as tmp:
        print(json.dumps(experiments(args.compiler.resolve(strict=True), Path(tmp), args.rounds,
                                    args.section or ["two", "window", "axis", "series", "copy"],
                                    (args.unit or args.compiler.with_name("lispect-unit")).resolve()), indent=2))
