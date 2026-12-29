"""Build and install a checked Lispect Emacs from a trusted source tree."""
import argparse
import os
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
CLI = ROOT / "tools/lispect"


def run(*args):
    print("+", shlex.join(map(str, args)), flush=True)
    subprocess.run(args, cwd=ROOT, check=True)


def build(source, work, destination, jobs, *, resume=False):
    source = source.expanduser().resolve()
    work = work.expanduser().absolute()
    destination = destination.expanduser()
    destination = destination.parent.resolve() / destination.name
    if not (source / "src/alloc.c").is_file() or not (source / "lisp").is_dir():
        raise SystemExit("Expected an Emacs source tree")
    if not resume and os.path.lexists(work):
        raise SystemExit("Use a fresh WORK directory")
    work = work.resolve()
    if destination.suffix != ".app" or os.path.lexists(destination):
        raise SystemExit("Use a new .app destination")
    if source in work.parents or source in destination.parents:
        raise SystemExit("Keep WORK and the installation outside the Emacs checkout")
    if destination == work or destination in work.parents:
        raise SystemExit("The installation cannot contain WORK")
    for path in (source, work, ROOT):
        if not re.fullmatch(r"/[a-zA-Z0-9_./+-]+", str(path)):
            raise SystemExit(f"Unsupported build path: {path}")
    kit, rebuilt = work / "kit", work / "rebuilt"
    if any(d == destination or d in destination.parents for d in (kit, rebuilt, work / "logs")):
        raise SystemExit("Keep the installation outside kit, rebuilt and logs")
    saved = work / "logs/Standard.app"
    origin = work / "logs/source.path"
    native = rebuilt / "native.pending"
    strict = rebuilt / "build/strict.pending"
    if resume:
        if (not origin.is_file() or origin.read_text() != str(source)
                or not (saved / "Contents/MacOS/Emacs").is_file()
                or native.is_file() == strict.is_file()):
            raise SystemExit("Expected a pending native or ELN build for this source tree")
    else:
        work.mkdir(parents=True)
    jobs = str(jobs)
    run("make", "emacs-core", "emacs-module")
    with tempfile.TemporaryDirectory(dir=work, prefix="reference-") as reference:
        standard = Path(reference) / "Standard.app"
        if resume:
            saved.rename(standard)
        else:
            # Keep only the reference bundle through the independent rebuild.
            # The configured C sources and their objects go away before it starts.
            with tempfile.TemporaryDirectory(dir=work, prefix="import-") as scratch:
                core = Path(scratch) / "core"
                try:
                    run(CLI, "emacs", "cross", "core", source, core, jobs)
                    run(CLI, "emacs", "export", core, kit, jobs)
                    (core / "Standard.app").rename(standard)
                finally:
                    logs = work / "logs"
                    logs.mkdir()
                    for path in core.glob("*.log"):
                        shutil.copy2(path, logs)
            origin.write_text(str(source))
        try:
            if resume and strict.is_file():
                run(CLI, "emacs", "retry", rebuilt, jobs)
            else:
                run(CLI, "emacs", "rebuild", kit, rebuilt, jobs)
        except BaseException:
            # Retain the original reference only for a resumable failure.
            if native.is_file() or strict.is_file():
                standard.rename(saved)
                print("Fix the reported inputs and rerun cross install with --resume", file=sys.stderr)
            raise
        run(sys.executable, ROOT / "tests/emacs-kit.py", kit, rebuilt,
            standard / "Contents/MacOS/Emacs")
    run(CLI, "emacs", "install", rebuilt, destination)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(prog="lispect emacs cross install", description=__doc__)
    cli.add_argument("source", type=Path, help="unmodified Emacs 31.1.90 tree")
    cli.add_argument("work", type=Path, help="new directory for kit, rebuilt app and logs")
    cli.add_argument("destination", type=Path, help="new .app path, may contain spaces")
    cli.add_argument("jobs", type=int, nargs="?", default=6, help="parallel jobs (1-64, default 6)")
    cli.add_argument("--resume", action="store_true", help="retry pending native or ELN inputs from WORK")
    args = cli.parse_args()
    if not 1 <= args.jobs <= 64:
        cli.error("jobs must be 1..64")
    try:
        build(args.source, args.work, args.destination, args.jobs, resume=args.resume)
    except subprocess.CalledProcessError as exc:
        print(f"Failed: {shlex.join(map(str, exc.cmd))}", file=sys.stderr)
        raise SystemExit(exc.returncode) from None
