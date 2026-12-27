; SBCL 2.6.11 src/compiler/{dfo,ir1util,main}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Each frame retains the remaining successors until the postorder
; splice. An explicit stack avoids consuming native stack on long CFGs.
(defun df-visit ((s node) (start node) (head0 node) (mark bool)) node
  (let ((stack (dl-box (ci-nil))))
    (when (and (ci-null (at start 16)) (not (ir-marked? start)))
      (set-at! start 16 (node "t"))
      (set-at! stack 0 (ci-one (two "frame" start (at start 3)))))
    (while (and (ci-more stack) (ci-budget s))
      (let* ((frame (ci-car (at stack 0))) (b (at frame 0)) (succ (at frame 1)))
        (if (ci-pair succ)
          (let ((next (ci-car succ)))
            (set-at! frame 1 (ci-cdr succ))
            (when (and (ci-null (at next 16)) (not (ir-marked? next)))
              (set-at! next 16 (node "t"))
              (set-at! stack 0 (dl-pair (two "frame" next (at next 3)) (at stack 0)))))
          (progn
            (ci-next stack)
            (unless mark
              (ir-remove-dfo s b)
              (when (ci-ok s) (ir-add-dfo s b head0) (progn0)))))))
    (node "values")))
(defun df-number ((s node) (c node)) unit
  (let ((p (dl-box (at c 4))) (num (iv-num 0)))
    (while (and (ir-block? (at p 0)) (ci-budget s))
      (let ((b (at p 0)))
        (if (ci-null (at b 16)) (ir-queue-delete b)
          (progn (move num (+ (pos num) 1)) (set-at! b 1 (iv-num (pos num)))))
        (set-at! p 0 (at b 7))))))
(defun df-order ((s node) (c node) (mark bool) (live (fn (node) bool))) node
  (ir-clear-flags s c)
  (set-at! c 11 (ci-nil))
  (let ((head0 (at c 3)) (again (node "yes")))
    (while (and (found again) (ci-budget s))
      (set-tag! again "")
      (let ((p (dl-box (at head0 3))))
        (while (and (ci-more p) (not (found again)) (ci-ok s))
          (let ((b (ci-pop p)))
            (when (and (ci-null (at b 16)) (not (ir-marked? b)) (funcall live b))
              (df-visit s b head0 mark) (set-tag! again "yes")))))))
  (when (ci-ok s) (df-number s c))
  (node "values"))
(defun df-append ((s node) (xs node) (ys node)) node
  (if (ci-null xs) ys
    (let ((p (dl-box xs)))
      (while (and (ci-pair (ci-cdr (at p 0))) (ci-budget s)) (ci-next p))
      (when (ci-ok s) (set-at! (at p 0) 1 ys)) xs)))
(defun df-join ((s node) (new node) (old node)) node
  (cond ((or (same-node? new old) (not (se-eq (at new 2) (at old 2))))
         (ci-bad s "incompatible components"))
        (else
         (let* ((head0 (at new 3)) (tail (at new 4)) (a (at old 3)) (z (at old 4))
                (first (at a 6)) (last (at z 7)) (next (at head0 6)) (p (dl-box first)))
           (while (and (not (same-node? (at p 0) z)) (ci-budget s))
             (let ((b (at p 0)))
               (set-at! b 16 (ci-nil)) (set-at! b 15 new) (set-at! p 0 (at b 6))))
           (unless (same-node? first z)
             (set-at! head0 6 first) (set-at! first 7 head0)
             (set-at! next 7 last) (set-at! last 6 next))
           (set-at! a 6 z) (set-at! z 7 a)
           (fold (i 6 8) (k 0)
             (set-at! new i (df-append s (at old i) (at new i))) (set-at! old i (ci-nil)) k)
           (while (and (ci-pair (at z 2)) (ci-budget s))
             (let ((b (ci-car (at z 2)))) (ir-unlink-blocks s b z) (ir-link-blocks s b tail)))
           (while (and (ci-pair (at a 3)) (ci-budget s))
             (let ((b (ci-car (at a 3)))) (ir-unlink-blocks s a b) (ir-link-blocks s head0 b)))
           (node "values")))))
