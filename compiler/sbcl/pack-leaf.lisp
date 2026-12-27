; Straight-line specialization of SBCL PACK-TN target preference and
; DELETE-NO-OP-VOPS (pack.lisp, ir2opt.lisp). See COPYING and CREDITS.
; In a copy-only entry there is no interference graph to build if
; every descriptor can keep the exact register that supplied its value.
; Plan first. A changed register, extra writer or clobber requires LIFE.
(defun pk-input-offset ((plans node) (tn node)) node
  (if (not (ci-null (at tn 17))) (at tn 17)
    (fold (i 0 (size plans)) (off (ci-nil))
      (if (same-node? (at (at plans i) 2) tn) (at (at plans i) 3) off))))
(defun pk-plan-copy ((plans node) (op node)) bool
  (let* ((read0 (at op 5)) (write0 (at op 6))
         (x (at read0 1)) (y (at write0 1)) (offset (pk-input-offset plans x)))
    (and (integer? (tag offset)) (>= (pos offset) 10) (< (pos offset) 14)
         (ci-null (at read0 7)) (ci-null (at write0 7)) (ci-null (at op 7))
         (ci-null (at write0 3)) (same-node? (at y 8) write0)
         (ci-has " normal debug-environment " (ci-kw (at y 2)))
         (= (mv-sc x) "descriptor-reg") (same-node? (at x 16) (at y 16))
         (or (ci-null (at y 17)) (ci-eql (at y 17) offset))
         (progn (push! plans (add (add (two "copy" op x) y) offset)) true))))
(defun pk-leaf-op? ((plans node) (op node)) bool
  (let ((name (ci-key (at (at op 1) 1))))
    (cond ((cy-move? op) (and (tn-ref? (at op 5)) (tn-ref? (at op 6)) (pk-plan-copy plans op)))
          ((ci-has " sb-c::xep-allocate-frame sb-c::xep-setup-sp sb-c::note-environment-start " name)
           (and (ci-null (at op 5)) (ci-null (at op 6)) (ci-null (at op 7))))
          ((= name "sb-c::verify-arg-count")
           (and (tn-ref? (at op 5)) (tn-ref? (at op 7)) (= (get (at (at op 5) 1) 17) "23")
                (= (get (at (at op 7) 1) 17) "0")))
          ((ci-has " sb-c::return-single sb-c::return " name)
           (and (ci-null (at op 3)) (ci-null (at op 6)) (ci-null (at op 7))))
          (else false))))
(defun pk-leaf ((s node) (c node)) bool
  (let* ((ic (at c 13)) (b (at (at (at c 3) 6) 17)) (p (dl-box (at b 9)))
         (plans (node "copies")) (ok (node "yes")))
    (and (ci-null (at ic 3)) (ci-null (at ic 5)) (ci-null (at ic 7)) (ci-null (at ic 13))
         (ve-vop? (at b 10)) (ci-has " sb-c::return-single sb-c::return " (ci-key (at (at (at b 10) 1) 1)))
         (progn
           (while (and (ve-vop? (at p 0)) (found ok) (ci-budget s))
             (unless (pk-leaf-op? plans (at p 0)) (set-tag! ok ""))
             (set-at! p 0 (at (at p 0) 3)))
           (and (ci-ok s) (found ok) (ci-null (at p 0)) (> (size plans) 0)))
         (progn
           (set-at! p 0 (at ic 2))
           (while (and (tn-valid? (at p 0)) (found ok) (ci-budget s))
             (when (ci-null (pk-input-offset plans (at p 0))) (set-tag! ok ""))
             (set-at! p 0 (at (at p 0) 6)))
           (and (ci-ok s) (found ok)))
         (progn
           (each plans (lambda ((plan node)) unit
             (set-at! (at plan 2) 17 (at plan 3))
             (io-drop-move s (at plan 0) (at plan 1) (at plan 2))))
           true))))
