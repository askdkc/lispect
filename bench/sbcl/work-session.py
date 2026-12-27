"""Time a sequence of ARM64 host edits from cold startup through final exit."""

import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from time import monotonic

ROOT = Path(__file__).resolve().parents[2]
SOURCE = "src/code/misc.lisp"
REQUEST = f'(with-math-journal (in-host-compilation-mode (lambda () (load "{SOURCE}"))))\n'


def measure(tree, image, count, session):
    env = dict(os.environ, SBCL_ARM64_SOURCE_HOST="1", SBCL_ARM64_SESSION=str(int(session)))
    for key in ("SBCL_ARM64_RETRY_LOADS_FROM", "SBCL_ARM64_RETRY_ADAPTER"):
        env.pop(key, None)
    source = tree / SOURCE
    if source.resolve() != source:
        raise ValueError("expected a regular source in the private tree")
    original = source.read_bytes()
    command = ["sh", "tools/sbcl-direct.sh", tree, image, ROOT / "target/arm64/lispect",
               "18", "43"]
    times = []
    process = None
    start = monotonic()
    try:
        for index in range(count):
            tick = monotonic()
            marker = f"HOST-EDIT-{index}"
            source.write_bytes(original + f'\n(format t "~&{marker}~%")\n'.encode())
            if not session or index == 0:
                process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                                           stderr=subprocess.STDOUT, stdin=subprocess.PIPE)
                if not session:
                    process.stdin.close()
            else:
                process.stdin.write(REQUEST.encode())
                process.stdin.flush()
            seen = committed = ready = False
            for line in process.stdout:
                if line.strip() == marker.encode():
                    seen = True
                if line.startswith(b"SESSION-COMMIT"):
                    committed = True
                if line.startswith(b"SESSION-READY"):
                    ready = True
                    break
                if line.startswith(b"SESSION-ROLLBACK") or b" error #" in line:
                    raise RuntimeError(line.decode(errors="replace"))
            if not seen or (session and (not ready or (index and not committed))):
                raise RuntimeError(f"edit {index} was not applied")
            if not session and process.wait():
                raise RuntimeError("cold invocation failed")
            times.append(monotonic() - tick)
        if session:
            process.stdin.close()
            process.stdout.read()
            if process.wait():
                raise RuntimeError("session shutdown failed")
        return monotonic() - start, times
    finally:
        if process and process.poll() is None:
            process.stdin.close()
            process.stdout.read()
            process.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("tree", type=Path)
    parser.add_argument("image", type=Path)
    parser.add_argument("--edits", type=int, default=3)
    args = parser.parse_args()
    if args.edits < 2:
        parser.error("at least two edits are needed")
    results = []
    print("mode\ttotal-s\tper-edit-s", flush=True)
    for session in (True, False):
        with tempfile.TemporaryDirectory(dir=ROOT / "target") as work:
            tree = Path(work) / "tree"
            subprocess.run(["cp", "-Rc", args.tree.resolve(), tree], check=True)
            total, times = measure(tree, args.image.resolve(), args.edits, session)
            print("session" if session else "restart", total, *times, sep="\t", flush=True)
            results.append(total)
    print("overall-speedup", results[1] / results[0], sep="\t")


if __name__ == "__main__":
    main()
