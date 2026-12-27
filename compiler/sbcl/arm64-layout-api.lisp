; SBCL 2.6.11 src/code/early-classoid.lisp and src/compiler/arm64/type-vops.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun tp64-host-layout? ((obj node)) bool
  (and (ir-kind? obj "sb-kernel::layout") (= (size obj) 10)))
(defun tp64-classoid ((obj node)) node
  (if (tp64-host-layout? obj) (sd-value obj 4) (ci-nil)))
(defun tp64-class-name ((obj node)) node
  (let ((class (tp64-classoid obj)))
    (if (and (= (tag class) "struct") (> (size class) 2)) (sd-value class 2) obj)))
(defun tp64-sealed? ((layout node)) bool
  (let ((class (tp64-classoid layout)))
    (and (= (tag class) "struct") (> (size class) 7)
         (= (ci-kw (sd-value class 4)) "sealed") (ci-null (sd-value class 7)))))
(defun tp64-structure ((s node) (op str) (regs node) (info node)) node
  (let* ((out (node "program")) (check (= op "sb-c::structure-typep"))
         (branch (/= op "sb-c::%structure-is-a")) (obj (ci-first info (if branch 2 0)))
         (neg (and branch (dl-truth (ci-first info 1)))) (x (vg-reg s regs 0))
         (mask (if (integer? (tag obj)) (pos obj) (tp64-layout-bit (ci-key (tp64-class-name obj)))))
         (reg (if check (vg-reg s regs 4) x))
         (tmp (vg-reg s regs (if branch 3 1))) (id (vg-reg s regs 2)))
    (when check
      (rr64-mask out tmp x 3) (tp64-b out "ne" (if neg 0 1))
      (rr64-load out reg x 5))
    (cond ((/= mask 0)
           (if (< (s64-logical-code mask 64) 0) (ci-type-error s "layout flag")
             (progn (tp64-layout-flags out reg tmp mask) (ci-nil))))
          ((not (tp64-host-layout? obj)) (ci-type-error s "expected cross-compiler layout"))
          ((and branch (tp64-sealed? obj))
           (push! out (two "layout-constant" (at regs 1) obj))
           (push! out (iv-num (ib-compare reg (vg-reg s regs 1)))) (ci-nil))
          (else
           (let ((depth (sd-value obj 7)))
             (if (and (bn-count? depth 32767) (>= (pos depth) 2))
               (progn (tp64-layout-id out reg tmp id obj (pos depth) (li-host-id s obj) branch neg) (ci-nil))
               (ci-type-error s "structure depthoid")))))
    (when branch (tp64-layout-branch out (/= mask 0) neg))
    out))
(defun tp64-test-id ((s node) (x i64) (tmp i64) (info node)) node
  (let ((layout (ci-first info 2)) (out (node "program")))
    (if (not (tp64-host-layout? layout)) (ci-type-error s "layout-id")
      (progn (tp64-id-test out x tmp (li-host-id s layout) layout)
             (tp64-layout-branch out false (dl-truth (ci-first info 1))) out))))
(defun tp64-id-literal ((s node) (dest node) (item node)) node
  (let* ((descriptor (ci-two (ci-keyword s "dword") (ci-two (ci-keyword s "layout-id") (at item 1))))
         (pair (il64-register s descriptor)))
    (if (ci-ok s) (en-instruction s dest "load-id-label" (two "args" (at item 0) (ci-cdr pair))) (ci-nil))))
(defun tp64-load-layout ((s node) (dest node) (item node)) node
  (let ((tn (vt-call s "emit-constant" 1 (at item 1) (ci-nil))))
    (if (and (ci-ok s) (tn-valid? tn) (integer? (get tn 17)))
      (en-instruction s dest "load-constant" (two "args" (at item 0) (iv-num (shl (pos (at tn 17)) 3))))
      (ci-bad s "layout constant TN"))))
