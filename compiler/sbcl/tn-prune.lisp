; SBCL src/compiler/tn.lisp DELETE-UNREFERENCED-TNS. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun tp-used? ((tn node) (aliases node)) bool
  (and (tn-valid? tn) (/= (ci-kw (at tn 2)) "unused")
       (or (tn-ref? (at tn 7)) (tn-ref? (at tn 8))
           (ci-has " component environment " (ci-kw (at tn 2)))
           (found (ci-get aliases (get tn 1))))))
(defun tp-prune ((s node) (ic node) (slot i64) (aliases node)) unit
  (let ((p (dl-box (at ic slot))) (prev (dl-box (ci-nil))))
    (while (and (tn-valid? (at p 0)) (ci-budget s))
      (let* ((tn (at p 0)) (next (at tn 6)) (kind (ci-kw (at tn 2))))
        (if (or (tp-used? tn aliases) (and (= kind "specified-save") (tp-used? (at tn 15) aliases)))
          (set-at! prev 0 tn)
          (progn
            (if (ci-null (at prev 0)) (set-at! ic slot next) (set-at! (at prev 0) 6 next))
            (set-at! tn 17 (ci-nil))
            (when (and (= kind "debug-environment") (ir-kind? (at tn 19) "sb-c::environment"))
              (let ((env (at (at tn 19) 5)))
                (set-at! env 7 (se-delq1 s tn (at env 7)))))))
        (set-at! p 0 next)))))
(defun tp-delete ((s node) (ic node)) node
  (let ((aliases (ci-table 63)))
    (tp-prune s ic 13 aliases)
    (let ((p (dl-box (at ic 13))))
      (while (and (tn-valid? (at p 0)) (ci-budget s))
        (let ((tn (at p 0)))
          (ci-put aliases (get (at tn 15) 1) (node "t")) (set-at! p 0 (at tn 6)))))
    (fold (i 2 5) (k 0) (tp-prune s ic i aliases) k) (node "values")))
