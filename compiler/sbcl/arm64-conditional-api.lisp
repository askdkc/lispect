; SBCL 2.6.11 src/compiler/arm64/{move,pred}.lisp. See COPYING and CREDITS.
(defun mi64-boolean ((s node) (dest node) (vop node) (rd i64) (target node)) node
  (if (not (am-label? target)) (ci-type-error s "missing conditional result label")
    (let ((done (as-label (ci-nil))))
      (ib-word s dest (s64-alu "orr" true rd 31 26))
      (en-instruction s dest "b" (one "args" done))
      (en-label s dest vop target)
      (ib-word s dest (mi64-load-t rd))
      (en-label s dest vop done))))
(defun mi64-generate ((s node) (op str) (vop node)) node
  (let ((regs (vg-registers s vop)) (dest (ci-var s "sb-assem::*current-destination*")) (info (ci-car (at vop 9))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (= op "move-conditional-result") (= (size regs) 1))
           (mi64-boolean s dest vop (vg-reg s regs 0) info))
          ((and (= (size regs) 3) (ir-kind? info "sb-c::conditional-flags"))
           (let ((words (mi64-flags s op (vg-reg s regs 2) (vg-reg s regs 0) (vg-reg s regs 1) (at info 1))))
             (when (ci-ok s) (co64-words s dest words))
             (node "values")))
          (else (ci-type-error s op)))))
(defun mi64-template ((s node) (flags bool)) node
  (vp-ref s "template-or-lose"
    (ci-intern (ci-package s "sb-vm") (if flags "move-if/descriptor" "move-conditional-result"))))
(defun mi64-convert ((s node) (tn node)) node
  (if (not (tn-valid? tn)) (ci-type-error s "convert-conditional-move-p")
    (let ((name (mi64-name (mv-sc tn))))
      (if (= name "") (ci-nil) (ci-intern (ci-package s "sb-vm") name)))))
