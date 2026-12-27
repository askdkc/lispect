; SBCL 2.6.11 src/compiler/arm64/{arith,insts}.lisp and meta-vmdef.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Lower register-only INST forms once, while defining the VOP. A plan
; contains operand positions and a machine opcode, never an evaluable form.
(defun vg-unary? ((name str)) bool (ci-has " mov mvn neg negs " name))
(defun vg-supported? ((name str)) bool
  (ci-has " mov mvn neg negs add adds sub subs mul and ands bic bics orr orn eor eon lslv lsrv asrv rorv udiv sdiv " name))
(defun vg-find ((ops node) (sym node)) i64
  (fold (i 0 (size ops)) (index -1)
    (if (and (< index 0) (> (size (at ops i)) 1) (se-eq sym (at (at ops i) 1))) i index)))
(defun vg-plan ((s node) (ops node) (body node)) node
  (let ((plan (node "plan")))
    (each body (lambda ((form node)) unit
      (when (ci-ok s)
        (let* ((parts (ci-pack s form)) (name (ci-name (ci-arg parts 1))) (unary (vg-unary? name)))
          (cond ((or (/= (ci-name (ci-arg parts 0)) "inst") (not (vg-supported? name))
                     (/= (size parts) (if unary 4 5)))
                 (ci-unsupported s (cat "ARM64 VOP generator form " name)) (progn0))
                (else
                  (let* ((op (if (= name "mov") "orr" name)) (base (s64-register-base op))
                         (d (vg-find ops (at parts 2))) (a (if unary -1 (vg-find ops (at parts 3))))
                         (b (vg-find ops (at parts (if unary 3 4)))))
                    (if (or (< d 0) (< b 0) (and (not unary) (< a 0)))
                      (progn (ci-unsupported s "VOP needs a non-register operand") (progn0))
                      (push! plan (add (add (two (decimal base) (iv-num d) (iv-num a)) (iv-num b)) (node name)))))))))))
    plan))
(defun vg-reg ((s node) (regs node) (index i64)) i64
  (cond ((= index -1) 31)
        ((or (< index 0) (>= index (size regs))) (ci-bad s "VOP register index") 0)
        (else
          (let* ((tn (at regs index)) (sc (at tn 16)) (offset (at tn 17)))
            (cond ((and (not (ci-null sc)) (= (ci-name (at sc 1)) "zero")) 31)
                  ((and (integer? (tag offset)) (s64-gpr? (pos offset))) (pos offset))
                  (else (ci-error s "error" "unallocated ARM64 register") 0))))))
(defun vg-registers ((s node) (vop node)) node
  (let ((out (node "registers")))
    (fold (i 5 8) (k 0)
      (each (tn-across s (at vop i)) (lambda ((ref node)) unit
        (let ((tn (at ref 1)))
          (if (tn-valid? tn) (push! out tn) (progn (ci-type-error s "invalid VOP TN") (progn0)))))) 0)
    out))
(defun vg-words ((s node) (plan node) (regs node)) node
  (let ((words (node "words")))
    (each plan (lambda ((inst node)) unit
      (when (ci-ok s)
        (let* ((i (pos (at inst 0))) (d (vg-reg s regs i))
               (a (vg-reg s regs (pos (at inst 1)))) (b (vg-reg s regs (pos (at inst 2)))))
          (when (ci-ok s)
            (let* ((sc (at (at regs i) 16))
                   (narrow (and (not (ci-null sc)) (= (ci-name (at sc 1)) "32-bit-reg")))
                   (base (+ (pos inst) (if narrow 0 2147483648))))
              (push! words (iv-num (s64-reg3 base d a b)))))))))
    words))
(defun vg-generate ((s node) (plan node) (vop node) (dst node)) node
  (cond ((not (ve-vop? vop)) (ci-type-error s "expected VOP"))
        ((not (as-segment? dst)) (ci-type-error s "expected assembly segment"))
        (else
          (let ((words (vg-words s plan (vg-registers s vop))))
            (when (ci-ok s)
              (each words (lambda ((word node)) unit (as-bytes s dst 4 (pos word) false) (progn0))))
            (node "values")))))
