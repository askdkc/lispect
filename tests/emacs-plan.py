"""Check all inputs first, then retry only failed or changed ELNs."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import os
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch

root = Path(__file__).resolve().parent.parent
plan = runpy.run_path(str(root / "tools/emacs-plan.py"))
tool = (root / "target/arm64/lispect-emacs").resolve()
header = ";;; -*- lexical-binding: t; -*-\n"


def expect_error(fn):
    try:
        fn()
    except ValueError:
        return
    raise AssertionError("bad input accepted")


with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    b = work / "build"
    sources = b / "libraries"
    sources.mkdir(parents=True)
    (b / "inline.el").write_text("")
    (b / "selected.sexp").write_text('(p "p.el" ((0 . 0) nil nil))\n')
    (b / "libraries.tsv").write_text(
        "a.el\ta\t0\t0\t1\t22\t((0 . 0) nil nil)\n"
        "a.el\tm\t0\t1\t23\t45\t((1 . 1) nil nil macro)\n"
        "b.el\tb\t1\t0\t1\t33\t((0 . 0) nil nil)\n")
    preload = b / "lispect-preload-000.el"
    a = sources / "lib-0.el"
    helper = sources / "lib-1.inline.el"
    helper.write_text("(defun helper () 7)\n")
    other = sources / "lib-1.el"
    other.write_text(header + "(defun b () (helper))\n")
    preload.write_text(header + "(defun p () (internal-get-closed-var 1))\n")
    a.write_text(header + "(defun a () (internal-get-closed-var 2))\n"
                 "(defmacro m (x) (internal-get-closed-var 3))\n")
    selection = b / "selected.sexp"
    original = selection.read_text()
    setter = r"\(setf\ lp-item\)"
    selection.write_text(original + f'({setter} "lp.el" ((2 . 2) nil nil))\n')
    assert plan['units'](b)[preload][-1] == ("lp.el", setter, False)
    selection.write_text(original)
    stage = b / "staged"
    compile_all = lambda: plan["compile_units"](b, stage, 2, os.environ)
    expect_error(compile_all)
    report = b / "preflight/errors.tsv"
    assert {r.split('\t')[2] for r in report.read_text().splitlines()} == {"a", "m", "p"}
    assert not stage.exists()
    pending = b / "strict.pending"
    pending.write_text("31_1_90-12345678")
    result = subprocess.run([root / "tools/lispect", "emacs", "retry", work, "2"],
                            capture_output=True)
    assert result.returncode and b"preflight failed" in result.stderr
    assert pending.exists() and not (work / "Lispect.app").exists()
    assert not stage.exists()
    pending.unlink()
    preload.write_text(header + "(defun p () 1)\n")
    a.write_text(header + "(defun a () 2)\n(defmacro m (x) (list (quote quote) x))\n")
    log = StringIO()
    with redirect_stdout(log):
        plan['check'](b, 2)
        plan['check'](b, 2)
    assert "Checked 2 units, reused 1" in log.getvalue()
    assert "Checked 0 units, reused 3" in log.getvalue()
    assert not report.read_bytes()
    helper.rename(b / "hidden.el")
    expect_error(compile_all)
    assert "lib-1.inline.el" in report.read_text()
    (b / "hidden.el").rename(helper)
    published = work / "Example.app/Contents/Frameworks/native-lisp"
    published.mkdir(parents=True)
    expect_error(lambda: plan["compile_units"](b, published, 2, os.environ))
    (b / "redirect").symlink_to(published)
    expect_error(lambda: plan["compile_units"](b, b / "redirect", 2, os.environ))
    assert not list(published.iterdir())
    # Never attempt to resume a completed app.
    result = subprocess.run([root / "tools/lispect", "emacs", "retry", work], capture_output=True)
    assert result.returncode and b"No pending" in result.stderr

    if len(sys.argv) > 1:
        # Use a real compiler, target ABI and three tiny units. Simulate
        # one failed linker invocation, then resume and check inode reuse.
        target = Path(sys.argv[1]).resolve()
        (b / "core").mkdir()
        (b / "core/bootstrap-emacs").symlink_to(target)
        (b / "lisp").symlink_to(target.parent.parent / "Resources/lisp")
        run = subprocess.run

        def fail_one(cmd, *args, **kwargs):
            if cmd[1] == "eln-library-batch" and cmd[3] == a:
                return subprocess.CompletedProcess(cmd, 1, "", "link failed")
            return run(cmd, *args, **kwargs)
        with patch("subprocess.run", fail_one):
            expect_error(compile_all)
        assert "link failed" in report.read_text()
        good = stage / "lispect/lib-1.eln"
        fixed = stage / "lispect/lib-0.eln"
        saved = good.stat().st_ino
        assert not fixed.exists()
        compile_all()
        assert fixed.is_file() and good.stat().st_ino == saved
        fixed_id = fixed.stat().st_ino
        helper.write_text("(defun helper () 8)\n")
        compile_all()
        assert good.stat().st_ino != saved and fixed.stat().st_ino == fixed_id
        good.write_bytes(b'broken')
        compile_all()
        assert good.stat().st_size > 6 and fixed.stat().st_ino == fixed_id
        assert not report.read_bytes()
    selection.write_text(original + f'({setter} "lp.el" ((2 . 2) nil nil))\n')
    preload.write_text(header + f"(defun p () 1)\n(defun {setter} (v x) (setcar x v))\n")
    plan['check'](b, 2)
    # The native loader has its own preload unit, separate from the
    # upstream inventory. Omitting a helper must fail before linking.
    (b / "site-load.el").write_text('(load "preloaded/lispect-runtime.eln")\n')
    (b / "library-loader.el").write_text("(defun lispect--fn (n) n)\n")
    runtime = b / "lispect-runtime.el"
    assert plan["units"](b)[runtime] == [("library-loader.el", "lispect--fn", False)]
    expect_error(compile_all)
    assert "lispect-runtime.el" in report.read_text()
    runtime.write_text(header + "(defun lispect--wrong () 0)\n")
    expect_error(compile_all)
    assert "definition order" in report.read_text()
    runtime.write_text(header + "(defun lispect--fn (n) n)\n")
    plan["check"](b, 2)
    assert not report.read_bytes()
print("Multi-error preflight, loader coverage, dependency invalidation and selective retry passed")
