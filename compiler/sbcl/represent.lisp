; SBCL 2.6.11 src/compiler/represent.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; A MOVE read is charged at the destination's move-cost vector. A
; write is charged using the candidate class as the destination.
(defun rp-operand ((s node) (ref node) (write bool)) node
  (let* ((op (at ref 5)) (info (at op 1)) (p (dl-box (at op (if write 6 5))))
         (cost (dl-box (at info (if write 15 14)))))
    (while (and (ci-more cost) (tn-ref? (at p 0)) (not (same-node? (at p 0) ref)) (ci-budget s))
      (ci-next cost) (set-at! p 0 (at (at p 0) 7)))
    (if (ci-more cost) (ci-car (at cost 0)) (at info (if write 17 16)))))
(defun rp-add ((s node) (numbers node) (scs node) (costs node) (row node) (other node) (write bool)) unit
  (each scs (lambda ((id node)) unit
    (let* ((n (pos id)) (move0 (not (ci-null other)))
           (source (if (and move0 write) (pos (at other 2)) n))
           (prices (cond ((not move0) row) (write (at (at numbers n) 13)) (else (at other 13))))
           (price (if (and (>= source 0) (< source (size prices))) (at prices source) (ci-nil))))
      (cond ((integer? (tag price)) (set-at! costs n (iv-num (+ (pos (at costs n)) (pos price)))))
            (move0 (progn0))
            (else (ci-error s "error" "missing VOP representation cost") (progn0)))))))
(defun rp-costs ((s node) (numbers node) (tn node) (scs node) (costs node) (write bool)) unit
  (let ((p (dl-box (at tn (if write 8 7)))))
    (while (and (tn-ref? (at p 0)) (ci-budget s))
      (let* ((ref (at p 0)) (op (at ref 5)) (info (if (ve-vop? op) (at op 1) (ci-nil))))
        (if (not (ir-kind? info "sb-c::vop-info")) (progn (ci-type-error s "TN reference VOP") (progn0))
          (let ((name (ci-name (at info 1))))
            (cond ((and (/= (ci-kw (at tn 2)) "constant") (ci-has " set type-check-error " name)) (progn0))
                  ((= name "move")
                   (let* ((pair (at op (if write 5 6))) (sc (at (at pair 1) 16)))
                     (unless (ci-null sc) (rp-add s numbers scs costs (ci-nil) sc write))))
                  (else (rp-add s numbers scs costs (rp-operand s ref write) (ci-nil) write)))))
        (set-at! p 0 (at ref 3))))))
(defun rp-minimum ((scs node) (costs node)) node
  (let ((best (two "values" (ci-nil) (ci-nil))))
    (each scs (lambda ((id node)) unit
      (let ((n (pos id)) (winner (at best 0)))
        (cond ((or (ci-null winner) (< (pos (at costs n)) (pos (at costs (pos winner)))))
               (set-at! best 0 id) (set-at! best 1 (node "t")))
              ((= (pos (at costs n)) (pos (at costs (pos winner)))) (set-at! best 1 (ci-nil)))
              (else (progn0))))))
    best))
(defun rp-select ((s node) (numbers node) (tn node) (scs node) (costs node)) node
  (each scs (lambda ((id node)) unit
    (if (and (ca-subscript? id (iv-num (size numbers))) (< (pos id) (size costs)) (not (ci-null (at numbers (pos id)))))
      (set-at! costs (pos id) (iv-num 0)) (progn (ci-type-error s "storage class number") (progn0)))))
  (when (ci-ok s) (rp-costs s numbers tn scs costs false) (rp-costs s numbers tn scs costs true))
  (if (ci-ok s) (rp-minimum scs costs) (two "values" (ci-nil) (ci-nil))))
(defun rp-pass ((s node) (numbers node) (first node) (costs node) (unique bool) (install (fn (node node) unit))) unit
  (let ((p (dl-box first)))
    (while (and (tn-valid? (at p 0)) (ci-budget s))
      (let ((tn (at p 0)))
        (when (ci-null (at tn 16))
          (let* ((pt (at tn 3)) (scs (if (ir-kind? pt "sb-c::primitive-type") (ci-pack s (at pt 2)) (node "args"))))
            (cond ((= (size scs) 0) (ci-type-error s "TN without possible representations") (progn0))
                  ((= (size scs) 1) (funcall install tn (at scs 0)))
                  (else
                    (let ((choice (rp-select s numbers tn scs costs)))
                      (when (and (ci-ok s) (or (not unique) (dl-truth (at choice 1))))
                        (funcall install tn (at choice 0))))))))
        (set-at! p 0 (at tn 6))))))
(defun rp-choose ((s node) (ic node) (numbers node) (install (fn (node node) unit))) node
  (let ((costs (fold (i 0 (size numbers)) (out (node "costs")) (add out (iv-num 0))))
        (p (dl-box (at ic 13))))
    (rp-pass s numbers (at ic 2) costs true install)
    (rp-pass s numbers (at ic 2) costs false install)
    (rp-pass s numbers (at ic 5) costs false install)
    (while (and (tn-valid? (at p 0)) (ci-budget s))
      (let ((tn (at p 0)))
        (set-at! tn 16 (at (at tn 15) 16)) (set-at! p 0 (at tn 6))))
    (node "values")))
