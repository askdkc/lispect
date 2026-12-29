"""Compare captured library closures with the original Emacs bytecode."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("compiler", type=Path)
parser.add_argument("emacs", type=Path)
parser.add_argument("--hooks", type=Path, default=root / "emacs")
parser.add_argument("--source-loader", action="store_true")
args = parser.parse_args()
compiler, emacs, hooks_dir = args.compiler.resolve(), args.emacs.resolve(), args.hooks.resolve()
# Test the development loader explicitly only when the dump predates it.
runtime = ['-l', hooks_dir / 'library-loader.el'] if args.source_loader else []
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
(defun lp-constants () (list #&8")" (isnan 0.0e+NaN) -3.75 -2.5e-10 1.2e+27 '(a . b) [nil t (1 . 2) [3 4]]))
(defmacro lp-define-rest ()
  (let ((x (make-symbol "arg")) (more (make-symbol "arg")) (y (make-symbol "arg")))
    `(defun lp-rest (,x &rest ,more)
       (lambda (,y) (list ,x ,more ,y '(&optional 7bit | ^ $2))))))
(lp-define-rest)
(defmacro lp-tag-body (value)
  (let ((a (make-symbol "done")) (b (make-symbol "done")))
    `(let ((result
            (catch ',a
              (catch ',b
                (let ((fn (lambda () (garbage-collect) (throw ',a ',a))))
                  (funcall fn)))
              'wrong)))
       (list (eq result ',a) (eq result ',b) (symbol-name result)
             (eq result (intern-soft (symbol-name result))) ,value))))
(defun lp-tagged (value) (lp-tag-body value))
(defun \\(setf\\ lp-item\\) (v x) (setcar x v))
(defun lp-escaped (x)
  (\\(setf\\ lp-item\\) '(\\. … \\[ byte\\[\\] \\, \\?) x)
  (list (car x) #("abc" 0 1 (face bold) 1 3 (invisible t))
        '(#("y" 0 1 (font-lock-face font-lock-warning-face)))))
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
(defun lp-mixed (lp-key)
  (list
   (let ((_ nil))
     (defvar lp-key)
     (let ((lp-key (1+ lp-key)) (saved lp-key))
       (list lp-key saved (symbol-value 'lp-key) (boundp 'saved))))
   (let ((lp-key (+ lp-key 2))) (list lp-key (boundp 'lp-key)))
   lp-key))
(defun lp-init (value)
  (defvar lp-cached (progn (setq value (1+ value)) value) "Captured value.")
  (list value lp-cached))
(defmacro lp-trap-form (expr)
  (let ((err (make-symbol "err")))
    `(condition-case ,err ,expr (error (list err (car ,err))))))
(defun lp-trap (err)
  (lp-trap-form (let ((_ nil))
                  (defvar lp-local)
                  (let* ((lp-local err) (x (symbol-value 'lp-local)))
                    (garbage-collect)
                    (if x (error "test") 99)))))
(defun lp-clauses (kind)
  (let ((counter 0))
    (condition-case info
        (progn
          (setq counter (1+ counter))
          (cond ((eq kind 'match) (signal 'wrong-type-argument '(integerp bad)))
                ((eq kind 'other) (error "other"))
                ((eq kind 'handler-error) (signal 'file-error '("file")))
                ((eq kind 'exit) (throw 'lp-exit 7))
                (t 42)))
      ((wrong-type-argument args-out-of-range)
       (garbage-collect) (list 'first counter (car info)))
      (file-error (error "should escape"))
      (:success (if (eq kind 'success-error) (error "success") (list info counter)))
      (error (list 'fallback counter (car info))))))
(defun lp-commands (x)
  (list (lambda (y) (interactive "p") (list (+ x y) (called-interactively-p 'any)))
        (lambda () (interactive) x)
        (lambda (y) (interactive "p") (1+ y))))
(require 'cl-lib)
(cl-deftype lp-minute () '(integer 0 59))
(defun lp-validate (n)
  (when (featurep 'xemacs) (make-local-hook 'lp-hook))
  (let ((i 0))
    (list (cl-typep (progn (setq i (1+ i)) n) 'lp-minute) i)))
(defun lp-doc-instance (x)
  (lambda (y &optional z)
    (:documentation (format "Instance %s." x))
    (interactive "p")
    (list x y z (called-interactively-p 'any))))
(defun lp-partial (fun &rest args)
  (lambda (&rest args2) (apply fun (append args args2))))
(eval-and-compile (require 'kmacro))
(defun lp-counter (start)
  (oclosure-lambda (kmacro (keys [65]) (counter start) (format "%02d")) (n)
    (setq counter (+ counter n))))
(defun lp-documented ()
  (lambda (arg) "Return twice ARG." (interactive "p") (* 2 arg)))
(defun lp-prompts (x)
  (list (lambda (y)
          (interactive (progn (garbage-collect)
                              (setq lp-invocations (1+ lp-invocations))
                              (list (prefix-numeric-value current-prefix-arg))))
          (list x y (called-interactively-p 'any)))
        (lambda (y) (interactive (list (point))) (1+ y))))
(defun lp-grid! (item@cell)
  (let ((.count 2)) (list .count item@cell 5x5-test-value 2C-test-value 1.25e-3)))
(defvar lp-\\#$ 9)
(defun lp-reuse (v)
  (let* ((12-hours v) (L₁ (1+ v)) (a′₂ (+ L₁ v))
         (\\;-pos 3) (lp-\\#$ 4) (saved nil))
    (setq lp-\\#$ (1+ lp-\\#$))
    (condition-case nil (error "one") (error (setq saved (lambda () a′₂))))
    (condition-case nil (error "two") (error (setq \\;-pos (1+ \\;-pos))))
    (garbage-collect)
    (list 12-hours L₁ (funcall saved) \\;-pos (symbol-value 'lp-\\#$)
          (cond ((zerop v) (funcall (lambda () (+ 1 L₁))))
                (t (funcall (lambda () (+ 2 a′₂))))))))
(defun lp-pair ()
  (eval-when-compile
    (cons (lambda (x) (aref x 0))
          (lambda (v x) (aset x 0 v)))))
(defun lp-ten (a b c d e f g h i &optional j)
  (setq lp-invocations (1+ lp-invocations))
  (list a b c d e f g h i j))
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
                      (mapcar #'func-arity (list (car a) (cadr a) nested wide adder))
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
                   (mapcar (lambda (fn)
                             (list (commandp fn) (interactive-form fn) (call-interactively fn)))
                           (lp-commands 6))
                   (funcall (car (lp-commands 19)) 8)
                   (mapcar #'lp-validate '(-1 0 25 59 60 nil "0"))
                   (let ((first (lp-doc-instance 9)) (next (lp-doc-instance 14)))
                     (garbage-collect)
                     (list (documentation first t) (documentation next t)
                           (func-arity first) (call-interactively first) (funcall next 2 3)))
                   (let ((f (lp-counter 6)))
                     (setf (kmacro--counter f) 12)
                     (garbage-collect)
                     (let ((copy (oclosure--copy f '(nil t nil) [66] 20 "%d")))
                       (list (oclosure-type f) (kmacro--keys f) (funcall f 4) (kmacro--counter f)
                             (funcall copy 3) (kmacro--counter copy) (kmacro--counter f))))
                   (funcall (apply-partially #'+ 41) 1)
                   (let ((cmd (lp-documented)))
                     (list (documentation cmd t) (interactive-form cmd) (call-interactively cmd)))
                   (let ((commands (lp-prompts 42)))
                     (list lp-invocations (funcall (car commands) 3) lp-invocations
                           (mapcar #'call-interactively commands) lp-invocations))
                   (lp-clauses 'match) (lp-clauses 'other) (lp-clauses 'ok)
                   (catch 'lp-exit (lp-clauses 'exit))
                   (condition-case e (lp-clauses 'handler-error) (error (cdr e)))
                   (condition-case e (lp-clauses 'success-error) (error (cdr e)))
                   (progn (set '5x5-test-value 29) (set '2C-test-value 7) (lp-grid! 4))
                   (lp-mixed 5) (lp-init 8) (lp-init 21) (lp-trap 'outer)
                   (lp-trap nil) (boundp 'lp-local)
                   (lp-scoped 13) (lp-tagged 'outer) (lp-escaped (list nil)) (string-to-list (lp-bytes)) (multibyte-string-p (lp-bytes))
                   (funcall (lp-rest 5 6 7) 8) (funcall (lp-rest 9) 10)
                   (lp-reuse 0) (lp-reuse 7) (symbol-value 'lp-\\#$)
                   (let ((pair (lp-pair)) (x (vector 2)))
                     (list (funcall (car pair) x) (funcall (cdr pair) 18 x)
                           (progn (garbage-collect) (funcall (car pair) x))
                           (eq pair (lp-pair))))
                   (func-arity 'lp-ten) (func-arity (symbol-function 'lp-ten))
                   (lp-ten 1 2 3 4 5 6 7 8 9)
                   (apply #'lp-ten (number-sequence 1 10))
                   (eval '(lp-ten 1 2 3 4 5 6 7 8 9))
                   (condition-case e (funcall (symbol-function 'lp-ten) 1 2 3 4 5 6 7 8)
                     (wrong-number-of-arguments (list (car e) (nth 2 e))))
                   (condition-case e (apply #'lp-ten (number-sequence 1 11))
                     (wrong-number-of-arguments (list (car e) (nth 2 e))))
                   lp-invocations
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
    subprocess.run([*cmd, "-l", hooks_dir / "library-capture.el", "-f", "batch-byte-compile",
                    original], env=env, cwd=tmp, check=True)
    rows = [s.split("\t", 6) for s in (work / "sites.tsv").read_text().splitlines()]
    assert [r[1] for r in rows] == [
        'lp-factory', 'lp-shadow', 'lp-clean', 'lp-add', 'lp-same', 'lp-plain',
        'lp-computed', 'lp-constants', 'lp-define-rest', 'lp-rest', 'lp-tag-body', 'lp-tagged', r'\(setf\ lp-item\)', 'lp-escaped', 'lp-bytes', 'lp-scoped',
        'lp-mixed', 'lp-init', 'lp-trap-form', 'lp-trap', 'lp-clauses', 'lp-commands', 'lp-validate', 'lp-doc-instance', 'lp-partial', 'lp-counter', 'lp-documented', 'lp-prompts', 'lp-grid!', 'lp-reuse', 'lp-pair', 'lp-ten', 'lp-wide', 'lp-shared']
    forms = work / "converted.el"
    forms.write_text(";;; -*- lexical-binding: t; -*-\n" + "".join(r[-1] + "\n" for r in rows))
    assert "internal-get-closed-var" in forms.read_text() and ":fun-body" in forms.read_text()
    assert ":lispect-dynamic" in forms.read_text()
    assert ":lispect-function-pair" in forms.read_text()
    assert ":lispect-catch-tag" in forms.read_text() and "#:done" not in forms.read_text()
    target = work / "converted.eln"
    compile_cmd = [compiler, "eln-library", forms, target, "--emacs=" + str(emacs)]
    subprocess.run(compile_cmd, cwd=tmp, env=env, check=True)
    expected = subprocess.check_output([*cmd, "-l", original.with_suffix('.elc'), "--eval",
                                        exercise], env=env, cwd=tmp)
    load = """(require 'kmacro) (defvar lp-\\#$ 9) (defvar lp-invocations 0) (let ((lispect--loading (list 1)))
      (load (expand-file-name "converted.eln") nil t t)
      (when (fboundp 'lp-define-rest) (error "Macro installed before defalias"))
      (let ((functions (reverse (cdr lispect--loading))))
        (dolist (sym '(lp-factory lp-shadow lp-clean lp-add lp-same lp-plain lp-computed lp-constants lp-define-rest lp-rest lp-tag-body lp-tagged \\(setf\\ lp-item\\) lp-escaped lp-bytes lp-scoped lp-mixed lp-init lp-trap-form lp-trap lp-clauses lp-commands lp-validate lp-doc-instance lp-partial lp-counter lp-documented lp-prompts lp-grid! lp-reuse lp-pair lp-ten lp-wide lp-shared))
          (let ((fn (pop functions)))
            (unless (subr-native-elisp-p fn) (error "Expected native code"))
            (defalias sym (if (memq sym '(lp-define-rest lp-tag-body lp-trap-form)) (cons 'macro fn) fn))))))
    """
    # A noncapturing lambda can be returned directly as a native subr.
    load = "(progn " + load + '(unless (subr-native-elisp-p (lp-plain)) (error "Not native")))'

    load = """(progn """ + load + """
      (defalias 'apply-partially (symbol-function 'lp-partial))
      (unless (and (subr-native-elisp-p (car (lp-pair))) (subr-native-elisp-p (cdr (lp-pair))))
        (error "Expected native getter and setter"))
      (let ((argfn (cadr (cadr (interactive-form 'lp-computed)))))
        (unless (and (subr-native-elisp-p argfn) (zerop lp-invocations))
          (error "Interactive argument code is not a lazy native function"))))"""
    actual = subprocess.check_output([*cmd, *runtime, "--eval", load, "--eval", exercise],
                                     env=env, cwd=tmp)
    assert expected == actual, (expected, actual)
    if not runtime:
        # The same transcript must be produced even when every attempt
        # to evaluate the command forwarding form raises an error.
        reject = """(fset 'lispect--invoke-command
                           (lambda (&rest _) (error "Command unexpectedly interpreted")))"""
        direct = subprocess.check_output([*cmd, "--eval", load, "--eval", reject,
                                          "--eval", exercise], env=env, cwd=tmp)
        assert direct == expected, (expected, direct)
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
    forms.write_text(";;; -*- lexical-binding: t; -*-\n(defun bad (x) "
                     "(:lispect-function-pair 0 (function car) "
                     "(internal-make-closure nil (x) nil (internal-get-closed-var 0))))\n")
    result = subprocess.run(compile_cmd, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"literal-accessor" in result.stderr, result
    # A symbol beginning with a negative integer must not be silently
    # returned as literal data just because it also contains an 'e'.
    forms.write_text(";;; -*- lexical-binding: t; -*-\n(defun bad () -1example)\n")
    result = subprocess.run(compile_cmd, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"numeric-literal" in result.stderr, result
    # A long sequence can reclaim discarded values. A parallel let must
    # keep every initializer live and still respect the 32 KiB frame cap.
    check = [compiler, "check-library", forms]
    forms.write_text(";;; -*- lexical-binding: t; -*-\n(defun many (n) "
                     + "(setq n (1+ n)) " * 4200 + "n)\n")
    subprocess.run(check, cwd=tmp, env=env, check=True)
    forms.write_text(";;; -*- lexical-binding: t; -*-\n(defun live () (let ("
                     + " ".join(f"(v{i} 0)" for i in range(4096)) + ") v0))\n")
    result = subprocess.run(check, cwd=tmp, env=env, capture_output=True)
    assert result.returncode > 0 and b"frame-size" in result.stdout, result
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
    subprocess.run([*cmd, *runtime, "--eval", save], cwd=tmp, env=env, check=True)
    assert b"#<subr " not in (work / 'counter.sexp').read_bytes()
    if not runtime:
        restore = """(progn
          (fset 'lispect--invoke-native (lambda (&rest _) (error "Interpreted cold call")))
          (fset 'lispect--invoke-command (lambda (&rest _) (error "Interpreted cold command")))
          """ + restore + ")"
    assert subprocess.check_output([*cmd, *runtime, "--eval", restore], cwd=tmp, env=env) == b"(1 2)"
print("Native counter state restored in a fresh Emacs process")
