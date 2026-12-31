"""Measure one signed Emacs build or rotate several builds on one Mac."""
from pathlib import Path
from statistics import median
import argparse
import json
import runpy
import subprocess
import tempfile

sample = runpy.run_path(str(Path(__file__).with_name("compare-builds.py")))["sample"]


def compare(apps, rounds):
    programs = {}
    for app in apps:
        exe = app.resolve(strict=True) / "Contents/MacOS/Emacs"
        subprocess.run(["codesign", "--verify", "--strict", app], check=True)
        version = subprocess.check_output([exe, "--version"], text=True).splitlines()[0]
        if version != "GNU Emacs 31.1.90":
            raise ValueError(version)
        programs[str(app)] = exe
    if not programs or len(programs) != len(apps):
        raise ValueError("provide distinct application paths")
    samples = {key: [] for key in programs}
    with tempfile.TemporaryDirectory() as home:
        for key, exe in programs.items():
            sample(exe, home)
        order = list(programs)
        for i in range(rounds):
            for key in order:
                samples[key].append(sample(programs[key], home))
            order = order[1:] + order[:1]
    return {key: {"binary_bytes": programs[key].stat().st_size,
                  "median_ms": {metric: median(row[metric] for row in rows) for metric in rows[0]},
                  "samples": rows} for key, rows in samples.items()}


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("apps", nargs="+", type=Path)
    cli.add_argument("--rounds", type=int, default=9)
    args = cli.parse_args()
    if args.rounds < 1:
        cli.error("positive round count required")
    print(json.dumps(compare(args.apps, args.rounds), indent=2))
