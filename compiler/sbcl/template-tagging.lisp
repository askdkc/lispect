; SBCL 2.6.11 src/compiler/tn.lisp TEMPLATE-TAGGING and
; meta-vmdef.lisp FILL-TEMPLATE-TAGGING. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun tt-free? ((cost node) (index i64)) bool
  (and (< index (size cost)) (= (get cost index) "0")))
(defun tt-mask ((cost node)) i64
  (+ (if (or (tt-free? cost 4) (tt-free? cost 0)) 1 0)
     (if (or (tt-free? cost 2) (tt-free? cost 21) (tt-free? cost 22)) 2 0)))
(defun tt-tag ((s node) (sym node)) i64
  (cond ((ci-null sym) 0) ((= (ci-kw sym) "tagged") 1) ((= (ci-kw sym) "untagged") 2)
        (else (ci-type-error s "explicit operand tagging") 0)))
(defun tt-position ((s node) (index node) (value i64) (i i64)) unit
  (unless (= value 0)
    (set-at! index 0 (dl-add (at index 0) (dl-scale (iv-num value) 2 (* i 2))))))
(defun tt-group ((s node) (v node) (results bool) (specified node)) i64
  (let* ((types (dl-box (if results (ci-nil) (at v 3))))
         (costs (dl-box (at v (if results 15 14))))
         (overrides (dl-box (ci-first specified (if results 1 0)))) (manual (ci-pair specified))
         (bits (dl-box (iv-num 0))) (summary (iv-num 0)) (i (iv-num 0)))
    (while (and (ci-ok s) (if results (or (ci-more costs) (ci-more overrides)) (ci-more types)))
      (let ((ty (ci-pop types)))
        (unless (= (ci-kw (ci-car ty)) "constant")
          (let* ((cost (ci-pop costs)) (mask (tt-mask cost))
                 (related (or results (tg-related? v (pos i)))))
            (when (and related (not (ci-null cost)) (or results (/= mask 3)))
              (move summary (logior (pos summary) mask)))
            (cond (manual (tt-position s bits (tt-tag s (ci-pop overrides)) (pos i)))
                  ((and related (not (ci-null cost)))
                   (tt-position s bits (cond ((= mask 3) 0) ((= mask 1) 1) (else 2)) (pos i)))
                  (else (progn0))))))
      (move i (+ 1 (pos i))))
    (set-at! v (if results 39 38) (at bits 0))
    (if (= (pos summary) 3) 0 (pos summary))))
(defun tt-template ((s node) (v node) (specified node)) node
  (let ((args (tt-group s v false specified)) (results (tt-group s v true specified)))
    (cond ((and (not (ci-null specified)) (not (ci-pair specified))) specified)
          ((and (/= args 0) (/= results 0) (/= args results)) (ci-nil))
          ((or (= args 1) (= results 1)) (ci-keyword s "tagged"))
          ((or (= args 2) (= results 2)) (ci-keyword s "untagged"))
          (else (ci-nil)))))
(defun tt-fill ((s node) (v node) (specified node)) node
  (let ((kind (tt-template s v specified))) (set-at! v 37 kind) kind))
