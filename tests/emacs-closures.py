"""Compare captured library closures with the original Emacs bytecode."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
compiler, emacs = (Path(s).resolve() for s in sys.argv[1:])
source = """;;; -*- lexical-binding: t; -*-
(defun lp-factory (n)
  (list (lambda () n)
        (lambda (x) (setq n (+ n x)))
        (lambda (x) (lambda () (+ x n)))))
(defun lp-shadow (x)
  (let ((f (lambda () x)))
    (let ((x (1+ x))) (list f (lambda () x)))))
(defun lp-clean (body cleanup n)
  (let ((v (1+ n)))
    (unwind-protect (funcall body v)
      (funcall cleanup v))))
(defun lp-add (n)
  (lambda (x &optional y &rest more) (list (+ n x) y more)))
(defun lp-same (a b) (eq a b))
(defun lp-plain () (lambda (x) (1+ x)))
(defvar lp-invocations 0)
(defun lp-computed (arg)
  (interactive (let ((n (prefix-numeric-value current-prefix-arg)))
                 (setq lp-invocations (1+ lp-invocations))
                 (list (+ n (point)))) text-mode)
  arg)
(defun lp-constants () (list -3.75 -2.5e-10 1.2e+27 '(a . b) [nil t (1 . 2) [3 4]]))
(defmacro lp-define-rest ()
  (let ((x (make-symbol "arg")) (more (make-symbol "arg")) (y (make-symbol "arg")))
    `(defun lp-rest (,x &rest ,more)
       (lambda (,y) (list ,x ,more ,y '(&optional 7bit | ^ $2))))))
(lp-define-rest)
(defmacro lp-tag-body (value)
  (let ((a (make-symbol "done")) (b (make-symbol "done")))
    `(catch ',a (catch ',b (garbage-collect) (throw ',a ,value)) 'wrong)))
(defun lp-tagged (value) (lp-tag-body value))
(defun lp-bytes () "\\377\\200X")
(defun lp-scoped (lp-index)
  (list lp-index
        (with-suppressed-warnings ((lexical lp-index lp-next))
          (defvar lp-index)
          (defvar lp-next)
          (let* ((lp-index (1+ lp-index)) (lp-next (1+ lp-index)))
            (garbage-collect)
            (list lp-index (symbol-value 'lp-index) (symbol-value 'lp-next))))
        lp-index (boundp 'lp-index)))
(defun lp-wide (a b c d e f g h)
  (lambda (i &optional j) (list a b c d e f g h i j)))
(defun lp-shared (x)
  (lambda (next)
    (catch 'out
      (garbage-collect)
      (if next (throw 'out (setq x next)) x))))
"""
exercise = """(let* ((a (lp-factory 12)) (b (lp-factory 71))
       (nested (funcall (nth 2 a) 7)) (shadow (lp-shadow 27))
       (wide (lp-wide 1 2 3 4 5 6 7 8))
       (adder (lp-add 5)) (shared (lp-shared 'first)) (cleaned nil)
       (cleanup (lambda (x) (push x cleaned))))
  (garbage-collect)
  (let ((a (position-symbol 'pred 1)) (b (position-symbol 'pred 2))
        (c (position-symbol 'app 1)))
    (dolist (symbols-with-pos-enabled '(nil t nil))
      (dolist (x (list a b c 'pred 'app 1 2 nil [1] "foo"))
        (dolist (y (list a b c 'pred 'app 1 2 nil [1] "foo"))
          (unless (eq (lp-same x y) (funcall (symbol-function 'eq) x y))
            (error "Position-bearing symbol identity changed"))))))
  (let ((result (list (funcall (car a)) (funcall (cadr a) 3) (funcall (car b))
                      (funcall nested) (funcall (car a)) (mapcar #'funcall shadow)
                      (funcall adder 4) (funcall adder 4 5 6 7)
                      (funcall (lp-plain) 9)
                      (funcall wide 9) (funcall wide 9 10)
                      (condition-case err (funcall wide 9 10 11)
                        (wrong-number-of-arguments (car err)))
                      (funcall shared nil) (funcall shared 'second) (funcall shared nil)
                      (lp-clean #'1+ cleanup 4)
                      (catch 'escape (lp-clean (lambda (_) (throw 'escape 'done)) cleanup 6))
                      (condition-case err (lp-clean (lambda (_) (error "stop")) cleanup 8)
                        (error (car err))))))
    (garbage-collect)
    (let ((current-prefix-arg 17) (command-history nil))
      (prin1 (list result cleaned (funcall nested) (lp-constants)
                   (let ((print-gensym t)) (prin1-to-string (macroexpand-1 '(lp-define-rest))))
                   (lp-scoped 13) (lp-tagged 'outer) (string-to-list (lp-bytes)) (multibyte-string-p (lp-bytes))
                   (funcall (lp-rest 5 6 7) 8) (funcall (lp-rest 9) 10)
                   (lp-computed 2) lp-invocations
                   (command-modes 'lp-computed)
                   (call-interactively 'lp-computed t)
                   lp-invocations command-history)))))"""
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    env = dict(os.environ, HOME=tmp, LISPECT_TREE=tmp, LISPECT_SITES=str(work / "sites.tsv"))
    original = work / "fixture.el"
    original.write_text(source)
    cmd = [emacs, "-Q", "--batch", "--eval", "(setq native-comp-jit-compilation nil)"]
    subprocess.run([*cmd, "-l", root / "emacs/library-capture.el", "-f", "batch-byte-compile",
                    original], env=env, cwd=tmp, check=True)
    rows = [s.split("\t", 6) for s in (work / "sites.tsv").read_text().splitlines()]
    assert [r[1] for r in rows] == [
        'lp-factory', 'lp-shadow', 'lp-clean', 'lp-add', 'lp-same', 'lp-plain',
        'lp-computed', 'lp-constants', 'lp-define-rest', 'lp-rest', 'lp-tag-body', 'lp-tagged', 'lp-bytes', 'lp-scoped', 'lp-wide', 'lp-shared']
    forms = work / "converted.el"
    forms.write_text(";;; -*- lexical-binding: t; -*-\n" + "".join(r[-1] + "\n" for r in rows))
    assert "internal-get-closed-var" in forms.read_text() and ":fun-body" in forms.read_text()
    assert ":lispect-dlet*" in forms.read_text()
    assert ":lispect-catch-tag" in forms.read_text() and "#:done" not in forms.read_text()
    target = work / "converted.eln"
    compile_cmd = [compiler, "eln-library", forms, target, "--emacs=" + str(emacs)]
    subprocess.run(compile_cmd, cwd=tmp, env=env, check=True)
    expected = subprocess.check_output([*cmd, "-l", original.with_suffix('.elc'), "--eval",
                                        exercise], env=env, cwd=tmp)
    load = """(defvar lp-invocations 0) (let ((lispect--loading (list 1)))
      (load (expand-file-name "converted.eln") nil t t)
      (when (fboundp 'lp-define-rest) (error "Macro installed before defalias"))
      (let ((functions (reverse (cdr lispect--loading))))
        (dolist (sym '(lp-factory lp-shadow lp-clean lp-add lp-same lp-plain lp-computed lp-constants lp-define-rest lp-rest lp-tag-body lp-tagged lp-bytes lp-scoped lp-wide lp-shared))
          (let ((fn (pop functions)))
            (unless (subr-native-elisp-p fn) (error "Expected native code"))
            (defalias sym (if (memq sym '(lp-define-rest lp-tag-body)) (cons 'macro fn) fn))))))
    """
    # A noncapturing lambda can be returned directly as a native subr.
    load = "(progn " + load + '(unless (subr-native-elisp-p (lp-plain)) (error "Not native")))'

    load = """(progn """ + load + """
      (let ((argfn (cadr (cadr (interactive-form 'lp-computed)))))
        (unless (and (subr-native-elisp-p argfn) (zerop lp-invocations))
          (error "Interactive argument code is not a lazy native function"))))"""
    actual = subprocess.check_output([*cmd, "--eval", load, "--eval", exercise], env=env, cwd=tmp)
    assert expected == actual, (expected, actual)
    # A dump-only private helper is neither a global definition nor an
    # on-demand library slot. Check operand evaluation and lexical scope.
    helper = work / "inline.el"
    helper.write_text("(defun lp-helper (a &optional b) (list a b))\n")
    forms.write_text(";;; -*- lexical-binding: t; -*-\n"
                     "(defun lp-probe (a) (lp-helper (setq a (1+ a)) a))\n")
    preload = [compiler, "eln-preload", forms, work / "preload.eln",
               "--emacs=" + str(emacs), "--inline=" + str(helper)]
    subprocess.run(preload, cwd=tmp, env=env, check=True)
    probe = """(let ((lispect--loading (list -999)))
      (load (expand-file-name "preload.eln") nil t t)
      (garbage-collect)
      (prin1 (list (lp-probe 10) (fboundp 'lp-helper) (cdr lispect--loading))))"""
    assert subprocess.check_output([*cmd, "--eval", probe], env=env, cwd=tmp) == b"((11 11) nil nil)"
    helper.write_text("(defun lp-helper (a b) (lp-helper b a))\n")
    result = subprocess.run(preload, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"recursive preload inline" in result.stderr, result
    for bad in ['(internal-get-closed-var 0)',
                '(internal-make-closure (arg) (x) nil (internal-get-closed-var 1))',
                '(internal-make-closure nil (x) nil (internal-get-closed-var -1))',
                '(internal-make-closure nil (x) nil (internal-get-closed-var "0"))']:
        forms.write_text(f";;; -*- lexical-binding: t; -*-\n(defun bad (x) {bad})\n")
        result = subprocess.run(compile_cmd, cwd=tmp, env=env, capture_output=True)
        assert result.returncode > 0 and b"closure-index" in result.stderr, result
    # A symbol beginning with a negative integer must not be silently
    # returned as literal data just because it also contains an 'e'.
    forms.write_text(";;; -*- lexical-binding: t; -*-\n(defun bad () -1example)\n")
    result = subprocess.run(compile_cmd, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"numeric-literal" in result.stderr, result
    # Lispect limits the capture vector to 128 entries.
    too_many = " ".join(["x"] * 129)
    forms.write_text(f";;; -*- lexical-binding: t; -*-\n"
                     f"(defun bad (x) (internal-make-closure nil ({too_many}) nil nil))\n")
    result = subprocess.run(compile_cmd, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"closure-layout" in result.stderr, result
    print("Shared closure cells, nesting, cleanup, GC and invalid indices passed")

    # comp--final prints its context, including generated counters, into
    # a child process's input. A native address cannot cross this boundary.
    save = """(progn
      (require 'comp)
      (unless (subr-native-elisp-p (symbol-function 'comp--gen-counter))
        (error "Counter factory was not compiled"))
      (let ((next (comp--gen-counter)) (print-circle t) (print-escape-newlines t)
            (print-length nil) (print-level nil) (coding-system-for-write 'utf-8-emacs-unix))
        (unless (= 0 (funcall next)) (error "Bad initial counter"))
        (with-temp-file "counter.sexp" (prin1 next (current-buffer)))))"""
    restore = """(let ((next (with-temp-buffer
                           (let ((coding-system-for-read 'utf-8-emacs-unix))
                             (insert-file-contents "counter.sexp"))
                           (read (current-buffer)))))
      (garbage-collect)
      (prin1 (list (funcall next) (funcall next))))"""
    subprocess.run([*cmd, "--eval", save], cwd=tmp, env=env, check=True)
    assert b"#<subr " not in (work / 'counter.sexp').read_bytes()
    assert subprocess.check_output([*cmd, "--eval", restore], cwd=tmp, env=env) == b"(1 2)"
print("Native counter state restored in a fresh Emacs process")
