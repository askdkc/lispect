; SBCL 2.6.11 src/compiler/ir2opt.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; *2BLOCK-INFO* keys are IR2 blocks or assembler labels, compared by EQ.
(defun io-info ((s node) (table node) (b node)) node
  (let ((info (cf-hash-value s table b)))
    (if (found info) info (cf-hash-set s table b (dl-pair (ci-nil) (ci-nil))))))
(defun io-adjoin ((info node) (i i64) (b node)) unit
  (unless (vp-member? (at info i) b) (set-at! info i (dl-pair b (at info i)))))
(defun io-connect ((s node) (table node) (from node) (to node)) unit
  (if (not (and (ve-block? from) (ve-block? to)))
    (progn (ci-type-error s "IR2 flow endpoint") (progn0))
    (progn (io-adjoin (io-info s table to) 0 from)
           (io-adjoin (io-info s table from) 1 to))))
(defun io-last ((s node) (b node)) node
  (let ((cur (dl-box (at b 17))))
    (while (and (ve-block? (at cur 0)) (ve-block? (at (at cur 0) 2))
                (same-node? (at (at (at cur 0) 2) 1) b) (ci-budget s))
      (set-at! cur 0 (at (at cur 0) 2)))
    (at cur 0)))
(defun io-initialize ((s node) (table node) (c node)) node
  (let ((p (dl-box (at c 3))))
    (while (and (ir-block? (at p 0)) (ci-budget s))
      (let* ((b (at p 0)) (last (io-last s b)) (succ (dl-box (at b 3))) (cur (dl-box (at b 17))))
        (while (and (ci-more succ) (ci-ok s))
          (io-connect s table last (at (ci-pop succ) 17)))
        (while (and (not (same-node? (at cur 0) last)) (ci-budget s))
          (let ((next (at (at cur 0) 2)))
            (io-connect s table (at cur 0) next) (set-at! cur 0 next)))
        (set-at! p 0 (at b 6))))
    (set-at! p 0 (at (at c 3) 17))
    (while (and (ve-block? (at p 0)) (ci-budget s))
      (let ((b (at p 0)))
        (unless (ci-null (at b 17)) (cf-hash-set s table (at b 17) b) (progn0))
        (set-at! p 0 (at b 2))))
    (ci-nil)))
(defun io-update ((s node) (table node) (b node) (succ node)) node
  (let ((p (dl-box succ)) (targets (node "args")))
    ; Resolve the entire input before mutating predecessor lists.
    (while (and (ci-more p) (ci-ok s))
      (let* ((x (ci-pop p)) (target (if (ve-block? x) x (cf-hash-value s table x))))
        (if (ve-block? target) (push! targets target)
          (progn (ci-error s "error" "unknown IR2 label") (progn0)))))
    (when (ci-ok s)
      (let* ((info (io-info s table b)) (old (dl-box (ci-cdr info))))
        (while (ci-more old)
          (let ((link (io-info s table (ci-pop old))))
            (set-at! link 0 (se-delq1 s b (at link 0)))))
        (set-at! info 1 (dl-suffix targets 0))
        (each targets (lambda ((x node)) unit (io-adjoin (io-info s table x) 0 b)))))
    (ci-nil)))
