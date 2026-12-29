"""Run from the Lispect root with a trusted Emacs target."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def check(tool, target, root):
    src, out = root / "source", root / "output"
    src.mkdir()
    (src / "nested").mkdir()
    a = src / "a.el"
    b = src / "b.el"
    c = src / "nested" / "space name.el"
    for i, path in enumerate((a, b, c)):
        path.write_text(f";; -*- lexical-binding: t; -*-\n(defun test{i} () {i})\n")
    (src / "binary.el").write_bytes(b";ELC\x00")
    cmd = [sys.executable, "tools/emacs-tree.py", tool, target, src, out, "1"]

    def run(count, incremental="1"):
        result = subprocess.check_output([*cmd, incremental], text=True)
        assert f"3 modules, {count} built, {3-count} reused, 1 binary" in result, result

    run(3)
    manifest = (out / "manifest.tsv").read_text()
    assert "BYTECODE\t./binary.el" in manifest and "./nested/space name.el" in manifest
    run(0)
    assert (out / "manifest.tsv").read_text() == manifest
    (out / "a.eln").write_bytes(b"broken")
    run(1)
    a.write_text(a.read_text().replace("() 0", "() 7"))
    run(2)
    run(3, "0")
    subprocess.run([target, "-Q", "--batch", "-l", out / "a.eln", "-l", out / "b.eln",
                    "-l", out / "nested/space name.eln", "--eval",
                    "(unless (equal (list (test0) (test1) (test2)) '(7 1 2)) (error \"wrong ELN\"))"],
                   check=True)
    prior = (out / "a.eln").read_bytes()
    b.write_text("(")
    failed = subprocess.run([*cmd, "1"], capture_output=True)
    assert failed.returncode and b"ELN batch failed" in failed.stderr
    assert (out / "a.eln").read_bytes() == prior
    # An oversized local frame must never be handed to the native linker.
    b.write_text(";; -*- lexical-binding: t; -*-\n(defun many () " + "(1+ 1) " * 1100 + ")\n")
    failed = subprocess.run([tool, "eln-strict", b, root / "many.eln", "--emacs=" + target],
                            capture_output=True)
    assert failed.returncode and b"frame-size" in failed.stderr
    assert not (root / "many.eln").exists()


def check_removal(tool, target, root):
    src, out = root / "changes", root / "artifacts"
    src.mkdir()
    cmd = [sys.executable, "tools/emacs-tree.py", tool, target, src, out, "4"]

    def run(count, reused=1, incremental="1"):
        result = subprocess.check_output([*cmd, incremental], text=True)
        assert f", {count} built, {reused} reused," in result, result

    def snapshot():
        return {p.relative_to(out): p.read_bytes() for p in out.rglob("*") if p.is_file()}

    for name in ("keep", "gone", "old name", "binary", "edited", "linked", "unlisted"):
        directory = src / name
        directory.mkdir()
        (directory / "fn.el").write_text("(defun fn () 1)\n")
    run(7, 0)
    (out / "local.eln").write_bytes(b"unmanaged")
    (out / "local.eln.log").write_bytes(b"notes")
    (src / "gone/fn.el").unlink()
    (src / "old name/fn.el").rename(src / "old name/new.el")
    (src / "binary/fn.el").write_bytes(b";ELC\x00")

    # A valid batch and a failing batch must publish nothing together.
    before = snapshot()
    bad = src / "gone/bad.el"
    bad.write_text("(")
    (src / "first.el").write_text("(defun first () 1)\n")
    failed = subprocess.run([*cmd, "1"], capture_output=True)
    assert failed.returncode and b"ELN batch failed" in failed.stderr
    assert snapshot() == before
    bad.unlink()
    (src / "first.el").unlink()

    for name in ("edited", "linked", "unlisted"):
        (src / name / "fn.el").unlink()
    (out / "edited/fn.eln").write_bytes(b"user edit")
    external = root / "external"
    (out / "linked").rename(external)
    (out / "linked").symlink_to(external)
    manifest = out / "manifest.tsv"
    manifest.write_text("".join(line for line in manifest.read_text().splitlines(True)
                                if not line.startswith("./unlisted/")))
    cache = out / ".eln-build.json"
    saved = json.loads(cache.read_text())
    entry = saved["units"]["linked/fn.el"]
    saved["units"]["../external/fn.el"] = [*entry[:2], entry[2].replace("linked", "../external")]
    with manifest.open("a") as f:
        f.write(saved["units"]["../external/fn.el"][2] + "\n")
    cache.write_text(json.dumps(saved))
    run(1)
    for name in ("gone/fn", "old name/fn", "binary/fn"):
        for suffix in (".eln", ".eln.log"):
            assert not (out / (name + suffix)).exists()
    assert (out / "old name/new.eln").is_file()
    assert "BYTECODE\t./binary/fn.el" in manifest.read_text()
    assert (out / "local.eln").read_bytes() == b"unmanaged"
    assert (out / "local.eln.log").read_bytes() == b"notes"
    assert (out / "edited/fn.eln").read_bytes() == b"user edit"
    assert (out / "unlisted/fn.eln").is_file()
    assert (external / "fn.eln").is_file()
    run(0, 2)
    (src / "old name/new.el").unlink()
    # Block publication after an obsolete unit and a replacement have moved.
    (src / "block.el").write_text("(defun block () 1)\n")
    blocker = out / "block.eln.log"
    blocker.mkdir()
    before = snapshot()
    failed = subprocess.run([*cmd, "1"], capture_output=True)
    assert failed.returncode and b"unsafe output" in failed.stderr
    assert snapshot() == before
    blocker.rmdir()
    (src / "block.el").unlink()
    run(0)
    assert not (out / "old name/new.eln").exists()
    # A forced build still knows the previous generation, but a modified log
    # no longer belongs to the builder.
    (out / "keep/fn.eln.log").write_bytes(b"local notes")
    (src / "keep/fn.el").unlink()
    run(0, 0, "0")
    assert not (out / "keep/fn.eln").exists()
    assert (out / "keep/fn.eln.log").read_bytes() == b"local notes"

    # Legacy caches can authenticate the ELN but not the companion log.
    legacy = src / "legacy.el"
    legacy.write_text("(defun legacy () 1)\n")
    run(1, 0)
    saved = json.loads(cache.read_text())
    del saved["logs"]
    cache.write_text(json.dumps(saved))
    run(0)
    legacy.unlink()
    run(0, 0)
    assert not (out / "legacy.eln").exists()
    assert (out / "legacy.eln.log").is_file()


def check_cross(root):
    # Exercise the CLI and failure propagation without rebuilding Emacs here.
    src, out = root / "checkout", root / "work"
    (src / "src").mkdir(parents=True)
    (src / "lisp").mkdir()
    (src / "src/alloc.c").touch()
    log = root / "calls"
    make = root / "make"
    make.write_text("""#!/bin/sh
