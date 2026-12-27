; SBCL 2.6.11 src/compiler/{stack,ltn,ir2tran}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun dx-annotate ((s node) (x node) (pt node) (make (fn () node))) node
  (let ((v (at x 9)) (b (ir-node-block x)))
    (when (and (ir-lvar? v) (ci-null (at v 6)))
      (let ((info (lt-lvar s pt)) (ic (at (at b 15) 13)))
        (set-at! ic 9 (node "t")) (set-at! v 1 x)
        (set-at! info 1 (ci-keyword s "stack"))
        (set-at! info 3 (ci-one (funcall make))) (set-at! v 6 info)))
    (ci-nil)))
(defun dx-node ((s node) (x node)) node
  (cond ((ir-kind? x "sb-c::cdynamic-extent") x)
        ((ir-kind? x "sb-c::enclose") (if (ci-null (at x 8)) (ci-car (at x 9)) (at x 8)))
        ((and (cf-structure-instance? s x "sb-c::valued-node") (ir-lvar? (at x 8))) (at (at x 8) 5))
        (else (ci-nil))))
(defun dx-suffix ((xs node) (item node)) node
  (let ((p (dl-box xs)))
    (while (and (ci-more p) (not (same-node? (ci-car (at p 0)) item))) (ci-next p)) (at p 0)))
(defun dx-coalesce ((s node) (x node) (extent node) (stack node)) unit
  (let ((p (dl-box (fn-enclosing s x))) (v (at extent 9)))
    (while (and (ir-kind? (at p 0) "sb-c::cleanup") (ci-budget s))
      (let* ((cup (at p 0)) (mess (at cup 2)))
        (cond ((or (ci-null mess) (same-node? mess extent)) (set-at! p 0 (ci-nil)))
              (else
               (when (and (= (ci-kw (at cup 1)) "dynamic-extent") (ir-kind? mess "sb-c::cdynamic-extent"))
                 (let ((old (at mess 9)))
                   (when (and (ir-lvar? old) (not (same-node? old v)) (vp-member? (dx-suffix stack old) v))
                     (set-at! (at old 6) 1 (ci-keyword s "unused")) (set-at! mess 9 v))))
               (set-at! p 0 (fn-enclosing s mess))))))))
(defun dx-save ((s node) (x node) (b node) (v node)) unit
  (let ((ic (at (at b 15) 13)) (save (ir-node "sb-c::combination" 17 13 (at x 5) (at x 6))))
    (unless (vp-member? (at ic 10) b) (set-at! ic 10 (dl-pair b (at ic 10))))
    (set-at! save 13 (node "dynamic-extent-start"))
    (ir-insert-before s x save)
    (when (ci-ok s) (ir-use-lvar s save v true) (progn0))))
(defun dx-walk ((s node) (b node) (incoming node)) node
  (when (ci-null (at b 16))
    (set-at! b 16 (node "t"))
    (let ((stack (dl-box incoming)) (succ (dl-box (at b 3))))
      (bw-nodes s b (lambda ((x node)) unit
        (let ((extent (dx-node s x)))
          (when (ir-kind? extent "sb-c::cdynamic-extent")
            (let ((v (at extent 9)))
              (cond ((or (ci-null v) (same-node? (ci-car (at stack 0)) v)) (progn0))
                    ((vp-member? (at stack 0) v)
                     (when (or (ir-kind? x "sb-c::enclose") (ir-kind? x "sb-c::combination"))
                       (dx-coalesce s x extent (at stack 0))))
                    (else (dx-save s x b v) (set-at! stack 0 (dl-pair v (at stack 0)))))))
          (when (and (ir-kind? x "sb-c::entry") (ir-kind? (at x 8) "sb-c::cleanup"))
            (let ((p (dl-box (at (at x 8) 3))))
              (while (and (ci-more p) (ci-budget s))
                (dx-walk s (at (ci-pop p) 3) (at stack 0))))))))
      (while (and (ci-more succ) (ci-budget s)) (dx-walk s (ci-pop succ) (at stack 0)))))
  (node "values"))
(defun dx-prepare ((s node) (c node)) unit
  (ir-clear-flags s c)
  (let ((p (dl-box (at (at c 3) 3))))
    (while (and (ci-more p) (ci-budget s))
      (let* ((b (ci-pop p)) (start (at (at b 4) 2)))
        (when (ir-kind? start "sb-kernel::bind")
          (let ((extents (dl-box (at (at start 7) 25))))
            (while (and (ci-more extents) (ci-null (at b 16)) (ci-ok s))
              (when (dl-truth (at (ci-pop extents) 9)) (dx-walk s b (ci-nil)) (progn0)))))))))
; The cleanup IR holds direct LVAR references. Mark the producers that
; actually need to capture CSP, as the upstream constant REF test does.
(defun dx-used ((v node)) unit
  (let ((p (dl-box (tg-uses v))))
    (while (ci-more p)
      (let ((x (ci-pop p)))
        (when (and (ir-kind? x "sb-c::combination") (= (get x 13) "dynamic-extent-start"))
          (set-tag! (at x 13) "save-stack-pointer"))))))
(defun dx-mark ((op node)) unit
  (dx-used (at op 0))
  (when (= (tag op) "nip")
    (let ((p (dl-box (at op 2)))) (while (ci-more p) (dx-used (ci-pop p))))))
