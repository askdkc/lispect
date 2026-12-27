; Source groups from src/compiler/ir1tran-lambda.lisp and the local
; lambda calls emitted by DEF-IR1-TRANSLATOR in src/compiler/macros.lisp.
; Preserve the original translator's code, argument order and AUX data.
; SBCL 2.6.11. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
(lispect-inline-edges 'sb-c::ir1-convert-hairy-args
  '(sb-c::generate-optional-default-entry sb-c::ir1-convert-more))
(in-package "COMMON-LISP-USER")
(defun lispect-bind-lambda-call (call)
  ;; The forms emitted by MAKE-MACRO-LAMBDA bind fresh symbols to
  ;; FORM and *LEXENV*. LET* can then bind the AUX initializers in order.
  (let* ((expression (car call)) (params (second expression))
         (args (cdr call)) (n (length args)) (rest (nthcdr n params)))
    (assert (and (eq (first expression) 'lambda) (= n 2)
                 (every #'symbolp args) (every #'symbolp (subseq params 0 n))
                 (not (member (second args) (subseq params 0 n)))
                 (or (null rest) (eq (car rest) '&aux))))
    `(let* (,@(mapcar #'list (subseq params 0 n) args) ,@(cdr rest))
       ,@(cddr expression))))
(defun lispect-fold-translator (op name)
  (let* ((source (lispect-function-source name))
         (call (find-if (lambda (x) (and (consp x) (consp (car x))
                                        (eq (caar x) 'lambda))) (cddr source))))
    (assert (and call (eq (symbol-function name) (sb-int:info :function :ir1-convert op))))
    (lispect-compile-host-function name
      (subst (lispect-bind-lambda-call call) call source :test #'eq))
    (setf (sb-int:info :function :ir1-convert op) (symbol-function name))))
(in-package "SB-C")
(dolist (pair '((tagbody ir1-convert-tagbody) (let ir1-convert-let) (let* ir1-convert-let*)
                (if ir1-convert-if) (setq ir1-convert-setq) (block ir1-convert-block)
                (function ir1-convert-function) (progn ir1-convert-progn)))
  (cl-user::lispect-fold-translator (first pair) (second pair)))
