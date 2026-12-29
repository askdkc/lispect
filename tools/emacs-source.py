"""Build and install a checked Lispect Emacs from a trusted source tree."""
import argparse
import os
from pathlib import Path
import re
import runpy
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


def build(source, work, destination, jobs, *, resume=False, compare=False, bootstrap=None, plan=False):
    # Old pending comparison workspaces contain a saved reference. They
    # can resume without re-running the comparison builds.
    work = work.expanduser().absolute()
    receipt = work / "emacs-build.json"
    legacy = resume and not receipt.is_file() and (work / "logs/source.path").is_file()
    if compare or legacy:
        if plan or bootstrap:
            raise SystemExit("--plan and --bootstrap are for direct builds only")
        return compare_build(source, work, destination, jobs, resume=resume)
    if resume and not receipt.is_file():
        raise SystemExit("Expected a pending source build for --resume")
    if not receipt.is_file() and os.path.lexists(work):
        raise SystemExit("Use a fresh WORK directory")
    argv = [str(source), "--work", str(work), "-o", str(destination), "-j", str(jobs)]
    if bootstrap:
        argv.extend(["--bootstrap", str(bootstrap)])
    if plan:
        argv.append("--plan")
    runpy.run_path(str(ROOT / "tools/emacs-compile.py"))["main"](argv)


def compare_build(source, work, destination, jobs, *, resume=False):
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
    capture = rebuilt / "build/capture.pending"
    if resume:
        if (not origin.is_file() or origin.read_text() != str(source)
                or not (saved / "Contents/MacOS/Emacs").is_file()
                or sum(path.is_file() for path in (native, strict, capture)) != 1):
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
            # Retain the reference bundle and module-test headers outside the kit.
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
                    for name in ("config.h", "emacs-module.h"):
                        header = core / "src/src" / name
                        if header.is_file():
                            (logs / "module-headers").mkdir(exist_ok=True)
                            shutil.copy2(header, logs / "module-headers" / name)
            origin.write_text(str(source))
        try:
            if resume and (strict.is_file() or capture.is_file()):
                run(CLI, "emacs", "retry", rebuilt, jobs)
            else:
                run(CLI, "emacs", "rebuild", kit, rebuilt, jobs)
        except BaseException:
            # Retain the original reference only for a resumable failure.
            if native.is_file() or strict.is_file() or capture.is_file():
                standard.rename(saved)
                print("Fix the reported inputs and rerun cross install with --resume", file=sys.stderr)
            raise
        run(sys.executable, ROOT / "tests/emacs-kit.py", kit, rebuilt,
            standard / "Contents/MacOS/Emacs")
    run(CLI, "emacs", "install", rebuilt, destination)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(prog="lispect emacs cross install", description=__doc__)
    cli.add_argument("source", type=Path, help="unmodified Emacs 31.1.90 tree")
    cli.add_argument("work", type=Path, help="directory for the Lispect project and compiler cache")
    cli.add_argument("destination", type=Path, help="new .app path, may contain spaces")
    cli.add_argument("jobs", type=int, nargs="?", default=6, help="parallel jobs (1-64, default 6)")
    cli.add_argument("--resume", action="store_true", help="retry pending native or ELN inputs from WORK")
    cli.add_argument("--plan", action="store_true", help="check direct build inputs without writing")
    cli.add_argument("--bootstrap", type=Path, help="Emacs executable for upstream data generation")
    cli.add_argument("--compare", action="store_true",
                     help="also build a standard and a comparison app before rebuilding the exported kit")
    args = cli.parse_args()
    if not 1 <= args.jobs <= 64:
        cli.error("jobs must be 1..64")
    try:
        build(args.source, args.work, args.destination, args.jobs, resume=args.resume,
              compare=args.compare, bootstrap=args.bootstrap, plan=args.plan)
    except subprocess.CalledProcessError as exc:
        print(f"Failed: {shlex.join(map(str, exc.cmd))}", file=sys.stderr)
        raise SystemExit(exc.returncode) from None
