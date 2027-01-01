"""Compare two native compilers on identical sources. Time only fresh processes."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import statistics
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
# Fixed known answers, checked on every run. Batch time covers 256 models.
WORKLOADS = [
    ("mix", "bench/mix.lisp", ["100000000"], b"214747980183327845\n", True),
    ("volume", "bench/solid/volume.lisp", ["8", "112", "28"], b"4512404\n", False),
    ("fib", "bench/native/fib.lisp", ["32"], b"2178309\n", False),
    ("batch", "bench/native/batch.lisp", ["256"], b"8783664192\n", False),
    ("collector", "examples/collector.lisp", [], b"41\n42\n", False),
    ("common-lisp", "examples/squares.cl", [], b"(36 9223372037000250000)\n", False),
]
EXTENDED = [
    ("series", "bench/native/series.lisp", ["-512", "10000000000", "357", "1023", "7"],
     b"-6448254905892324601\n", False),
    ("squared-error", "bench/native/squared-error.lisp", ["-512", "10000000000", "357", "1023", "7"],
     b"-3039039305462952697\n", False),
    ("list", "bench/native/list.lisp", ["500000"], b"124999750000\n", False),
]


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def measure(exe, args, expected):
    start = time.perf_counter_ns()
    with subprocess.Popen([exe, *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as p:
        try:
            out, err = p.communicate(timeout=20)
        except subprocess.TimeoutExpired:
            p.kill()
            p.communicate()
            raise
    ms = (time.perf_counter_ns() - start) / 1e6
    if p.returncode or err or out != expected:
        raise ValueError((exe, args, p.returncode, out, err, expected))
    return ms


def peak_kib(exe, args, expected):
    # Separate untimed sample. wait4 reports bytes on Darwin, KiB on Linux.
    with tempfile.TemporaryFile() as output:
        with subprocess.Popen([exe, *args], stdout=output, stderr=output) as p:
            _, status, usage = os.wait4(p.pid, 0)
            p.returncode = os.waitstatus_to_exitcode(status)
            output.seek(0)
            if p.returncode or output.read() != expected:
                raise ValueError("bad result in memory sample")
    return usage.ru_maxrss / (1024 if platform.system() == "Darwin" else 1)


def compare(options):
    compilers = {"before": options.before.resolve(), "after": options.after.resolve()}
    report = dict(platform=platform.platform(), runs=options.runs, max_slowdown=options.max_slowdown,
                  compilers={k: digest(v) for k, v in compilers.items()}, workloads={})
    with tempfile.TemporaryDirectory() as work:
        for name, source, args, expected, verified in WORKLOADS + (EXTENDED if options.extended else []):
            exe = {k: Path(work) / k for k in compilers}
            flags = ["--arm64"] + (["--verified"] if verified else [])
            for k, compiler in compilers.items():
                subprocess.run([compiler, "build", *flags, ROOT/source, "-o", exe[k]],
                               check=True, timeout=120, cwd=work)
            same = exe["before"].read_bytes() == exe["after"].read_bytes()
            raw = {k: [] for k in exe}
            for i in range(options.runs + 2):
                for k in list(exe)[::(-1)**i]:
                    ms = measure(exe[k], args, expected)
                    if i >= 2:
                        raw[k].append(ms)
            med = {k: statistics.median(v) for k, v in raw.items()}
            ratio = med["after"] / med["before"]
            report["workloads"][name] = dict(
                source=source, args=args, flags=flags, expected=expected.decode(),
                source_sha256=digest(ROOT/source), binary_sha256={k: digest(v) for k,v in exe.items()},
                identical=same, samples_ms=raw, median_ms=med,
                p95_ms={k: sorted(v)[math.ceil(.95*len(v))-1] for k,v in raw.items()},
                peak_kib={k: peak_kib(v, args, expected) for k,v in exe.items()},
                time_ratio=ratio, over_budget=ratio > 1 + options.max_slowdown)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--runs", type=int, default=40)
    parser.add_argument("--extended", action="store_true", help="include long series and list allocation")
    parser.add_argument("--max-slowdown", type=float, default=.05)
    opts = parser.parse_args()
    if opts.runs < 2 or not math.isfinite(opts.max_slowdown) or opts.max_slowdown < 0:
        parser.error("need at least two runs and a finite nonnegative slowdown budget")
    report = compare(opts)
    print(json.dumps(report, indent=2))
    raise SystemExit(int(any(row["over_budget"] for row in report["workloads"].values())))
