; SBCL 2.6.11 src/compiler/{pack,codegen}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun pk-install ((s node)) unit
  (unless (found (ci-package s "sb-regalloc")) (ci-new-pkg s "sb-regalloc") (progn0))
  (pe-functions s "sb-regalloc" "pack" "pack")
  (xm-private s "sb-regalloc" "pack" "original-tn unbounded-sc-p unbounded-tn-p
    ir2-block-count assign-tn-costs pack-greedy")
  (xm-private s "sb-c" "pack" "sb-allocated-size current-nfp-tn"))
(defun pk-count ((s node) (c node)) node
  (let* ((first (at (at c 3) 6)) (p (dl-box (at first 17))))
    (while (and (ve-block? (at p 0)) (ci-null (at (at p 0) 4)) (ci-budget s))
      (set-at! p 0 (at (at p 0) 2)))
    (if (ve-block? (at p 0)) (iv-num (+ (pos (at (at p 0) 4)) 1))
      (ci-error s "error" "IR2 block numbering required"))))
(defun pk-current-nfp ((s node) (vop node)) node
  (let* ((b (at (at vop 2) 1)) (ic (at (at b 15) 13)) (nfp (at ic 7)))
    (if (or (ci-null nfp) (= (pk-size s ic (vp-base s (vp-vm-name s "non-descriptor-stack"))) 0))
      (ci-nil)
      (let ((env (ct-env s b)))
        (if (and (ir-kind? env "sb-c::environment") (ir-kind? (at env 5) "sb-c::ir2-environment")
                 (dl-truth (at (at env 5) 5))) nfp (ci-nil))))))
(defun pk-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= n 2) (= op "pack-greedy") (ir-component? x) (ir-kind? y "sb-c::ir2-component"))
         (pk-greedy s (node "occupancy") y))
        ((/= n 1) (ci-bad s op))
        ((and (= op "current-nfp-tn") (ve-vop? x)) (pk-current-nfp s x))
        ((= op "sb-allocated-size")
         (let ((base (vp-base s x)) (ic (ve-current s)))
           (if (and (found base) (ir-kind? ic "sb-c::ir2-component")) (iv-num (pk-size s ic base))
             (ci-type-error s "storage base"))))
        ((and (= op "original-tn") (tn-valid? x)) (pk-original x))
        ((and (= op "unbounded-sc-p") (ir-kind? x "sb-c::storage-class")) (dl-bool (pk-stack? x)))
        ((and (= op "unbounded-tn-p") (tn-valid? x)) (dl-bool (and (not (ci-null (at x 16))) (pk-stack? (at x 16)))))
        ((not (and (ir-component? x) (ir-kind? (at x 13) "sb-c::ir2-component"))) (ci-type-error s op))
        ((= op "ir2-block-count") (pk-count s x))
        ((= op "assign-tn-costs") (pk-assign-costs s x 2 3 4))
        ((= op "pack") (pk-pack s x))
        (else (ci-bad s op))))
