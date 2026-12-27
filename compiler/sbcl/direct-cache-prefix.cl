; SBCL src/code/early-extensions.lisp DEFUN-CACHED / !DEFINE-HASH-CACHE.
; Preserve the loaded vectors. Restore the compile-time definition only
; from the expansion of the original declaration in its original package.
(in-package "COMMON-LISP-USER")
(defmacro lispect-restore-cache (definition)
  (let* ((outer (macroexpand-1 definition))
         (inner (macroexpand-1 (second outer)))
         (metadata (second inner)))
    (assert (and (eq (car outer) 'progn)
                 (eq (car inner) 'progn)
                 (eq (car metadata) 'eval-when)
                 (member :compile-toplevel (second metadata))
                 (member :execute (second metadata))
                 (not (member :load-toplevel (second metadata)))))
    metadata))
