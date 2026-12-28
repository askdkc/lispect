"""Run from the Lispect root with a trusted Emacs target."""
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


with tempfile.TemporaryDirectory() as work:
    check(sys.argv[1], sys.argv[2], Path(work))
print("ELN batch, dependency invalidation, corruption and failed publication passed")
