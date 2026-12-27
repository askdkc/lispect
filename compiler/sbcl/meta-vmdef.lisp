; SBCL 2.6.11 src/compiler/meta-vmdef.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS. VOP-PARSE has 33
; logical slots, including the derived operand list (slot 9).
(defun va-empty ((unspecified node) (var node) (policy node)) node
  (let ((p (tn-record "sb-c::vop-parse" 33)))
    (set-at! p 13 unspecified) (set-at! p 14 unspecified)
    (set-at! p 16 (iv-num 0)) (set-at! p 17 unspecified)
    (set-at! p 20 var) (set-at! p 25 policy) (set-at! p 28 unspecified) p))
(defun va-list-slot ((key str)) i64
  (cond ((= key "info") 22) ((= key "before-load") 28) ((= key "variant") 18)
        ((= key "translate") 24) ((= key "gc-barrier") 29)
        ((= key "check-type") 30) ((= key "related-args") 32) (else 0)))
(defun va-single-slot ((key str)) i64
  (cond ((= key "variant-cost") 16) ((= key "vop-var") 20) ((= key "move-args") 27)
        ((= key "node-var") 21) ((= key "note") 23) ((= key "guard") 15)
        ((= key "policy") 25) ((= key "save-p") 26) ((= key "boxing-variant") 31) (else 0)))
(defun va-option-ok? ((key str) (value node)) bool
  (cond ((= key "variant-cost") (and (dl-number? value) (not (dl-neg? (tag value)))))
        ((ci-has " node-var vop-var " key) (dl-kind value "symbolp"))
        ((= key "note") (or (= (tag value) "text") (ci-null value)))
        ((= key "policy") (ci-has " safe small small-safe fast fast-safe " (ci-kw value)))
        ((= key "move-args") (or (ci-null value) (ci-has " local-call full-call known-return fixed " (ci-kw value))))
        ((= key "save-p") (or (ci-has " nil t " (tag value)) (ci-has " compute-only force-to-stack " (ci-kw value))))
        (else true)))
(defun va-set-option ((s node) (p node) (key str) (values0 node)) unit
  (let ((slot (va-single-slot key)) (v (ci-car values0)))
    (cond ((> (va-list-slot key) 0) (set-at! p (va-list-slot key) values0))
          ((> slot 0)
           (if (and (ci-pair values0) (ci-null (ci-cdr values0)) (va-option-ok? key v))
             (set-at! p slot v) (progn (ci-bad s (cat "invalid VOP option " key)) (progn0))))
          ((= key "generator")
           (if (and (dl-number? v) (not (dl-neg? (tag v))))
             (progn (set-at! p 16 v) (set-at! p 17 (ci-cdr values0)))
             (progn (ci-bad s "generator needs a cost") (progn0))))
          ((= key "conditional")
           (set-at! p 14 (ci-nil)) (set-at! p 5 (ci-nil)) (set-at! p 8 (ci-nil))
           (set-at! p 12 (if (ci-null values0) (node "t") values0)))
          ((= key "variant-vars")
           (set-at! p 19 values0)
           (set-at! p 18 (fold (i 0 (size (ci-pack s values0))) (tail (ci-nil)) (dl-pair (ci-nil) tail))))
          ((= key "tag") (set-at! p 33 (if (ci-pair v) values0 v)))
          (else (ci-bad s (cat "unknown VOP option " key)) (progn0)))))
; Inherited references name the same code generation variables. Copy an
; inherited operand before changing its temp, never the parent's record.
(defun va-rebind ((s node) (group node) (refs node) (inherited node)) node
  (let ((items (ci-pack s group)) (names (ci-pack s (if (found refs) refs (ci-nil)))) (old (ci-pack s inherited)))
    (fold (i 0 (size items)) (k 0)
      (let* ((op (at items i))
             (binding (cond ((found refs) (ci-arg names i))
                            ((< i (size old)) (at (at old i) 4))
                            (else (ci-nil)))))
        (unless (ci-null binding)
          (let ((fresh (copy op))) (set-at! fresh 4 binding) (set-at! items i fresh))) 0))
    (dl-suffix items 0)))
