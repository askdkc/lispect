; ARM64 adapter for SBCL src/assembly/assemfile.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun mr64-install ((s node)) unit
  (vp-record s "reg-spec" "reg-spec-" "kind name temp scs offset" " ")
  (xm-private s "sb-c" "assembly-register" "parse-reg-spec reg-spec-sc arg-or-res-spec")
  (each (ma64-declarations) (lambda ((row node)) unit
    (when (ci-ok s) (mr64-template s row (ma64-symbol s (get row 0))) (progn0)))))
(defun mr64-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "parse-reg-spec") (= n 4) (dl-kind y "symbolp")) (mr64-parse s x y z (at args 3)))
        ((not (and (= n 1) (ir-kind? x "sb-c::reg-spec"))) (ci-type-error s op))
        ((= op "reg-spec-sc") (sd-first (at x 4)))
        ((= op "arg-or-res-spec") (mr64-arg-form s x))
        (else (ci-bad s op))))
; The target links assembled routines separately. The packed live
; intervals ensure that a move cannot overwrite a pending argument.
(defun mr64-transfer ((s node) (dest node) (vop node) (regs node) (targets node) (arg bool)) unit
  (let* ((head0 (at vop (if arg 5 6))) (tns (av-tns s head0)))
    (if (/= (size tns) (size regs)) (progn (ci-type-error s "assembly routine operands") (progn0))
      (progn (fold (i 0 (size regs)) (k 0)
        (let* ((tn (at tns i)) (pass (pos (at (at regs i) 5))) (temp (at targets (- (- (size targets) 1) i))))
          (cond ((or (not (mv-gpr? tn)) (not (mv-gpr? temp)) (/= (pos (at temp 17)) pass))
                 (ci-type-error s "assembly routine register") (progn0))
                (else
                 (let ((loc (pos (at tn 17))))
                   (unless (= loc pass)
                     (co64-words s dest (if arg (mv-word pass loc) (mv-word loc pass)))))))) k) (progn0)))
    (progn0)))
(defun mr64-generate ((s node) (entry node) (vop node)) node
  (let* ((dest (ci-var s "sb-assem::*current-destination*")) (name (at (at vop 1) 1))
         (groups (at entry 0)) (tail (= (get entry 1) ":none")) (temps (av-tns s (at vop 7)))
         (r (size (at groups 1))) (n (+ 1 (size (at groups 0)) r (size (at groups 2)))))
    (cond ((/= (size temps) n) (ci-type-error s "assembly routine temporaries"))
          (else
           (when (= (ci-name name) "return-values-list") (en-frame s dest vop false) (progn0))
           (when (ci-ok s) (mr64-transfer s dest vop (at groups 0) temps true))
           (when (ci-ok s)
             (su64-invoke s dest (if tail 9 30) name false tail (ci-nil)) (progn0))
           (when (and (ci-ok s) (> r 0))
             (mr64-transfer s dest vop (at groups 1)
               (fold (i 0 r) (out (node "temps")) (add out (at temps (+ 1 i)))) false))
           (node "values")))))
