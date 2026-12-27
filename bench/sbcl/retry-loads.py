"""Compare group and file retries on private copies of a configured ARM64 tree."""

import argparse
import os
from pathlib import Path
from statistics import median
import subprocess
import tempfile
from time import monotonic


ROOT = Path(__file__).resolve().parents[2]
FIRST = "src/compiler/arm64/parms.lisp"
ENDS = {25: "src/code/defbangstruct.lisp", 43: "src/code/misc.lisp"}
INJECT = b'(error "INJECTED-RETRY")\n'


def measure(tree, image, rolling, end, repeats):
    last = ENDS[end]
    marker = f"DIRECT-OK {end - 18} {last}".encode()
    env = dict(os.environ, SBCL_ARM64_SOURCE_HOST="1")
    env.pop("SBCL_ARM64_SESSION", None)
    env.pop("SBCL_ARM64_RETRY_LOADS_FROM", None)
    env.pop("SBCL_ARM64_RETRY_ADAPTER", None)
    if rolling:
        env["SBCL_ARM64_RETRY_LOADS_FROM"] = FIRST
    command = ["sh", "tools/sbcl-direct.sh", tree, image,
               ROOT / "target/arm64/lispect", "18", str(end)]
    source = tree / last
    if source.resolve() != source:
        raise ValueError("expected a regular source inside the private copy")
    original = source.read_bytes()
    source.write_bytes(INJECT + original)
    times = []
    injected = False
    successes = 0
    first_loads = 0
    start = monotonic()
    with subprocess.Popen(command, cwd=ROOT, env=env, stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as child:
        for line in child.stdout:
            if line.startswith(b"LOAD ") and line.rstrip().endswith(FIRST.encode()):
                first_loads += 1
            if line.startswith(marker):
                successes += 1
            if b"simple-error INJECTED-RETRY" in line:
                injected = True
            if line.startswith(b"Attempt failed"):
                times.append(monotonic() - start)
                if not injected or len(times) > repeats + 1:
                    child.stdin.close()
                    raise RuntimeError("unexpected failure in direct group")
                if len(times) == repeats + 1:
                    source.write_bytes(original)
                injected = False
                start = monotonic()
                child.stdin.write(b"\n")
                child.stdin.flush()
        status = child.wait()
        repair = monotonic() - start
    if status or successes != 1 or len(times) != repeats + 1 or first_loads != (1 if rolling else repeats + 2):
        raise RuntimeError(f"invalid run {status=} {successes=} {first_loads=} {times=}")
    return times[0], median(times[1:]), repair


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tree", type=Path)
    parser.add_argument("image", type=Path)
    parser.add_argument("--end", type=int, choices=ENDS, default=25)
    parser.add_argument("--repeats", type=int, default=5)
    args = parser.parse_args()
    if args.repeats < 1:
        parser.error("expected a positive repeat count")
    results = []
    print("mode\tinitial-failure-s\trepeated-failure-median-s\trepaired-success-s", flush=True)
    for mode in ("group", "rolling"):
        with tempfile.TemporaryDirectory(dir=ROOT / "target") as work:
            tree = Path(work) / "tree"
            subprocess.run(["cp", "-Rc", args.tree.resolve(), tree], check=True)
            row = measure(tree, args.image.resolve(), mode == "rolling", args.end, args.repeats)
            results.append(row)
            print(mode, *row, sep="\t", flush=True)
    print("speedup", *(a / b for a, b in zip(*results)), sep="\t")


if __name__ == "__main__":
    main()
