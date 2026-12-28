"""Compare two Lispect images against an isolated copy of a configured SBCL tree."""
import argparse
import csv
import hashlib
from pathlib import Path
import re
import shutil
from statistics import median
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
CHECKS = [("INVOKE-LOOP", "50005000"), ("P-EXPAND", "21000"),
          ("DYNAMIC", "840000"), ("SCAN", "30000"), ("NESTED", "7500")]
FIELDS = ("round version case load_ns process_gc_ns links emissions components sites "
          "calls_us eval_us dynamic_us scan_us nested_us").split()


def measure(image, tree, script, log, count):
    with log.open("w") as output:
        subprocess.run([image, "--sbcl-source-host", "--trace", "--require-true",
                        "--step-limit=1000000000", f"--build-root={tree}", script],
                       cwd=tree, stdout=output, stderr=subprocess.STDOUT, check=True)
    raw = log.read_text()
    calls = re.findall(r"^([A-Z-]+) (\d+) (\d+)$", raw, re.M)
    if script.name == "host-dispatch.cl":
        if [(name, total) for name, _, total in calls] != CHECKS:
            raise ValueError(f"unexpected checksums in {log}")
    elif "CHECK 322\n" not in raw or raw.count("FASL ") != count:
        raise ValueError(f"unexpected host prefix in {log}")
    elapsed = re.search(r"^LOAD-NS (\d+) " + re.escape(str(script)) + "$", raw, re.M)
    counters = re.search(r"WORK gc-ns=(\d+) links=(\d+) emits=(\d+) units=(\d+) sites=(\d+) exit", raw)
    if not elapsed or not counters:
        raise ValueError(f"missing trace data in {log}")
    return [int(elapsed[1]), *map(int, counters.groups()),
            *([int(t) for _, t, _ in calls] or ["-"] * len(CHECKS))]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("tree", type=Path, help="configured SBCL tree with at least 18 host FASLs")
    parser.add_argument("before", type=Path)
    parser.add_argument("after", type=Path)
    parser.add_argument("--pairs", type=int, default=7)
    parser.add_argument("--count", type=int, choices=(18, 94), default=18,
                        help="number of host files to replay")
    args = parser.parse_args()
    if args.pairs < 1:
        parser.error("need a positive number of pairs")
    work = Path(tempfile.mkdtemp(prefix="host-speed.")).resolve()
    print(work, flush=True)
    tree = work / "tree"
    shutil.copytree(args.tree, tree, symlinks=True)
    prefix = work / "host-prefix.cl"
    src = (HERE / "host-prefix.cl").read_text()
    prefix.write_text(src.replace("0 18)", f"0 {args.count})"))
    images = {"before": args.before.resolve(), "after": args.after.resolve()}
    for name, image in images.items():
        print(name, hashlib.sha256(image.read_bytes()).hexdigest())
    rows = []
    with (work / "results.tsv").open("w") as results:
        writer = csv.writer(results, delimiter="\t", lineterminator="\n")
        writer.writerow(FIELDS)
        for i in range(args.pairs):
            for name in (images if i % 2 == 0 else reversed(images)):
                for case in ("prefix", "dispatch"):
                    script = prefix if case == "prefix" else HERE / "host-dispatch.cl"
                    values = measure(images[name], tree, script,
                                     work / f"{i}-{name}-{case}.log", args.count)
                    row = [i + 1, name, case, *values]
                    writer.writerow(row)
                    rows.append(row)
            results.flush()
    for case in ("prefix", "dispatch"):
        for name in images:
            times = [r[3] for r in rows if r[1:3] == [name, case]]
            print(case, name, f"{median(times) / 1e6:.3f} ms")


if __name__ == "__main__":
    main()
