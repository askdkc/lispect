; SBCL src/compiler/pack.lisp PACK-SAVE-TN, REVERSE-FIND-VOP,
; SAVE-COMPLEX-WRITER-TN and EMIT-SAVES. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun pk-save-slot ((s node) (ctx node) (ic node) (tn node)) node
  (let ((old (at tn 15)))
    (cond ((and (tn-valid? old) (ci-has " save specified-save " (ci-kw (at old 2))))
           (set-at! old 2 (ci-keyword s "save")) old)
          ((not (ci-null old)) (ci-type-error s "unexpected save TN"))
          (else
           (let* ((sc (lf-stack-alt s (at tn 16)))
                  (v (tn-make (iv-num 0) (ci-keyword s "save") (ci-nil) sc (ve-bits))))
             (set-at! v 15 tn)
             (cond ((not (ci-ok s)) (ci-nil))
                   ((not (pk-allocate s ctx v true true)) (ci-error s "error" "no save location"))
                   (else
                    (set-at! tn 15 v) (set-at! v 6 (at ic 3)) (set-at! ic 3 v) v)))))))
(defun pk-before-save ((s node) (vop node)) node
  (if (/= (ci-kw (at (at vop 1) 13)) "local-call") vop
    (let ((b (dl-box (at vop 2))) (p (dl-box vop)) (owner (at (at vop 2) 1)))
      (while (and (ve-block? (at b 0)) (same-node? (at (at b 0) 1) owner) (ci-budget s)
                  (or (ci-null (at p 0)) (/= (ci-name (at (at (at p 0) 1) 1)) "allocate-frame")))
        (if (ve-vop? (at p 0)) (set-at! p 0 (at (at p 0) 4))
          (progn (set-at! b 0 (at (at b 0) 3))
                 (when (ve-block? (at b 0)) (set-at! p 0 (at (at b 0) 10))))))
      (if (and (ve-vop? (at p 0)) (same-node? (at (at b 0) 1) owner)) (at p 0)
        (ci-error s "error" "missing ALLOCATE-FRAME before local call")))))
(defun pk-preserve ((s node) (ctx node) (ic node) (op node)) unit
  (let ((bits (at op 11)) (block (at op 2)) (after (at op 3)) (source (at op 10)))
    (when (and (ci-ok s) (not (ci-null bits)))
      (each (lf-live-tns s bits block) (lambda ((tn node)) unit
        (when (and (ci-ok s) (/= (ci-kw (at tn 2)) "component") (not (ci-null (at tn 17)))
                   (not (ci-null (at tn 16))) (dl-truth (at (at tn 16) 9)))
          (let* ((save (pk-save-slot s ctx ic tn)) (before (pk-before-save s op))
                 (move0 (ib-named s "move")))
            (when (ci-ok s)
              (it-emit-before s source (at before 2) move0 tn save before)
              (it-emit-before s source block move0 save tn after) (progn0)))))))))
