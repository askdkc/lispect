; Parse the upstream cross-compiler's quoted type arguments once, outside
; the deeply nested IR1 conversion of a literal. SBCL owns the cache and
; its invalidation (src/code/type.lisp BASIC-PARSE-TYPESPEC). Do not
; substitute a host TYPEP or rewrite the original SB-XC:TYPEP calls.
; SBCL 2.6.11, CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "SB-C")
(defun lispect-prepare-xc-types (form)
  (when (and (consp form) (not (eq (car form) 'quote)))
    (when (and (member (car form) '(sb-xc:typep cl:typep))
               (consp (third form)) (eq (car (third form)) 'quote)
               (consp (second (third form))))
      (let ((spec (second (third form))))
        (format *error-output* "~&XC-PARSE ~S~%" spec)
        (sb-kernel:specifier-type spec)))
    (loop for tail on form while (consp tail)
          do (lispect-prepare-xc-types (car tail)))))
(defun lispect-prepare-type-uses (name)
  (lispect-prepare-xc-types (cl-user::lispect-function-source name)))
; The two older literal sites are needed only before native frame returns.
(when (and (boundp 'cl-user::*lispect-legacy-host*)
           (symbol-value 'cl-user::*lispect-legacy-host*))
  (dolist (name '(dumpable-leaflike-p coalescible-object-p))
    (lispect-prepare-type-uses name)))
; src/compiler/vop-existsp.lisp
(lispect-prepare-type-uses '%vop-existsp)
