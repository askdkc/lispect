; SBCL 2.6.11 src/code/macroexpand.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun mx-default? ((x node)) bool
  (or (and (= (tag x) "sym") (= (ci-key x) "funcall"))
      (and (= (tag x) "builtin") (= (get x 0) "funcall"))))
(defun mx-environment ((v node)) node
  (if (= (tag v) "environment") (at v 0) (missing)))
(defun mx-valid-hook ((s node) (hook node)) node
  (let ((fn (if (dl-kind hook "symbolp") (sx-defined s hook) hook)))
    (if (sx-compiled? fn) fn (ci-wrong s "*macroexpand-hook*" hook "compiled-function"))))
(defun mx-expansion ((s node) (env node) (f node) (form node)) node
  (let* ((hook (ci-var s "*macroexpand-hook*"))
         (e (if (found env) (one "environment" env) (ci-nil))))
    (if (mx-default? hook) (ce-call s env f (two "args" form e))
      (ce-call s env (mx-valid-hook s hook) (add (two "args" f form) e)))))
(defun mx-compiler-expansion ((s node) (env node) (macro node) (form node)) node
  (if (mx-default? (ci-var s "*macroexpand-hook*")) (sh-expand s env macro form)
    (mx-expansion s env (if (= (tag macro) "macro-hook") (at macro 0) (one "expander" macro)) form)))
(defun mx-step ((s node) (env node) (form node) (internal bool)) node
  (let ((head0 (ci-car form)))
    (cond ((= (tag form) "sym")
           (let ((cell (ci-symbol-macro-cell s env (ci-key form))))
             (if (found cell)
               (two "values" (dl-primary (mx-expansion s env (one "constant-fn" (at cell 0)) form)) (ci-yes))
               (two "values" form (ci-nil)))))
          ((and (ci-pair form) (dl-kind head0 "symbolp") (not (and internal (sx-special? head0))))
           (let ((f (sh-macro s env head0)))
             (if (ci-null f) (two "values" form (ci-nil))
               (two "values" (dl-primary (mx-expansion s env f form)) (ci-yes)))))
          (else (two "values" form (ci-nil))))))
(defun mx-expand ((s node) (env node) (x node) (once bool) (internal bool)) node
  (let ((cur (dl-box x)) (expanded (ci-nil)) (done (missing)) (depth (iv-num 0)))
    (while (and (ci-ok s) (not (found done)))
      (let ((step (mx-step s env (at cur 0) internal)))
        (if (not (dl-truth (at step 1))) (set-tag! done "t")
          (progn
            (move depth (+ (pos depth) 1))
            (when (> (pos depth) 128) (ci-unsupported s "macro expansion depth") (progn0))
            (dl-store cur (at step 0))
            (set-tag! expanded "t") (when once (set-tag! done "t"))))))
    (two "values" (at cur 0) expanded)))
(defun sh-macroexpand-step ((s node) (env node) (form node)) node (mx-step s env form false))
(defun sh-macroexpand ((s node) (env node) (x node) (once bool)) node (mx-expand s env x once false))
(defun mx-locally-defined? ((env node) (key str)) bool
  (or (found (ci-local env (cat "f:" key))) (found (ci-local env (cat "m:" key)))))
(defun mx-name ((name node)) str (cat "define-compiler-macro:" (sx-name name)))
(defun mx-get ((s node) (env node) (name node)) node
  (let ((fn (ci-get (at s 21) (mx-name name))))
    (if (or (not (found fn)) (mx-locally-defined? env (sx-name name))) (ci-nil) fn)))
(defun mx-set ((s node) (env node) (name node) (value node)) node
  (cond ((not (ci-null env)) (ci-error s "error" "non-null compiler macro environment"))
        ((sx-special? name) (ci-error s "error" "compiler macro on special operator"))
        ((not (or (ci-null value) (cf-type s value (node "function"))))
         (ci-type-error s "compiler-macro-function"))
        (else
          (let ((hooks (ci-pack s (ci-var s "sb-int::*setf-compiler-macro-function-hook*"))))
            (each hooks (lambda ((f node)) unit
              (when (ci-ok s) (ce-call s (missing) f (two "args" name value)) (progn0))))
            (when (ci-ok s)
              (ci-put (at s 21) (mx-name name) (if (ci-null value) (missing) value)) (progn0))
            value))))
(defun mx-call ((s node) (op str) (n i64) (x node) (y node) (z node)) node
  (let* ((setter (= op "setf:compiler-macro-function")) (name (if setter y x))
         (lex (if setter z y)) (required (if setter 2 1)))
    (cond ((or (< n required) (> n (+ 1 required))) (ci-bad s op))
          ((not (or (ci-null lex) (= (tag lex) "environment"))) (ci-type-error s op))
          ((or setter (= op "compiler-macro-function"))
           (cond ((not (or (dl-kind name "symbolp") (se-simple-writer? name))) (ci-type-error s op))
                 (setter (mx-set s lex name x))
                 (else (mx-get s (mx-environment lex) name))))
          (else (mx-expand s (mx-environment y) x
                  (or (= op "macroexpand-1") (= op "sb-int::%macroexpand-1"))
                  (begins op "sb-int::%"))))))
(defun mx-install ((s node)) unit
  (let ((pkg (ci-package s "sb-int")) (key "sb-int::*setf-compiler-macro-function-hook*"))
    (ci-export-name pkg "*setf-compiler-macro-function-hook*")
    (ci-export-name (ci-package s "sb-kernel") "valid-macroexpand-hook")
    (cf-register s "valid-hook" "sb-kernel::valid-macroexpand-hook")
    (ci-export-name pkg "%macroexpand") (ci-export-name pkg "%macroexpand-1")
    (ci-put (at s 12) key (ci-yes)) (ci-global s key (ci-nil))
    (ci-put (at s 1) "setf:compiler-macro-function" (one "builtin" (node "setf:compiler-macro-function")))
    (cf-register s "macroexpand" "macroexpand macroexpand-1 sb-int::%macroexpand sb-int::%macroexpand-1
       compiler-macro-function setf:compiler-macro-function")))
