; SBCL 2.6.11 src/compiler/{meta-vmdef,tn,life}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Collect DO-LIVE-TNS before changing any global conflict chains.
(defun lf-live-tns ((s node) (bits node) (b node)) node
  (let* ((c (at (at b 1) 15)) (ic (at c 13)) (locals (at b 12))
         (out (node "tns")) (p (dl-box (if (ir-kind? ic "sb-c::ir2-component") (at ic 6) (ci-nil)))))
    (while (and (ci-more p) (ci-budget s)) (push! out (ci-pop p)))
    (set-at! p 0 (at b 16))
    (while (and (not (ci-null (at p 0))) (ci-budget s))
      (let* ((conf (at p 0)) (n (at conf 7)))
        (when (or (= (ci-kw (at conf 3)) "live")
                  (and (not (ci-null n)) (= (ci-kw (at locals (pos n))) "more") (lf-bit? bits n)))
          (push! out (at conf 5)))
        (set-at! p 0 (at conf 2))))
    (fold (i 0 (pos (at b 11))) (k 0)
      (when (and (= (get bits i) "1") (tn-valid? (at locals i))) (push! out (at locals i))) k)
    out))
(defun lf-stack-sc? ((sc node)) bool
  (and (ir-kind? sc "sb-c::storage-class") (ci-null (at sc 9))
       (= (ci-kw (at (at sc 3) 2)) "unbounded")))
(defun lf-stack-alt ((s node) (sc node)) node
  (if (lf-stack-sc? sc) sc
    (let ((p (dl-box (at sc 7))))
      (while (and (ci-more p) (not (lf-stack-sc? (ci-car (at p 0)))) (ci-budget s)) (ci-next p))
      (if (ci-more p) (ci-car (at p 0))
        (ci-error s "error" (cat "no stack alternate for " (ci-name (at sc 1))))))))
(defun lf-force ((s node) (tn node)) node
  (let ((sc (at tn 16)))
    (if (not (ir-kind? sc "sb-c::storage-class")) (ci-type-error s "TN storage class")
      (let ((alt (lf-stack-alt s sc)))
        (when (ci-ok s) (set-at! tn 16 alt))
        (node "values")))))
(defun lf-preserve ((s node) (op node) (b node) (bits node)) node
  (let ((live (lf-save-set op bits)))
    (set-at! op 11 live)
    (when (= (ci-kw (at (at op 1) 12)) "force-to-stack")
      (each (lf-live-tns s live b) (lambda ((tn node)) unit
        (when (and (ci-ok s) (/= (ci-kw (at tn 2)) "component"))
          (lf-force s tn)
          (when (and (ci-ok s) (/= (ci-kw (at tn 2)) "environment"))
            (let* ((owner (at b 1)) (env (lf-cached-env s owner)))
              (if (and (ir-kind? env "sb-c::environment") (ir-kind? (at env 5) "sb-c::ir2-environment"))
                (lf-convert-env s (at owner 15) tn env)
                (ci-type-error s "non-local entry without environment")) (progn0)))))))
    (node "values")))
