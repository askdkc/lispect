"""Exercise path checks, build isolation and publication order without a checkout."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
TOOL = ROOT / "tools/lispect"
build = runpy.run_path(str(ROOT / "tools/emacs-source.py"))["build"]


with tempfile.TemporaryDirectory(dir=ROOT / "target") as tmp:
    root = Path(tmp)
    source = root / "emacs"
    (source / "lisp").mkdir(parents=True)
    (source / "src").mkdir()
    (source / "src/alloc.c").write_text("unchanged")
    dest = root / "Applications/Lispect Emacs.app"
    used = root / "existing"
    used.mkdir()
    other = root / "existing.app"
    other.mkdir()
    link = root / "broken.app"
    link.symlink_to(root / "absent")
    fresh = root / "fresh"
    for work, app, jobs in [
        (used, dest, "1"), (fresh, other, "1"), (fresh, link, "1"),
        (fresh, dest, "0"), (fresh, dest, "65"), (fresh, root / "wrong", "1"),
        (source / "build", dest, "1"), (fresh, source / "build.app", "1"),
        (fresh, fresh / "rebuilt/test.app", "1"), (fresh, fresh / "kit/test.app", "1"),
    ]:
        result = subprocess.run([TOOL, "emacs", "cross", "install", source, work, app, jobs],
                                cwd=root, capture_output=True)
        assert result.returncode and not fresh.exists() and not dest.exists(), result
    assert other.is_dir() and link.is_symlink() and not (source / "build").exists()

    # Simulate only the expensive subprocesses. Use the real temporary
    # directory and log handling, including failure at each stage.
    stages = ["make", "core", "export", "rebuild", "audit", "install"]
    for failure in [*stages, None]:
        work = root / f"test-{failure}"
        calls = []

        def run(*args):
            step = stages[len(calls)]
            calls.append(step)
            if step == "make":
                assert args == ("make", "emacs-core", "emacs-module")
            elif step == "core":
                assert args[:5] == (TOOL, "emacs", "cross", "core", source)
                assert args[-1] == "7"
                core = args[5]
                (core / "Standard.app/Contents/MacOS").mkdir(parents=True)
                (core / "Standard.app/Contents/MacOS/Emacs").touch()
                (core / "build.log").write_text("core log")
                (core / "src/src").mkdir(parents=True)
                for name in ("config.h", "emacs-module.h"):
                    (core / "src/src" / name).write_text(name)
            elif step == "export":
                assert args[:3] == (TOOL, "emacs", "export")
                assert (args[3] / "Standard.app").is_dir()
                assert args[4:] == (work / "kit", "7")
                args[4].mkdir()
            elif step == "rebuild":
                assert not list(work.glob("import-*"))
                assert args == (TOOL, "emacs", "rebuild", work / "kit", work / "rebuilt", "7")
                args[4].mkdir()
            elif step == "audit":
                assert args[:4] == (sys.executable, ROOT / "tests/emacs-kit.py",
                                    work / "kit", work / "rebuilt")
                assert args[4].is_file()
            else:
                assert not list(work.glob("reference-*"))
                assert args == (TOOL, "emacs", "install", work / "rebuilt", dest)
            if step == failure:
                raise subprocess.CalledProcessError(1, args)

        with patch.dict(build.__globals__, run=run):
            try:
                build(source, work, dest, 7, compare=True)
            except subprocess.CalledProcessError:
                assert failure and calls == stages[:stages.index(failure) + 1]
            else:
                assert not failure and calls == stages
        assert not list(work.glob("reference-*")) and not list(work.glob("import-*"))
        if "core" in calls:
            assert (work / "logs/build.log").read_text() == "core log"
            for name in ("config.h", "emacs-module.h"):
                assert (work / "logs/module-headers" / name).read_text() == name
    # The same source checkout must resume without another import. Exercise
    # two successive failures, with the original reference kept for audit.
    work = root / "resume"
    rebuilt = work / "rebuilt"
    calls = []

    def resume_run(*args):
        if args[0] == "make":
            calls.append("make")
        elif args[0] == sys.executable:
            assert args[-1].read_text() == "reference"
            calls.append("audit")
        else:
            op = args[2]
            calls.append(op)
            if op == "cross":
                ref = args[5] / "Standard.app/Contents/MacOS"
                ref.mkdir(parents=True)
                (ref / "Emacs").write_text("reference")
            elif op == "export":
                args[4].mkdir()
            elif op == "rebuild":
                if not rebuilt.exists():
                    (rebuilt / "build").mkdir(parents=True)
                    (rebuilt / "native.pending").touch()
                else:
                    (rebuilt / "native.pending").unlink()
                    (rebuilt / "build/strict.pending").touch()
                raise subprocess.CalledProcessError(1, args)
            elif op == "retry":
                assert args[3:] == (rebuilt, "7")
                (rebuilt / "build/strict.pending").unlink()

    with patch.dict(build.__globals__, run=resume_run):
        for retry in (False, True):
            try:
                build(source, work, dest, 7, resume=retry, compare=not retry)
            except subprocess.CalledProcessError:
                assert (work / "logs/Standard.app/Contents/MacOS/Emacs").is_file()
            else:
                raise AssertionError("failed build installed")
        build(source, work, dest, 7, resume=True)
        assert calls == ["make", "cross", "export", "rebuild",
                         "make", "rebuild", "make", "retry", "audit", "install"]
        assert not (work / "logs/Standard.app").exists()
        try:
            build(source, work, dest, 7, resume=True)
        except SystemExit:
            pass
        else:
            raise AssertionError("resumed a completed installation")
    assert (source / "src/alloc.c").read_text() == "unchanged"
print("Source path checks, bootstrap isolation, failure handling and install order passed")
