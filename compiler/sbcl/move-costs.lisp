; SBCL src/compiler/arm64/{move,float}.lisp and src/compiler/vmdef.lisp.
; CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
; DEFINE-MOVE-FUN stores the direct load cost on the destination class.
(defun vm64-direct-costs ((set-cost (fn (str str i64) unit))) unit
  (each (read-all "any-reg descriptor-reg signed-reg unsigned-reg character-reg sap-reg")
    (lambda ((v node)) unit (funcall set-cost "immediate" (tag v) 1)))
  (funcall set-cost "constant" "descriptor-reg" 5)
  (each (read-all "(control-stack any-reg 5) (control-stack descriptor-reg 5)
          (character-stack character-reg 5) (sap-stack sap-reg 5)
          (signed-stack signed-reg 5) (unsigned-stack unsigned-reg 5)
          (signed-128-stack signed-128-reg 5)
          (single-stack single-reg 1) (double-stack double-reg 2)
          (int-neon-stack int-neon-reg 2)
          (single-neon-stack single-neon-reg 2) (double-neon-stack double-neon-reg 2)
          (single-neon-stack double-neon-reg 2) (double-neon-stack single-neon-reg 2)
          (complex-single-stack complex-single-reg 2) (complex-double-stack complex-double-reg 4)")
    (lambda ((row node)) unit
      (let ((stack (get row 0)) (reg (get row 1)) (cost (pos (at row 2))))
        (funcall set-cost stack reg cost)
        (funcall set-cost reg stack cost)
        (when (< cost 5) (funcall set-cost "fp-immediate" reg 1))))))
; COMPUTE-MOVE-COSTS combines the load, operation and store costs.
; Slot numbers follow the STORAGE-CLASS descriptor installed in VMDEF.
(defun ve-cost-row ((s node) (src node) (dst node) (to node) (cost node) (choices node)) unit
  (let ((moves (at dst 13)) (load-costs (at src 11)) (store (at (at dst 11) (pos (at to 2)))))
    (set-at! moves (pos (at src 2)) cost)
    (each choices (lambda ((sc node)) unit
      (let* ((id (pos (at sc 2))) (load (at load-costs id)) (old (at moves id)))
        (cond ((or (ci-null load) (ci-null store)) (ci-error s "error" "missing storage class move cost") (progn0))
              (else (let ((total (dl-add cost (dl-add load store))))
                      (when (or (ci-null old) (> (dl-cmp old total) 0)) (set-at! moves id total))))))))))
(defun ve-costs ((s node) (src node) (to node) (cost node)) node
  (let ((choices (ci-pack s (at src 7))) (destinations (ci-pack s (dl-pair to (at to 7)))))
    (each (ci-pack s (at src 8)) (lambda ((sc node)) unit (push! choices sc)))
    (each destinations (lambda ((dst node)) unit
      (when (ci-ok s) (ve-cost-row s src dst to cost choices))))
    (node "values")))
