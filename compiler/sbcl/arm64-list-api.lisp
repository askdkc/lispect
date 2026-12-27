; SBCL src/compiler/{ir2tran,arm64/alloc}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun ao64-list-template ((s node)) unit
  (let* ((name (ci-cl-symbol s "list")) (key "%generate:list") (v (tn-record "sb-c::vop-info" 39))
         (args (ch64-costs s "0 4 1 3 5" true false)) (out (ch64-costs s "0" false false)))
    (set-at! v 1 name) (set-at! v 5 (ci-cl-symbol s "*")) (set-at! v 4 (ci-one (ci-cl-symbol s "*")))
    (set-at! v 8 (ci-keyword s "fast-safe")) (set-at! v 9 (iv-num 0)) (set-at! v 11 (iv-num 2))
    (set-at! v 16 (at args 0)) (set-at! v 20 (at args 1))
    (set-at! v 15 (ci-one (at out 0))) (set-at! v 19 (ci-one (at out 1)))
    (set-at! v 21 (one "builtin" (node key))) (set-at! v 23 (iv-num 1)) (set-at! v 24 (iv-num 1))
    (set-at! v 25 (dl-vector (read-all "3887 0 0 0")))
    (set-at! v 26 (dl-vector (read-all "3 5 7 9 0 4 1 2 6 8")))
    (set-at! v 27 (dl-vector (read-all "1025")))
    (set-at! v 36 (iv-num -1)) (set-at! v 38 (iv-num 0)) (set-at! v 39 (iv-num 1))
    (ci-put (at s 18) key (one "list-generator" name))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") name v) (progn0)))
(defun ao64-list-install ((s node)) unit
  (ao64-list-template s)
  (ci-put (at s 18) "%list-ltn" (one "list-optimizer" (node "annotate")))
  (ci-put (at s 18) "%list-ir2" (one "list-optimizer" (node "convert")))
  (each (read-all "list list*") (lambda ((op node)) unit
    (let* ((name (ci-cl-symbol s (tag op))) (old (vg-info-for s name))
           (info (if (fi-valid? old) old (tn-record "sb-c::fun-info" 25))))
      (unless (fi-valid? old) (set-at! info 1 (iv-num 0)))
      (set-at! info 5 (one "builtin" (node "%list-ltn")))
      (set-at! info 6 (one "builtin" (node "%list-ir2")))
      (unless (fi-valid? old) (gd-write s name (iv-num 2) info) (progn0))))))
(defun ao64-list-emit ((s node) (vop node)) node
  (let* ((x (at vop 10)) (call (ir-kind? x "sb-c::combination"))
         (v (if call (at x 8) (ci-nil))) (dx (if (ir-lvar? v) (at v 5) (ci-nil)))
         (system (ao64-system? s (if call (at x 5) (ci-nil)))))
    (ao64-list s (ci-var s "sb-assem::*current-destination*") vop
               (if (and call (not (ci-null dx)) (= (ci-kw (at x 13)) "aligned-stack")) (at x 13) dx) system)))
(defun ao64-list-convert ((s node) (call node) (block node)) node
  (let* ((star (= (tg-name call) "list*")) (args (ci-pack s (at call 10)))
         (n (- (size args) (if star 1 0))) (v (at call 8)) (inputs (node "args")))
    (cond ((< n 1) (ci-bad s "LIST arity after canonicalization"))
          ((> n 4095) (ci-unsupported s "LIST requires full call beyond one GC page"))
          (else
           (each args (lambda ((arg node)) unit
             (when (ci-ok s) (push! inputs (it-lvar-tn s call block arg (at arg 6))))))
           (if (not (ci-ok s)) (ci-nil)
             (let* ((results (it-locations s v (ci-one (ci-cl-symbol s "list")) call))
                    (template (vp-ref s "template-or-lose" (ci-cl-symbol s "list")))
                    (data (add (two "args" call block) template)))
               (when (ci-ok s)
                 (push! data (tn-chain s inputs false false (ci-nil)))
                 (push! data (tn-reference (ci-car results) true))
                 (push! data (ci-nil)) (push! data (ci-two (dl-bool star) (iv-num n)))
                 (ve-template-call s data true) (progn0))
               (if (ci-ok s) (it-result s call block results v) (ci-nil))))))))
