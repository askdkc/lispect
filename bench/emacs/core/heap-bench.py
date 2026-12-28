"""Compare a reference and candidate macOS Emacs app in fresh processes."""
from pathlib import Path
from statistics import median
import os
import subprocess
import sys
import tempfile


def measure(exe, weak):
    suite = Path(__file__).with_name({"--weak": "weak-chain.el",
                                      "--links": "weak-links.el"}.get(weak, "heap-bench.el"))
    with tempfile.TemporaryFile() as out:
        proc = subprocess.Popen([exe, "-Q", "--batch", "-l", suite],
                                stdout=out)
        _, status, usage = os.wait4(proc.pid, 0)
        proc.returncode = os.waitstatus_to_exitcode(status)
        if proc.returncode:
            raise RuntimeError(f"{exe} exited with status {proc.returncode}")
        out.seek(0)
        samples, results = {}, {}
        for line in out.read().decode().splitlines():
            name, ms, result, values = line.split("\t")
            results[name] = result
            observations = [float(v) for v in values.strip("()").split()]
            if len(observations) != (1 if weak else 9) or median(observations) != float(ms):
                raise ValueError(line)
            samples[name] = float(ms)
        if len(samples) != (5 if weak else 8):
            raise ValueError("incomplete suite")
        samples["peak-rss-MiB"] = usage.ru_maxrss / 1048576
        return samples, results


def compare(work, reference, weak=False):
    baseline = None
    runs = [[], []]
    for i in range(5):
        for j in ((0, 1) if i % 2 == 0 else (1, 0)):
            name = (reference, "Lispect")[j]
            row, results = measure(work / (name + ".app") / "Contents/MacOS/Emacs", weak)
            if baseline is None:
                baseline = results
            if baseline != results:
                raise ValueError(f"observable results differ for {name}")
            runs[j].append(row)
    print("workload\treference\tLispect\treference_samples\tLispect_samples")
    for key in runs[0][0]:
        a, b = [[round(row[key], 4) for row in group] for group in runs]
        print(key, median(a), median(b), a, b, sep="\t")


if __name__ == "__main__":
    if len(sys.argv) not in (3, 4) or (len(sys.argv) == 4 and sys.argv[3] not in ("--weak", "--links")):
        sys.exit("usage: heap-bench.py WORK REFERENCE [--weak|--links]")
    compare(Path(sys.argv[1]), sys.argv[2], sys.argv[3] if len(sys.argv) == 4 else None)
