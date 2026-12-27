; SBCL 2.6.11 src/code/{alieneval,c-call}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; ALIEN-RECORD-FIELD has a positional constructor with a different
; argument order from the DEFSTRUCT slot order.
(defun ax-field ((name node) (offset node) (ty node)) node
  (let ((field (tn-record "sb-alien-internals::alien-record-field" 3)))
    (set-at! field 1 name) (set-at! field 2 ty) (set-at! field 3 offset) field))
(defun ax-record? ((x node)) bool
  (and (ir-kind? x "sb-alien-internals::alien-record-type") (= (size x) 7)))
(defun ax-field-equal? ((a node) (b node)) bool
  (and (ci-eql (at a 1) (at b 1)) (same-node? (at a 2) (at b 2)) (ci-eql (at a 3) (at b 3))))
(defun ax-equivalent? ((s node) (a node) (b node)) bool
  (and (ci-eql (at a 5) (at b 5))
       (let ((p (dl-box (at a 6))) (q (dl-box (at b 6))) (ok (node "yes")))
         (while (and (ci-more p) (ci-more q) (found ok) (ci-budget s))
           (unless (ax-field-equal? (ci-pop p) (ci-pop q)) (set-tag! ok "")))
         (and (found ok) (ci-null (at p 0)) (ci-null (at q 0))))))
(defun ax-classification ((s node) (kind str) (count i64) (bytes0 i64) (alignment node)) node
  (let ((v (tn-record "sb-alien::struct-classification" 4)) (slot (ci-keyword s kind)))
    (set-at! v 1 (fold (i 0 count) (xs (ci-nil)) (dl-pair slot xs)))
    (set-at! v 2 (iv-num bytes0)) (set-at! v 3 alignment) (set-at! v 4 (dl-bool (= kind "memory"))) v))
(defun ax-return-info ((s node) (ty node)) node
  (if (not (ax-record? ty)) (add (two "values" (ci-nil) (ci-nil)) (ci-nil))
    (let ((v (cc64-classify s ty)))
      (if (ci-ok s) (add (two "values" (dl-bool (ci-null (at v 4))) (at v 1)) (at v 2)) (ci-nil)))))
