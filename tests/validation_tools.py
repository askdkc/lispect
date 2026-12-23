"""Exercise the actual Git, native validator, cache, oracle and SBCL boundaries."""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
CC = Path(sys.argv.pop(1)).resolve() if len(sys.argv) > 1 else ROOT / "target/arm64/lispect"
SUITE = ROOT / "tools/lispect-suite"


class Gate(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        for ext in ("checks", "lisp"):
            shutil.copy(ROOT / f"examples/clamp.{ext}", self.root)

    def invoke(self, *args, success=True):
        p = subprocess.run(args, capture_output=True, text=True, cwd=self.root, timeout=60)
        self.assertEqual(p.returncode == 0, success, (p.stdout, p.stderr))
        return p.stdout

    def suite(self, *args, success=True):
        return json.loads(self.invoke(SUITE, "--compiler", CC, "--jobs", "2", *args, success=success))

    def test_git(self):
        self.invoke("git", "init", "-q")
        self.invoke("git", "add", "clamp.lisp", "clamp.checks")
        tree = self.invoke("git", "write-tree").strip()
        args = ["validate", "--baseline", tree, "clamp.lisp"]
        self.assertTrue(self.suite(*args)["complete"])
        checks = self.root / "clamp.checks"
        checks.write_text(checks.read_text().replace("140", "141"))
        self.assertFalse(self.suite(*args, success=False)["complete"])

    def test_preview(self):
        files = ["clamp.lisp", ROOT/"examples/verified.lisp"]
        for cached in [False, True]:
            result = self.suite("preview", *files)
            self.assertFalse(result["complete"])
            self.assertEqual([x["cached"] for x in result["results"]], [cached]*2)
        src = self.root / "clamp.lisp"
        src.write_text(src.read_text().replace("(else x)", "(else lo)"))
        self.assertFalse(self.suite("preview", *files, success=False)["ok"])

    def test_shrink_and_replay(self):
        source = self.root / "test.lisp"
        source.write_text('(defun f ((x i64)) i64 0) (defthm zero () (= (f 0) 0)) (print (f (arg-int-or 0 0)))')
        oracle = self.root / "oracle"
        oracle.write_text('#!/bin/sh\necho "$1"\n')
        oracle.chmod(0o700)
        (self.root / "inputs").write_text("[[0],[535]]")
        result = self.suite("diff", "--oracle", oracle, "--inputs", "inputs", source, success=False)
        failure = result["results"][0]
        self.assertEqual(failure["replay"], ["1"])
        (self.root / "spec").write_text("(theorem zero)\n"+failure["regression"])
        out = self.invoke(CC, "--json", "validate", "--baseline-file", source,
                          "--requirements", "spec", source, success=False)
        self.assertFalse(json.loads(out)["complete"])

    @unittest.skipUnless(shutil.which("sbcl"), "SBCL not installed")
    def test_cl(self):
        row = self.suite("cl", ROOT/"examples/squares.cl")
        self.assertTrue(row["ok"])
        self.assertFalse(row["complete"])
        self.assertEqual(row["results"][0]["native"]["stdout"], "(36 9223372037000250000)\n")


if __name__ == "__main__":
    unittest.main()
