"""Rebuild a trusted native-block tree from its Lispect files only."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import argparse
import re
import runpy
import subprocess


def objects(directory):
    names = (directory / "objects.txt").read_text().splitlines()
    if not names or len(names) != len(set(names)) or any(
            not re.fullmatch(r'[a-zA-Z0-9_][a-zA-Z0-9_-]*\.o', n) for n in names):
        raise ValueError("invalid object list")
    return names


def rebuild(compiler, source, dest, jobs, *, closure_dispatch=None):
    names = objects(source)
    if not 1 <= jobs <= 64:
        raise ValueError("expected 1..64 jobs")
    verify_guards = runpy.run_path(str(Path(__file__).with_name("emacs-unit.py")))["without_spans"]
    dest.mkdir(parents=True, exist_ok=False)

    def compile_one(name):
        stem = name[:-2]
        ir = dest / (stem + ".native.ll")
        with ir.open("xb") as output:
            cmd = [compiler, source / (stem + ".lisp")]
            if closure_dispatch and name == "eval.o":
                cmd.append(closure_dispatch)
            subprocess.run(cmd, stdout=output, check=True)
        # The kit has no original C or LLVM module to compare against.
        # Check the emitted guards and their targets before invoking clang.
        verify_guards(ir.read_text())
        flags = ["-O2"]
        if name in ("alloc.o", "pdumper.o"):
            flags.append("-flto=thin")
        if name == "alloc.o":
            flags.append("-O3")
        subprocess.run(["clang", *flags, "-Xclang", "-llvm-verify-each", "-x", "ir",
                        "-c", ir.name, "-o", name + ".tmp"], cwd=dest, check=True)
        (dest / (name + ".tmp")).rename(dest / name)
    with ThreadPoolExecutor(max_workers=jobs) as pool:
        list(pool.map(compile_one, names))
    (dest / "objects.txt").write_text("".join(n + "\n" for n in names))
    print(f"Rebuilt {len(names)} native objects in {dest}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("compiler", type=Path)
    cli.add_argument("source", type=Path)
    cli.add_argument("dest", type=Path)
    cli.add_argument("jobs", type=int, default=6, nargs="?")
    a = cli.parse_args()
    rebuild(a.compiler.resolve(), a.source.resolve(), a.dest.resolve(), a.jobs)
