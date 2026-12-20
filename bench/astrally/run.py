"""Run the paired Astrally benchmark against this checkout's shared compiler."""

import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ASTRALLY = ROOT.parent / "astrally"
OUT = ROOT / "target/astrally"


def main():
    OUT.mkdir(exist_ok=True, parents=True)
    env = dict(os.environ)
    env.update(
        LISPECT=str(ROOT / "target/selfhost/lispect"),
        LISPECT_RUNTIME_DIR=str(ROOT / "compiler"),
        ASTRALLY_METAL_HOME=str(OUT / "cache"),
    )
    result = subprocess.check_output(
        [sys.executable, "-B", "tools/benchmark_finish_counts.py"],
        cwd=ASTRALLY,
        env=env,
    )
    report = json.loads(result)
    for key in ("1080", "2160", "finish"):
        medians = report[key]["median_ms"]
        if not {"lispect", "previous_cpp"} <= medians.keys():
            raise RuntimeError("Missing shared library or prior C++ baseline")
        print(key, medians)
    for key in ("black_1080", "duplicate_1080"):
        for case, row in report[key].items():
            print(key, case, row["median_ms"])
    print("Kernel load (ms)", report["kernel_load_ms"])
    (OUT / "finish.json").write_bytes(result)


if __name__ == "__main__":
    main()
