; The checkpoint loaded src/code/loop.lisp at host ordinal 205.
; Use its cross-compiler macro functions, not a second LOOP parser.
; These LOOPs are closed with respect to lexical macro bindings.
; Use the host baseline policy (src/compiler/node.lisp %COERCE-TO-POLICY).
; Lispect's host environment object is not an SB-C:LEXENV.
; MIT and Symbolics notices and permissions are preserved in COPYING.
(in-package "COMMON-LISP-USER")
(dolist (name '(sb-loop::with-loop-list-collection-head
                sb-loop::loop-collect-rplacd sb-loop::loop-desetq
                sb-loop::loop-collect-answer))
  (unless (macro-function name)
    (let ((fn (sb-int:info :function :macro-function name)))
      (assert fn)
      (setf (macro-function name)
            (lambda (form env)
              (declare (ignore env))
              (funcall fn form nil))))))
; Same host implementation as src/code/stubs.lisp.
(unless (fboundp 'sb-kernel:unaligned-dx-cons)
  (setf (fdefinition 'sb-kernel:unaligned-dx-cons) #'list))

(defun lispect-host-loop-form (form)
  (cond ((atom form) form)
        ((eq (car form) 'quote) form)
        ((and (eq (car form) 'loop) (member 'and (cdr form)))
         (sb-loop::loop-standard-expansion (cdr form) nil sb-loop::*loop-ansi-universe*))
        (t (cons (lispect-host-loop-form (car form))
                 (lispect-host-loop-form (cdr form))))))
(defun lispect-refresh-loops (name)
  (let ((source (lispect-function-source name)))
    (lispect-compile-host-function name (lispect-host-loop-form source))))
; Conditional clauses with AND in the host dependency order.
; src/code/type.lisp and src/compiler/{combination-match,callable-args,
; locall,srctran,pack-iterative}.lisp, including AND on a separate line.
(dolist (name '(sb-kernel::numeric-union-remove-integers
                sb-c::combination-match-transform
                sb-c::callable-dependant-lvars
                sb-c::make-xep-lambda-expression
                sb-c::or-eq-to-jump-table
                sb-regalloc::reset-interference-graph-without-vertex))
  (lispect-refresh-loops name))
