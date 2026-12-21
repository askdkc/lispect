"""Paired full compiler rebuilds from one source revision on Apple silicon."""

import argparse
import hashlib
import json
import os
import platform
import statistics
import subprocess
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runs", type=int, default=6)
    parser.add_argument("--compiler", type=Path, default=ROOT / "target/arm64/lispect")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("Use at least one paired run")
    compiler = args.compiler.resolve()
    source = ROOT / "compiler/lispect.lisp"
    text = source.read_bytes()
    reference = (ROOT / "tests/translation.sha256").read_text().strip()
    cases = {"clang": [], "arm64": []}
    empty = dict(os.environ, PATH="/nonexistent")
    for key in ("LISPECT_ARM64_RUNTIME", "LISPECT_RUNTIME_DIR"):
        empty.pop(key, None)
    for i in range(args.runs):
        for name in list(cases) if i % 2 == 0 else reversed(cases):
            with tempfile.TemporaryDirectory() as tmp:
                src, exe = Path(tmp) / "source.lisp", Path(tmp) / "compiler"
                src.write_bytes(text)
                native = name == "arm64"
                env = (
                    empty
                    if native
                    else dict(
                        os.environ,
                        LISPECT_RUNTIME_DIR=str(ROOT / "compiler"),
                        CCACHE_DISABLE="1",
                    )
                )
                cmd = [
                    compiler,
                    "build",
                    "--arm64" if native else "--c",
                    src,
                    "-o",
                    exe,
                ]
                start = time.perf_counter_ns()
                subprocess.run(cmd, cwd=tmp, env=env, check=True)
                ms = (time.perf_counter_ns() - start) / 1e6
                if (
                    hashlib.sha256(subprocess.check_output([exe, "emit-c", src], cwd=tmp, env=empty)).hexdigest()
                    != reference
                ):
                    raise RuntimeError("Self translation changed")
                if native:
                    # Developer ID signatures on release downloads differ from
                    # local builds. Compare two fresh generations instead.
                    next_exe = Path(tmp) / "rebuilt"
                    subprocess.run(
                        [exe, "build", src, "-o", next_exe],
                        cwd=tmp,
                        env=empty,
                        check=True,
                    )
                    if exe.read_bytes() != next_exe.read_bytes():
                        raise RuntimeError("Native compiler fixed point changed")
                    subprocess.run(
                        ["/usr/bin/codesign", "--verify", "--strict", exe], check=True
                    )
                cases[name].append(ms)
    medians = {name: statistics.median(times) for name, times in cases.items()}
    report = {
        "host": platform.platform(),
        "source_sha256": hashlib.sha256(text).hexdigest(),
        "compiler_sha256": hashlib.sha256(compiler.read_bytes()).hexdigest(),
        "clang": subprocess.check_output(
            ["clang", "--version"], text=True
        ).splitlines()[0],
        "ms": cases,
        "median_ms": medians,
        "speedup": medians["clang"] / medians["arm64"],
        "target_ms_for_500x": medians["clang"] / 500,
    }
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
