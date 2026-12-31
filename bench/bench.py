"""Compare end-to-end process times for the same runtime-sized integer loop.

Run make bootstrap, then python3 bench/bench.py. The native binary and
SBCL FASL are built before timing. Each sample includes launching a fresh
process through successful exit and collecting the printed checksum. A zero-trip
control shows the scale of startup costs without subtracting them.

Example: python3 bench/bench.py --compare-c --iterations 1000000 10000003
"""

import argparse
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
LISPECT = HERE.parent / "target" / "selfhost" / "lispect"
SOURCE = HERE / "mix.lisp"
NATIVE = "Lispect native"


def c_baselines(directory):
    source = HERE / "native" / "mix.c"
    flags = ["clang", "-std=c11", "-O3", "-march=native"]
    scalar = ["-fno-vectorize", "-fno-slp-vectorize"]
    variants = [
        ("C -O3", "mix-opt", []),
        ("C -O3 no vector", "mix-scalar", scalar),
    ]
    if platform.machine().lower() in ("arm64", "aarch64"):
        variants.append(("C -O3 manual NEON", "mix-neon", scalar + ["-DMIX_NEON"]))
    else:
        print("Skipped manual NEON, requires ARM64.")
    commands = {}
    for name, filename, extra in variants:
        binary = directory / filename
        print(f"{name}: {' '.join(flags + extra)}")
        subprocess.run(flags + extra + [source, "-o", binary], check=True)
        commands[name] = [binary]
    return commands


def sbcl_command(sbcl, directory):
    fasl = directory / "mix.fasl"
    base = [sbcl, "--noinform", "--no-userinit", "--no-sysinit", "--non-interactive"]
    compile_form = (
        "(compile-file (second sb-ext:*posix-argv*) "
        ":output-file (third sb-ext:*posix-argv*) :verbose nil :print nil)"
    )
    subprocess.run(
        base + ["--eval", compile_form, "--end-toplevel-options", HERE / "mix.sbcl.lisp", fasl],
        check=True,
    )
    return base + ["--load", fasl, "--end-toplevel-options"]


def sample(command, n):
    argv = command + [str(n)]
    start = time.perf_counter_ns()
    result = subprocess.run(argv, stdout=subprocess.PIPE, check=True)
    elapsed = time.perf_counter_ns() - start
    return int(result.stdout), elapsed / 1_000_000


def measure(commands, n, runs, expected):
    times = {name: [] for name in commands}
    starts = {name: [] for name in commands}
    names = list(commands)
    # A complete warmup round checks the input before any timing is reported.
    for trial in range(runs + 1):
        offset = trial % len(names)
        for name in names[offset:] + names[:offset]:
            for count, correct, readings in [(0, 0, starts), (n, expected, times)]:
                actual, ms = sample(commands[name], count)
                if actual != correct:
                    raise SystemExit(f"{name} failed at n={count}, got {actual}, expected {correct}")
                if trial:
                    readings[name].append(ms)

    print(f"\nn={n:,}   checksum={expected}   {runs} samples per row, milliseconds")
    print(f"{'process':<21} {'n=0 med':>9} {'min':>10} {'median':>10} {'max':>10} {'time/native':>13} {'time/jobs':>11}")
    native = statistics.median(times[NATIVE])
    parallel = statistics.median(times[list(commands)[1]])
    for name, ms in times.items():
        launch = statistics.median(starts[name])
        middle = statistics.median(ms)
        print(f"{name:<21} {launch:9.3f} {min(ms):10.3f} {middle:10.3f} "
              f"{max(ms):10.3f} {middle / native:12.2f}x {middle / parallel:10.2f}x")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iterations", type=int, nargs="+", default=[10_000_000],
                        help="one or more main loop sizes (default: 10000000)")
    parser.add_argument("--script-iterations", type=int, default=250_000,
                        help="separate script vs native comparison, 0 disables")
    parser.add_argument("--runs", type=int, default=5)
    parser.add_argument("--jobs", type=int, default=4,
                        help="worker limit for a second, parallel native build")
    parser.add_argument("--compiler", type=Path, default=LISPECT)
    parser.add_argument("--compare-c", action="store_true",
                        help="include Lispect --c, optimized C, C without auto-vectorization "
                             "and manual NEON (ARM64)")
    args = parser.parse_args()
    if not all(0 < n < 2**29 for n in args.iterations) or not 0 <= args.script_iterations < 2**29:
        parser.error("iterations must be in 1..536870911 or 0 to skip scripts")
    if args.runs < 1:
        parser.error("runs must be positive")
    if not args.compiler.is_file():
        parser.error(f"missing {args.compiler}. Run make bootstrap first")

    print(platform.platform(), platform.python_implementation(), platform.python_version())
    print(subprocess.check_output(["clang", "--version"], text=True).splitlines()[0])
    print("Wall clock, fresh processes, one warmup then rotating order, builds excluded.")
    if args.runs < 5:
        print("Exploratory run only. Use at least five samples for comparisons.")
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)
        binary = directory / "mix"
        parallel = directory / "mix-parallel"
        compiler = args.compiler.resolve()
        subprocess.run([compiler, "build", "--verified", SOURCE, "-o", binary], check=True)
        subprocess.run([compiler, "build", "--verified", SOURCE, "--jobs", str(args.jobs), "-o", parallel],
                       check=True)
        python = [sys.executable, "-S", HERE / "mix.py"]
        builds = {NATIVE: [binary], f"Lispect --jobs {args.jobs}": [parallel]}
        if args.compare_c:
            via_c = directory / "mix-c"
            subprocess.run([compiler, "build", "--verified", "--c", SOURCE, "-o", via_c], check=True)
            builds["Lispect --c"] = [via_c]
            builds.update(c_baselines(directory))
        commands = {**builds, platform.python_implementation(): python}
        sbcl = shutil.which("sbcl")
        if sbcl:
            print(subprocess.check_output([sbcl, "--version"], text=True).strip())
            commands["SBCL typed FASL"] = sbcl_command(sbcl, directory)
        else:
            print("Skipped SBCL, executable unavailable.")
        for n in args.iterations:
            expected, _ = sample(python, n)
            measure(commands, n, args.runs, expected)
        if args.script_iterations:
            expected, _ = sample(python, args.script_iterations)
            scripts = {**builds, "Lispect script": [compiler, "run", SOURCE]}
            measure(scripts, args.script_iterations, args.runs, expected)


if __name__ == "__main__":
    main()
