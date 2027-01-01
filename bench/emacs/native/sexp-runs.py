"""Time warm forward-sexp on repeated and distinct inputs in fresh Emacs processes."""
import argparse
import json
from pathlib import Path
import runpy
from statistics import median
import subprocess
import tempfile

SCRIPT = Path(__file__).with_suffix(".el").resolve()
runtime = runpy.run_path(str(SCRIPT.with_name("whole-runtime.py")))
digest = runtime["digest"]
CASES = ("repeated", "distinct")


def measure(exe, home):
    output = subprocess.check_output(
        [exe, "-Q", "--batch", "-l", SCRIPT], env=runtime["environment"](exe, home),
        text=True, timeout=60)
    times, results = {}, {}
    for line in output.splitlines():
        if line:
            key, ms, result = line.split("\t")
            if key in times or not float(ms) > 0:
                raise ValueError(line)
            times[key], results[key] = float(ms), result
    if tuple(times) != CASES:
        raise ValueError("Missing forward-sexp measurements")
    return times, results


def compare(paths, rounds):
    hashes = {key: digest(p) for key, p in paths.items()}
    order = list(paths)
    rows = {key: [] for key in paths}
    reference = None
    with tempfile.TemporaryDirectory() as home:
        for i in range(-1, rounds):
            for key in order:
                times, values = measure(paths[key], home)
                if reference is None:
                    reference = values
                if values != reference:
                    raise ValueError(f"{key} point or buffer mismatch")
                if i >= 0:
                    rows[key].append(times)
            if i >= 0:
                order = order[1:] + order[:1]
    if hashes != {key: digest(p) for key, p in paths.items()}:
        raise ValueError("Executable changed during timing")
    stats = {k: {c: median(t[c] for t in data) for c in CASES} for k, data in rows.items()}
    return dict(rounds=rounds, executable_sha256=hashes, workload_sha256=digest(SCRIPT),
                results=reference, median_ms=stats, samples_ms=rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--before", type=Path, help="Optional build before just this change")
    parser.add_argument("--rounds", type=int, default=12)
    args = parser.parse_args()
    paths = {"baseline": args.baseline, "candidate": args.candidate}
    if args.before:
        paths["before"] = args.before
    if args.rounds <= 0 or args.rounds % len(paths):
        parser.error("Choose a positive multiple of the number of executables")
    print(json.dumps(compare({k: p.resolve(strict=True) for k, p in paths.items()}, args.rounds), indent=2))
