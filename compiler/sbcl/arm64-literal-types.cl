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

; SBCL 2.6.11 src/code/cross-type.lisp. See COPYING and CREDITS.
; Source-level specialization of literal SB-XC:TYPEP. These host
; representations agree with cross-type.lisp for the listed CL types.
; Ask the active SBCL type system for inclusion or disjointness. Keep
; the original predicate as the default, including uncertainty errors.
; Character conversion is target-specific, so retain its original path.
(in-package "COMMON-LISP-USER")
(defun lispect-xc-branches (operand spec)
  (let (branches)
    (dolist (pair '((cons consp) (symbol symbolp) (integer integerp)))
      (let ((test (list (second pair) operand)))
        (multiple-value-bind (yes sure) (sb-xc:subtypep (first pair) spec)
          (cond ((and yes sure) (push (list test t) branches))
                (t (multiple-value-bind (no known)
                       (sb-xc:subtypep (first pair) (list 'not spec))
                     (when (and no known) (push (list test nil) branches))))))))
    (nreverse branches)))
(defun lispect-specialize-xc-leaf (name)
  (let ((src (lispect-function-source name)) (count 0))
    (labels ((rewrite (form)
               (cond
                 ((atom form) form)
                 ((eq (first form) 'quote) form)
                 ((and (eq (first form) 'sb-xc:typep) (= (length form) 3)
                       (symbolp (second form))
                       (consp (third form)) (eq (first (third form)) 'quote)
                       (consp (second (third form))) (eq (first (second (third form))) 'or))
                  (let* ((value (gensym))
                         (tests (lispect-xc-branches value (second (third form)))))
                    (if tests
                        (progn
                          (incf count)
                          `(let ((,value ,(second form)))
                             (cond ,@tests (t (sb-xc:typep ,value ,(third form))))))
                        form)))
                 (t (cons (rewrite (car form)) (rewrite (cdr form)))))))
      (let ((code (rewrite src)))
        (when (plusp count) (lispect-compile-host-function name code))
        count))))
(dolist (name '(sb-c::dumpable-leaflike-p sb-c::coalescible-object-p))
  (lispect-specialize-xc-leaf name))
