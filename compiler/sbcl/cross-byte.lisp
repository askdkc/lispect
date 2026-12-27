; SBCL 2.6.11 src/code/cross-byte.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; The host cross-byte is a cons, independent of the target BYTE ABI.
(defun xb-count ((op str)) i64
  (cond ((ci-has " byte-size byte-position uncross-byte " op) 1)
        ((ci-has " dpb deposit-field " op) 3) (else 2)))
(defun xb-uncross ((s node) (spec node)) node
  (sp-byte-op s "byte" (two "args" (ci-car spec) (ci-cdr spec))))
(defun xb-call ((s node) (op str) (args node)) node
  (if (/= (size args) (xb-count op)) (ci-bad s op)
    (let ((x (at args 0)))
      (cond ((= op "byte") (dl-pair x (at args 1)))
            ((and (= (size args) 1) (not (or (ci-pair x) (ci-null x)))) (ci-type-error s op))
            ((= op "byte-size") (ci-car x))
            ((= op "byte-position") (ci-cdr x))
            ((= op "uncross-byte") (xb-uncross s x))
            (else
              (let* ((write (= (size args) 3)) (spec (xb-uncross s (if write (at args 1) x))))
                (if (not (ci-ok s)) (ci-nil)
                  (sp-byte-op s op (if write (add (two "args" x spec) (at args 2))
                                     (two "args" spec (at args 1)))))))))))
; Both compiler macros recognize only an exact (SB-XC:BYTE size pos)
; form. A dynamically supplied specifier must keep its own identity.
(defun xb-two-args? ((form node)) bool
  (and (ci-pair form) (ci-pair (ci-cdr form)) (ci-pair (ci-cdr (ci-cdr form)))
       (ci-null (ci-cdr (ci-cdr (ci-cdr form))))))
(defun xb-literal? ((form node) (write bool)) bool
  (let ((tail (if write (ci-cdr form) form)))
    (and (xb-two-args? tail)
         (let ((byte-form (ci-first tail 1)))
           (and (xb-two-args? byte-form) (= (ci-key (ci-car byte-form)) "sb-xc::byte"))))))
(defun xb-expand ((cl (fn (str) node)) (form node) (write bool)) node
  (if (not (xb-literal? form write)) form
    (let* ((tail (if write (ci-cdr form) form))
           (spec (dl-pair (funcall cl "byte") (ci-cdr (ci-first tail 1))))
           (args (ci-two spec (ci-first tail 2))))
      (if write (dl-pair (funcall cl "dpb") (dl-pair (ci-first form 1) args))
        (dl-pair (funcall cl "ldb") args)))))
; Extend the five values for the underlying place. Its read and write
; forms share the captured operands. The result is the new field value.
(defun xb-packet ((cl (fn (str) node)) (mask bool) (uncross node) (spec node)
                  (temp node) (store node) (base node)) node
  (let* ((byte-form (if (found uncross) (ci-two uncross temp) temp))
         (args (ci-two byte-form (at base 4)))
         (merge (dl-pair (funcall cl (if mask "deposit-field" "dpb")) (dl-pair store args)))
         (binding (ci-two (ci-car (at base 2)) merge))
         (writer (dl-pair (funcall cl "let") (dl-pair (ci-one binding) (ci-two (at base 3) store))))
         (reader (dl-pair (funcall cl (if mask "mask-field" "ldb")) args)))
    (co-setf-packet (dl-pair temp (at base 0)) (dl-pair spec (at base 1)) (ci-one store) writer reader)))
