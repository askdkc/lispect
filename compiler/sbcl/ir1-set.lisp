; SBCL 2.6.11 src/compiler/{node,ir1-translators}.lisp SETQ-VAR.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun tr-assignment-ok? ((s node) (var node) (v node)) bool
  (let ((type (at var 4)) (value (ir-ref-value (at v 3))))
    (or (= (ci-key type) "t") (same-node? type (lt-type s v))
        (and (found value) (cf-type s value type))
        (let ((src (ix-lvar s v)) (dst (ix-integer type)))
          (and (found src) (found dst)
               (or (ci-null (at dst 0)) (and (dl-number? (at src 0)) (>= (dl-cmp (at src 0) (at dst 0)) 0)))
               (or (ci-null (at dst 1)) (and (dl-number? (at src 1)) (<= (dl-cmp (at src 1) (at dst 1)) 0))))))))
(defun tr-setq-var ((s node) (start node) (next node) (v node) (var node) (form node)) node
  (let ((edge (tr-edge s)) (value (ir-lvar (ci-nil))))
    (tr-convert s start edge value form)
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (tr-assignment-ok? s var value)) (ci-unsupported s "assignment needs a runtime type check"))
          (else
           (let ((x (ir-new s "make-set" (two "args" var value) 2 var value (ci-nil)))
                 (bits (pos (at var 2))))
             (when (ci-ok s)
               (set-at! value 1 x)
               (set-at! x 7 (dl-pair (ci-cl-symbol s "values") (ci-two (lt-type s value) (ci-cl-symbol s "&optional"))))
               (when (or (ir-lvar? v) (= (logand bits 24) 0))
                 (set-at! var 2 (iv-num (logior (logand bits -25) (if (ir-lvar? v) 16 8)))))
               (set-at! var 8 (dl-pair x (at var 8)))
               (ir-link-node s x edge) (ir-continuation s x next v) (progn0))
             x)))))
(defun tr-setq ((s node) (start node) (next node) (v node) (args node) (env node)) node
  (let ((items (ci-pack s args)) (edge (dl-box start)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= (size items) 0) (in-reference s start next v (ci-nil)))
          ((/= (rem (size items) 2) 0) (ci-bad s "odd number of arguments to SETQ"))
          (else
           (fold (i 0 (/ (size items) 2)) (answer (ci-nil))
             (if (not (ci-ok s)) answer
               (let* ((index (* i 2)) (name (at items index)) (local (tr-lookup (at env 2) name))
                      (leaf (if (ci-null local) (gv-free-var s name) local))
                      (final (= (+ index 2) (size items))) (out (if final next (tr-edge s))))
                 (cond ((not (ci-ok s)) (ci-nil))
                       ((or (ir-kind? leaf "sb-c::lambda-var") (ir-kind? leaf "sb-c::global-var"))
                        (let ((node0 (tr-setq-var s (at edge 0) out (if final v (ci-nil)) leaf (at items (+ index 1)))))
                          (set-at! edge 0 out) node0))
                       ((ir-kind? leaf "sb-kernel::constant") (ci-error s "program-error" "assignment to constant"))
                       (else (ci-unsupported s "SETQ of symbol macro"))))))))))
