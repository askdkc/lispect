; SBCL 2.6.11 src/compiler/arm64/{array,macros}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun vr64-literal ((tn node)) node
  (if (and (= (mv-sc tn) "immediate") (ir-kind? (at tn 5) "sb-kernel::constant"))
    (at (at tn 5) 8) (missing)))
(defun vr64-bits ((s node) (bits i64) (load bool) (test bool) (index node) (regs node)) node
  (let ((x (vg-reg s regs 0)))
    (cond ((found index)
           (if (bn-count? index 35184372088831)
             (vr64-packed-constant bits load test x (pos index) (vg-reg s regs 1) (if load 0 (vg-reg s regs 2)))
             (ci-type-error s "constant packed vector index")))
          (load (vr64-packed-ref bits test x (vg-reg s regs 1) (vg-reg s regs 2) (vg-reg s regs 3)))
          (else
           (let* ((imm (vr64-literal (at regs 2))) (idx (vg-reg s regs 1)) (k (if (= bits 1) 3 4)))
             (if (and (found imm) (not (bn-count? imm (- (shl 1 bits) 1)))) (ci-type-error s "packed vector value")
               (vr64-packed-set bits x idx (if (found imm) 0 (vg-reg s regs 2)) imm
                                (if (= k 3) idx (vg-reg s regs 3))
                                (vg-reg s regs k) (vg-reg s regs (+ k 1)) (vg-reg s regs (+ k 2)))))))))
(defun vr64-write-pointer ((s node) (dest node) (regs node) (index node) (tagged bool) (idx i64)) node
  (let ((object (vg-reg s regs 0)) (ea (vg-reg s regs 3)) (value (vg-reg s regs 2)))
    (if (found index)
      (co64-words s dest (af-adjust false ea object (+ 1 (shl (pos index) 3))))
      (progn
        (ib-word s dest (vr64-indexed ea object idx (if tagged 2 3)))
        (ib-word s dest (ar-add ea ea 1)) (progn0)))
    (me64-barrier s dest (at regs 0) ea 9 (ci-yes))
    (mv-stack false value ea 0)))
(defun vr64-transfer ((s node) (dest node) (vop node) (meta node) (regs node)) node
  (let* ((object (vg-reg s regs 0)) (index (at regs 1)) (imm (vr64-literal index))
         (tagged (= (mv-sc index) "any-reg")) (idx (if (found imm) -1 (vg-reg s regs 1))))
    (cond ((and (found imm) (not (bn-count? imm 35184372088831))) (ci-type-error s "array index"))
          ((and (= (get meta 7) "barrier")
                (mb-required? s (at regs 0) (at (at (at vop 5) 7) 7)))
           (vr64-write-pointer s dest regs imm tagged idx))
          (else (vr64-vector meta object idx tagged imm (vg-reg s regs 2))))))
(defun vr64-header ((s node) (dest node) (vop node) (regs node)) node
  (let ((ty (vg-reg s regs 0)) (rank (vg-reg s regs 1)) (r (vg-reg s regs 2))
        (size0 (vg-reg s regs 4)) (header (vg-reg s regs 5)))
    (ib-word s dest (ch64-shift size0 rank 2 false))
    (ib-word s dest (ar-add size0 size0 71))
    (ib-word s dest (sy64-mask 0 size0 size0 -16))
    (ao64-heap s dest vop header 0 size0 15 false false)
    (ib-word s dest (+ 3506438144 2048 (shl rank 5) size0))
    (ib-word s dest (sy64-mask 0 size0 size0 510))
    (ib-word s dest (+ (s64-alu "orr" true size0 ty size0) (shl 8 10)))
    (ib-word s dest (ch64-shift size0 size0 -1 false))
    (co64-words s dest (mv-stack false size0 9 0))
    (co64-words s dest (ao64-end true))
    (unless (= header r) (co64-words s dest (mv-word r header)))
    (node "values")))
(defun vr64-generate ((s node) (entry node) (vop node)) node
  (let* ((name (get entry 0)) (regs (vg-registers s vop)) (dest (ci-var s "sb-assem::*current-destination*"))
         (info (at vop 9)) (meta (ci-arg entry 1)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= name "make-array-header") (vr64-header s dest vop regs))
          (else
           (let ((words (cond ((ci-null meta)
                               (vr64-bits s 1 true true
                                 (if (= name "data-vector-ref/simple-bit-vector-c-eq") (ci-car info) (missing)) regs))
                              ((< (pos (at meta 1)) 8)
                               (vr64-bits s (pos (at meta 1)) (= (get meta 4) "load") false
                                 (if (= (get meta 5) "constant") (ci-car info) (missing)) regs))
                              (else (vr64-transfer s dest vop meta regs)))))
             (when (ci-ok s) (co64-words s dest words))
             (node "values"))))))
