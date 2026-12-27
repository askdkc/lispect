; Saved host code used dynamic symbol matching for RETURN. The callback
; in src/compiler/ir1opt.lisp CONSTANT-FOLD-CALL must leave its lexical
; BLOCK even when MAP-REFS traverses an inner loop. Give the explicit
; NIL blocks distinct names at this call site, preserving loop exits.
; Fresh native components use CE-BLOCK-SCOPE for this directly.
(in-package "COMMON-LISP-USER")
(defun lispect-label-list (xs tag)
  (if (consp xs)
      (cons (lispect-label-block (car xs) tag)
            (lispect-label-list (cdr xs) tag))
      xs))
(defun lispect-label-block (form tag)
  (cond ((atom form) form)
        ((member (car form) '(quote sb-int::quasiquote loop do do* prog prog* dolist dotimes)) form)
        ((and (eq (car form) 'block) (null (second form)))
         (let ((label (gensym "EXIT")))
           (list* 'block label (lispect-label-list (cddr form) label))))
        ((and tag (eq (car form) 'return))
         (list* 'return-from tag (lispect-label-list (cdr form) tag)))
        ((and tag (eq (car form) 'return-from) (null (second form)))
         (list* 'return-from tag (lispect-label-list (cddr form) tag)))
        (t (lispect-label-list form tag))))
(defun lispect-refresh-lexical-blocks (name)
  (let* ((*package* (symbol-package name))
         (form (lispect-function-source name)))
    (lispect-compile-host-function name (lispect-label-block form nil))))
(lispect-refresh-lexical-blocks 'sb-c::constant-fold-call)
