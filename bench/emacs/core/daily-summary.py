"""Check four alternating GUI launches per suite and summarize per-launch statistics."""
import csv
import statistics
import sys
from pathlib import Path


def read_suite(directory, suite):
    launches = []
    metadata = set()
    for n in range(1, 5):
        with (directory / f"daily-{suite}{n}.tsv").open() as f:
            metadata.add(f.readline().strip())
            rows = list(csv.DictReader(f, delimiter="\t"))
        launch = {(r["task"], r["mode"], r["variant"]): r for r in rows}
        if len(launch) != len(rows) or len(rows) != (14 if suite == "run" else 9):
            raise ValueError(f"Missing or duplicate cases in {suite}{n}")
        if launches and launch.keys() != launches[0].keys():
            raise ValueError("Mode or workload changed")
        launches.append(launch)
    if len(metadata) != 1:
        raise ValueError("Inconsistent frame or build metadata")
    return launches


def summarize(directory):
    writer = csv.writer(sys.stdout, delimiter="\t", lineterminator="\n")
    metrics = "p50_ms p95_ms p99_ms draw_p50_ms gcs max_no_gc_ms".split()
    writer.writerow(["suite", "task", "mode", "variant", *metrics, "launch_p99_ms"])
    hashes = {}
    for suite in ("run", "focus"):
        launches = read_suite(directory, suite)
        for key in launches[0]:
            rows = [launch[key] for launch in launches]
            check = (key[0], key[2] == "indent")
            for row in rows:
                if row["n"] != "600" or hashes.setdefault(check, row["sha256"]) != row["sha256"]:
                    raise ValueError(f"Sample count or text mismatch for {key}")
            medians = [statistics.median(float(r[m]) for r in rows) for m in metrics]
            writer.writerow([suite, *key, *(f"{x:.4f}" for x in medians),
                             ",".join(r["p99_ms"] for r in rows)])


if __name__ == "__main__":
    summarize(Path(sys.argv[1]))
