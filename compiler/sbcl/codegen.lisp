; SBCL 2.6.11 src/compiler/{early-c,codegen}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; ARM64 aligns boxed words to a pair. A cold assembly routine has four
; header words. The CL image represents function constants separately.
(defun ig-boxed-words ((count i64)) i64 (logand (+ count 1) -2))
(defun ig-header-bytes ((count i64)) i64 (shl (ig-boxed-words count) 3))
; GENERATE-CODE walks VOP-NEXT in program order. Dispatch through the
; template's native generator. Missing code generation is an error.
(defun ig-block ((s node) (block node) (generate (fn (node node) unit))) node
  (if (not (ve-block? block)) (ci-type-error s "IR2 block")
    (let ((cursor (dl-box (at block 9))) (previous (dl-box (ci-nil))))
      (while (and (not (ci-null (at cursor 0))) (ci-budget s))
        (let ((op (at cursor 0)))
          (cond ((not (and (ve-vop? op) (same-node? (at op 2) block)
                           (or (and (ci-null (at op 4)) (ci-null (at previous 0)))
                               (same-node? (at op 4) (at previous 0)))))
                 (ci-error s "error" "broken VOP chain") (progn0))
                (else
                 (let ((info (at op 1)))
                   (if (and (= (tag info) "struct") (= (get info 0) "sb-c::vop-info")
                            (> (size info) 21) (not (ci-null (at info 21))))
                     (funcall generate (at info 21) op)
                     (progn (ci-unsupported s "VOP without native generator") (progn0))))
                 (dl-store previous op) (dl-store cursor (at op 3)) (progn0)))))
      (when (and (ci-ok s) (not (se-eq (at previous 0) (at block 10))))
        (ci-error s "error" "incorrect IR2 block tail") (progn0))
      (node "values"))))
