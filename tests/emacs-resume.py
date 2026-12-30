"""Exercise cross all recovery without building Emacs or running a real app."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    tools = root / "tools"
    tools.mkdir()
    cross = tools / "emacs-cross"
    shutil.copy2("tools/emacs-cross", cross)
    src, work = root / "source", root / "lispect-emacs31"
    (src / "src").mkdir(parents=True)
    (src / "lisp").mkdir()
    for name in ("src/alloc.c", "src/emacs.c", "configure.ac"):
        (src / name).write_text(name)
    hashes = root / "bench/emacs/core/source.sha256"
    hashes.parent.mkdir(parents=True)
    hashes.write_text(hashlib.sha256(b"src/alloc.c").hexdigest() + "  alloc.c\n")
    trace = root / "trace"
    env = dict(os.environ, PATH=str(tools) + ":" + os.environ["PATH"], TRACE=str(trace))
    for name, body in [("make", 'echo "$1" >> "$TRACE"'), ("codesign", 'exit 0')]:
        tool = tools / name
        tool.write_text("#!/bin/sh\n" + body + "\n")
        tool.chmod(0o755)

    def check(resume):
        trace.write_text("")
        result = subprocess.run([cross, "all"], cwd=src, env=env, capture_output=True)
        assert result.returncode == (0 if resume else 2), result
        expected = ["test-emacs-compat", "emacs-editor", "check-emacs-eln-gc", "emacs-tree"]
        assert trace.read_text().splitlines() == (expected if resume else [])

    work.mkdir()
    check(False)
    exe = work / "Lispect.app/Contents/MacOS/Emacs"
    exe.parent.mkdir(parents=True)
    exe.write_text("#!/bin/sh\nexit 0\n")
    exe.chmod(0o755)
    shutil.copytree(src, work / "src")
    (work / "units").mkdir()
    (work / "units/manifest.tsv").write_text("compiled")
    for app in ("Standard", "Lispect"):
        for name in ("buffer", "primitives"):
            (work / f"{app}.{name}").write_text(name)
    check(False)
    (work / "compat").mkdir()
    check(False)  # Older cores still contain the unsafe startup lookup.
    (work / "core.source").write_text(str(src.resolve()))
    check(False)
    (work / "core.version").write_text("0.13.2")
    check(False)
    (work / "core.version").write_text("0.15.1")
    check(True)
    (work / "core.source").write_text("another tree")
    check(False)
    (work / "core.source").write_text(str(src.resolve()))
    check(True)
    (work / "Standard.buffer").write_text("mismatch")
    check(False)
    assert (work / "Standard.buffer").read_text() == "mismatch"
