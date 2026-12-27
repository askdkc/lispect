; SBCL src/compiler/{early-c,ir1util,main}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; The host's similarity table uses EQUAL (src/compiler/dump.lisp).
(defun in-create ((s node)) node
  (let ((ns (tn-record "sb-c::ir1-namespace" 4)) (args (node "args")))
    (set-at! ns 1 (cf-hash-create s args "eq"))
    (set-at! ns 2 (cf-hash-create s args "equal"))
    (set-at! ns 3 (cf-hash-create s args "eql"))
    (set-at! ns 4 (cf-hash-create s args "equal")) ns))
(defun in-intern ((s node) (ns node) (value node) (create (fn (node) node))) node
  (let* ((table (at ns 3)) (old (cf-hash-value s table value)))
    (if (found old) old (cf-hash-set s table value (funcall create value)))))
(defun in-without-component ((s node) (refs node) (c node)) node
  (let ((p (dl-box refs)) (keep (node "args")))
    (while (and (ci-more p) (ci-budget s))
      (let* ((ref (ci-pop p)) (b (ir-node-block ref)))
        (unless (and (ir-block? b) (same-node? (at b 15) c))
          (push! keep ref))))
    (dl-suffix keep 0)))
(defun in-clear-table ((s node) (table node) (c node)) unit
  (each (at table 0) (lambda ((bucket node)) unit
    (each bucket (lambda ((entry node)) unit
      (let ((leaf (at entry 0)))
        (cond ((not (found leaf)) (progn0))
              ((ci-null c)
               (when (ir-kind? leaf "sb-kernel::constant") (set-at! leaf 7 (ci-nil))))
              ((cf-structure-instance? s leaf "sb-c::leaf")
               (set-at! leaf 6 (in-without-component s (at leaf 6) c))
               (when (cf-structure-instance? s leaf "sb-c::basic-var")
                 (set-at! leaf 8 (in-without-component s (at leaf 8) c))))
              (else (progn0)))))))))
(defun in-clear ((s node) (ns node) (c node)) node
  (in-clear-table s (at ns 1) c)
  (unless (ci-null c) (in-clear-table s (at ns 2) c))
  (in-clear-table s (at ns 3) c)
  (node "values"))
(defun in-reset ((ns node)) node
  (fold (i 1 5) (last (ci-nil))
    (let ((table (at ns i)))
      (set-at! table 0 (ci-table 255)) (move (at table 1) 0) table)))