set -eu
echo "$1" >> "$CALLS"
if [ "$1" = build-emacs-core ]; then
    for arg do
        case $arg in CORE_WORK=*) work=${arg#*=} ;; esac
    done
    mkdir -p "$work/Lispect.app/Contents/MacOS"
    ln -s /usr/bin/true "$work/Lispect.app/Contents/MacOS/Emacs"
fi
test "$1" != "$FAIL"
""")
    make.chmod(0o755)

    def run(mode, dest, jobs="2", fail="", ok=True):
        log.write_text("")
        env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"],
                   CALLS=str(log), FAIL=fail)
        result = subprocess.run([Path("tools/lispect").resolve(), "emacs", "cross",
                                 mode, src, dest, jobs], env=env, cwd=root, capture_output=True)
        assert (result.returncode == 0) == ok, result
        return log.read_text().splitlines()

    core = ["build-emacs-core", "check-emacs-apps"]
    eln = ["test-emacs-compat", "emacs-editor", "check-emacs-eln-gc", "emacs-tree"]
    assert run("all", out) == core + eln
    assert run("eln", out) == eln
    assert run("core", root / "core") == core
    assert run("prepare", root / "prep") == ["test-emacs-core"]
    assert run("all", out, ok=False) == []
    assert run("all", src / "output", ok=False) == []
    assert run("all", root / "invalid", "0", ok=False) == []
    assert run("eln", out, fail=eln[2], ok=False) == eln[:3]


with tempfile.TemporaryDirectory() as work:
    check_cross(Path(work))
    check(sys.argv[1], sys.argv[2], Path(work))
    check_removal(sys.argv[1], sys.argv[2], Path(work))
print("ELN batch, dependency invalidation, corruption, removal and failed publication passed")
