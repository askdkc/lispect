; SBCL 2.6.11 src/compiler/{tn,vop,pack}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; TN slot 1 is inherited from SSET-ELEMENT. The read and write chains
; live in slots 7 and 8. A reference has separate TN, VOP and across links.
(defun tn-record ((name str) (slots i64)) node
  (fold (i 0 slots) (v (one "struct" (node name))) (add v (ci-nil))))
(defun tn-valid? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 21) (= (get v 0) "sb-c::tn")))
(defun tn-ref? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 12) (= (get v 0) "sb-c::tn-ref")))
(defun tn-make ((number node) (kind node) (primitive node) (sc node) (conflicts node)) node
  (let ((tn (tn-record "sb-c::tn" 20)))
    (set-at! tn 1 number) (set-at! tn 2 kind) (set-at! tn 3 primitive)
    (set-at! tn 12 conflicts) (set-at! tn 16 sc) (set-at! tn 18 (iv-num 0)) tn))
(defun tn-ref ((tn node) (write bool)) node
  (let ((ref (tn-record "sb-c::tn-ref" 11)))
    (set-at! ref 1 tn) (set-at! ref 2 (dl-bool write)) ref))
(defun tn-head ((ref node)) i64 (if (dl-truth (at ref 2)) 8 7))
(defun tn-link ((ref node)) unit
  (let* ((tn (at ref 1)) (slot (tn-head ref)) (first (at tn slot)))
    (unless (ci-null first) (set-at! first 4 ref))
    (set-at! ref 3 first) (set-at! tn slot ref)))
(defun tn-reference ((tn node) (write bool)) node
  (let ((ref (tn-ref tn write)))
    (unless (= (ci-kw (at tn 2)) "unused")
      (unless (ci-null (at tn 3)) (set-at! ref 11 (at tn 4)))
      (tn-link ref))
    ref))
(defun tn-delete ((ref node)) node
  (let ((tn (at ref 1)) (prev (at ref 4)) (next (at ref 3)))
    (if (ci-null prev) (set-at! tn (tn-head ref) next) (set-at! prev 3 next))
    (unless (ci-null next) (set-at! next 4 prev))
    (set-at! ref 4 (ci-nil)) (ci-nil)))
(defun tn-change ((ref node) (tn node)) node
  (tn-delete ref) (set-at! ref 1 tn) (tn-link ref) (ci-nil))
(defun tn-chain ((s node) (items node) (refs bool) (write bool) (more node)) node
  (let ((head0 (dl-box (ci-nil))) (prev (dl-box (ci-nil))))
    (each items (lambda ((item node)) unit
      (when (ci-ok s)
        (let ((tn (if (and refs (tn-ref? item)) (at item 1) item)))
          (if (and (tn-valid? tn) (or (not refs) (tn-ref? item)))
            (let ((ref (tn-reference tn write)))
              (when refs (set-at! ref 11 (at item 11)))
              (if (ci-null (at prev 0)) (progn (dl-store head0 ref) (progn0)) (set-at! (at prev 0) 7 ref))
              (dl-store prev ref) (progn0))
            (progn (ci-type-error s "invalid TN chain element") (progn0)))))))
    (if (ci-null (at prev 0)) more
      (progn (set-at! (at prev 0) 7 more) (at head0 0)))))
(defun tn-across ((s node) (ref node)) node
  (let ((out (node "refs")) (p (dl-box ref)))
    (while (and (not (ci-null (at p 0))) (ci-budget s))
      (if (tn-ref? (at p 0))
        (progn (push! out (at p 0)) (dl-store p (at (at p 0) 7)) (progn0))
        (progn (ci-type-error s "invalid TN-REF-ACROSS") (progn0))))
    out))
(defun tn-target ((s node) (a node) (b node)) node
  (cond ((or (not (tn-ref? a)) (not (tn-ref? b)) (ci-eql (at a 2) (at b 2)))
         (ci-type-error s "expected a read/write TN pair"))
        ((or (= (ci-kw (at (at a 1) 2)) "unused") (= (ci-kw (at (at b 1) 2)) "unused")) (ci-nil))
        (else (set-at! a 8 b) (set-at! b 8 a) a)))

(defun tn-location= ((x node) (y node)) bool
  (and (not (= (ci-kw (at x 2)) "constant")) (not (= (ci-kw (at y 2)) "constant"))
       (not (ci-null (at x 16))) (not (ci-null (at y 16)))
       (same-node? (at (at x 16) 3) (at (at y 16) 3)) (ci-eql (at x 17) (at y 17))))
(defun ve-vop? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 12) (= (get v 0) "sb-c::vop")))
(defun ve-block? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 22) (= (get v 0) "sb-c::ir2-block")))
; INSERT-VOP and DELETE-VOP maintain both block endpoints and both links.
(defun ve-insert ((s node) (v node) (block node) (before node)) node
  (cond ((not (and (ve-vop? v) (ve-block? block) (same-node? (at v 2) block)
                   (or (ci-null before) (and (ve-vop? before) (same-node? (at before 2) block)))))
         (ci-type-error s "VOP block mismatch"))
        ((or (same-node? (at block 9) v) (not (ci-null (at v 3))) (not (ci-null (at v 4))))
         (ci-error s "error" "VOP is already linked"))
        (else
          (let ((prev (if (ci-null before) (at block 10) (at before 4))))
            (set-at! v 4 prev) (set-at! v 3 before)
            (if (ci-null prev) (set-at! block 9 v) (set-at! prev 3 v))
            (if (ci-null before) (set-at! block 10 v) (set-at! before 4 v))
            (node "values")))))
(defun ve-delete ((s node) (v node)) node
  (if (not (and (ve-vop? v) (ve-block? (at v 2)))) (ci-type-error s "delete-vop")
    (let ((prev (at v 4)) (next (at v 3)) (block (at v 2)) (p (dl-box (at v 8))))
      (while (and (not (ci-null (at p 0))) (ci-budget s))
        (let ((ref (at p 0)))
          (unless (= (ci-kw (at (at ref 1) 2)) "unused") (tn-delete ref) (progn0))
          (dl-store p (at ref 6)) (progn0)))
      (if (ci-null prev) (set-at! block 9 next) (set-at! prev 3 next))
      (if (ci-null next) (set-at! block 10 prev) (set-at! next 4 prev))
      (ci-nil))))
