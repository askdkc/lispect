; SBCL 2.6.11 src/compiler/generic/utils.lisp REMOVE-MOVES,
; STACK-CONSED-P and REQUIRE-GENGC-BARRIER-P. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun mb-writer ((tn node)) node
  (let ((ref (if (tn-valid? tn) (at tn 8) (ci-nil))))
    (if (and (tn-ref? ref) (ci-null (at ref 3)) (ve-vop? (at ref 5))) (at ref 5) (ci-nil))))
(defun mb-source ((s node) (x node)) node
  (let ((seen (node "seen")) (p (dl-box x)) (done (missing)))
    (while (and (not (found done)) (ci-budget s))
      (let* ((tn (at p 0)) (op (mb-writer tn)))
        (if (and (cy-move? op) (tn-ref? (at op 5))
                 (not (fold (i 0 (size seen)) (yes false) (or yes (same-node? tn (at seen i))))))
          (progn (push! seen tn) (set-at! p 0 (at (at op 5) 1)))
          (set-tag! done "yes"))))
    (at p 0)))
(defun mb-name ((op node)) str
  (if (and (ve-vop? op) (ir-kind? (at op 1) "sb-c::vop-info")) (ci-name (at (at op 1) 1)) ""))
(defun mb-stack? ((s node) (tn node)) bool
  (let* ((op (mb-writer (mb-source s tn))) (name (mb-name op)))
    (or (ci-has " allocate-vector-on-stack fixed-alloc-to-stack " name)
        (and (= name "fixed-alloc") (dl-truth (ci-first (at op 9) 4)))
        (and (ci-has " splat-word splat-small splat-any splat " name) (tn-ref? (at op 5))
             (= (mb-name (mb-writer (mb-source s (at (at op 5) 1)))) "allocate-vector-on-stack")))))
(defun mb-immediate? ((value node)) bool
  (and (found value) (or (ci-null value) (= (tag value) "t") (= (tag value) "char")
                         (= (tag value) "single") (sx-fixnum? value))))
(defun mb-pointer? ((s node) (ref node)) bool
  (let* ((tn (at ref 1)) (sc (mv-sc tn)) (leaf (at tn 5)) (ty (at ref 11)))
    (not (or (ci-has " any-reg zero " sc) (mb-stack? s tn)
             (and (= sc "immediate") (ir-kind? leaf "sb-kernel::constant") (mb-immediate? (at leaf 8)))
             (ci-has " character base-char standard-char fixnum bit boolean single-float " (ci-key ty))
             (and (= (ci-key (ci-car ty)) "eql") (mb-immediate? (ci-first ty 1)))
             (ci-has " make-unbound-marker move-from-fixnum+1 move-from-fixnum-1 " (mb-name (mb-writer tn)))))))
(defun mb-required? ((s node) (object node) (refs node)) bool
  (cond ((= (tag refs) "t") true)
        ((mb-stack? s object) false)
        ((ci-null refs) true)
        (else
         (let ((p (dl-box refs)))
           (while (and (tn-ref? (at p 0)) (ci-budget s) (not (mb-pointer? s (at p 0))))
             (set-at! p 0 (at (at p 0) 7)))
           (not (ci-null (at p 0)))))))
