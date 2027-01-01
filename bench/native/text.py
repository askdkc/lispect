"""Time two native compilers on the same source and report files."""
import argparse
import csv
import hashlib
import html
import io
import json
import platform
import statistics
import subprocess
import tempfile
import time
from pathlib import Path
from urllib.parse import quote

ROOT = Path(__file__).resolve().parents[2]


def bench(compilers, source, data, encode, runs):
    raw = data.read_bytes()
    expected = encode(raw.decode("utf-8")).encode("utf-8")
    with tempfile.TemporaryDirectory() as work:
        exes = {name: Path(work) / name for name in compilers}
        for name, path in compilers.items():
            subprocess.run([path, "build", "--arm64", source, "-o", exes[name]], check=True)
        samples = {name: [] for name in exes}
        for trial in range(runs + 1):
            for name in list(exes)[::(-1)**trial]:
                start = time.perf_counter_ns()
                output = subprocess.run([exes[name], data], capture_output=True, check=True, timeout=180)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                if output.stderr or output.stdout != expected:
                    raise ValueError((name, source, data, output.stderr))
                if trial:
                    samples[name].append(elapsed)
        med = {name: statistics.median(values) for name, values in samples.items()}
        return dict(file=str(data.relative_to(ROOT)), bytes=len(raw), sha256=hashlib.sha256(raw).hexdigest(),
                    output_bytes=len(expected), samples_ms=samples, median_ms=med,
                    speedup=med["before"] / med["after"])


def report_csv(text):
    out = io.StringIO(newline="")
    writer = csv.writer(out, quoting=csv.QUOTE_ALL)
    writer.writerows(row.split("\t") for row in text.removesuffix("\n").split("\n"))
    return out.getvalue()


def main():
    cases = {
        "escape-html": ("compiler/lispect.lisp", lambda s: html.escape(s, quote=False)),
        "escape-json": ("bench/sbcl/ansi.tsv", lambda s: json.dumps(s, ensure_ascii=False)),
        "hex": ("compiler/lispect.lisp", lambda s: s.encode("utf-8").hex()),
        "percent-encode": ("compiler/lispect.lisp", lambda s: quote(s, safe="")),
        "report-csv": ("bench/sbcl/ansi.tsv", report_csv),
    }
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--workloads", nargs="+", choices=cases, default=list(cases))
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("runs must be positive")
    compilers = dict(before=args.before.resolve(), after=args.after.resolve())
    report = dict(platform=platform.platform(), runs=args.runs, warmups=1,
                  compilers={k: hashlib.sha256(p.read_bytes()).hexdigest() for k, p in compilers.items()})
    for name in args.workloads:
        data, encode = cases[name]
        report[name] = bench(compilers, ROOT / "bench/native" / (name + ".lisp"), ROOT / data, encode, args.runs)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
