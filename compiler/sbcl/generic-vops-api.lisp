; SBCL src/compiler/generic/generic-vops.lisp, ARM64 Darwin.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun gv64-nfp ((s node) (vop node) (rd i64)) node
  (if (ci-null (pk-current-nfp s vop)) (node "words")
    (let* ((env (ct-env s (at (at vop 2) 1))) (old (at (at env 5) 2)))
      (cond ((not (tn-valid? old)) (ci-type-error s "old frame pointer TN"))
            ((mv-stack? old) (gv64-old-nfp rd -1 (pos (at old 17))))
            ((mv-gpr? old) (gv64-old-nfp rd (pos (at old 17)) -1))
            (else (ci-type-error s "old frame pointer location"))))))
(defun gv64-generate ((s node) (entry node) (vop node)) node
  (let ((name (get entry 0)) (dest (ci-var s "sb-assem::*current-destination*")))
    (if (= name "touch-object") (node "values")
      (let* ((regs (vg-registers s vop)) (x (vg-reg s regs 0))
             (words (if (= name "compute-old-nfp") (gv64-nfp s vop x)
                      (gv64-words entry x (vg-reg s regs 1) (ci-car (at vop 9))))))
        (cond ((not (ci-ok s)) (ci-nil))
              ((not (found words)) (ci-bad s "invalid generic VOP width"))
              (else (co64-words s dest words) (node "values")))))))
