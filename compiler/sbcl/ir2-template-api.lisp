; SBCL 2.6.11 src/compiler/ir2tran.lisp, CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun it-args ((s node) (call node) (block node) (args node) (template node)) node
  (it-reference-args s args template
    (lambda ((v node)) node
      (if (ir-kind? (at v 6) "sb-c::ir2-lvar") (it-lvar-tn s call block v (at v 6))
        (ci-type-error s "unannotated argument")))
    (lambda ((v node)) node (lt-type s v))
    (lambda ((v node)) node (dl-primary (ir-value-call s "lvar-value" v (ci-nil))))))
(defun it-template-results ((s node) (call node) (v node) (rtypes node)) node
  (let ((info (if (ir-lvar? v) (at v 6) (ci-nil))))
    (if (and (ir-kind? info "sb-c::ir2-lvar") (= (ci-kw (at info 1)) "fixed")
             (it-matching-results? s (at info 3) rtypes))
      (at info 3) (it-locations s v (it-derived-results s (at call 7) rtypes) call))))
; IR2-CONVERT-CONDITIONAL-RESULT. Both VOPs must share one mutable
; flags cell so late changes by the comparison generator reach the move.
(defun it-conditional-result ((s node) (call node) (block node) (template node)
                              (args node) (info node) (v node)) node
  (let* ((flags (ci-cdr (at template 4))) (flagged (ci-pair flags)) (extra (ci-pack s info))
         (marker (if flagged (ib-flags flags) (as-label (ci-nil)))))
    (if (/= (pos (at template 11)) (+ (size extra) (if flagged 0 2)))
      (ci-bad s "conditional result information count")
      (let* ((results (it-locations s v (ci-one (ci-yes)) (ci-nil)))
             (writes (tn-chain s (ci-pack s results) false true (ci-nil)))
             (test-info (if flagged (dl-suffix (add extra marker) 0) (dl-pair marker (dl-pair (ci-nil) info)))))
        (ib-emit s call block template args test-info)
        (when (ci-ok s)
          (let* ((move0 (mi64-template s flagged))
                 (reads (if flagged
                          (tn-chain s (two "args" (vt-call s "emit-constant" 1 (ci-yes) (ci-nil))
                                                     (vt-call s "emit-constant" 1 (ci-nil) (ci-nil))) false false (ci-nil))
                          (ci-nil)))
                 (packet (add (add (add (two "args" call block) move0) reads) writes)))
            (when (ci-ok s)
              (ve-template-call s (add (add packet (ci-nil)) (ci-one marker)) true)
              (when (ci-ok s) (it-result s call block results v) (progn0)))))
        (node "values")))))
(defun it-convert-template ((s node) (call node) (block node)) node
  (let ((template (at call 13)) (v (at call 8))
        (operands (if (= (tg-name call) "sb-c::%%primitive") (ci-cdr (at call 10)) (at call 10))))
    (cond ((not (ir-kind? template "sb-c::vop-info")) (ci-type-error s "COMBINATION-INFO template"))
          ((not (ci-null (at template 6))) (ci-bad s "unexpected variable results"))
          ((vp-conditional? (at template 4))
           (let ((packet (it-args s call block operands template)))
             (cond ((not (ci-ok s)) (ci-nil))
                   ((and (ir-lvar? v) (ir-kind? (at v 1) "sb-c::cif")
                         (not (ci-pair (at v 3))) (ir-immediate? v call false))
                    (ib-conditional s call block template (at packet 0) (at packet 1) (at v 1) false))
                   (else (it-conditional-result s call block template (at packet 0) (at packet 1) v)))))
          (else
           (let* ((packet (it-args s call block operands template))
                  (info (at packet 1)) (n (size (ci-pack s info))))
             (when (and (ci-ok s) (/= n (pos (at template 11)))) (ci-bad s "template info arity") (progn0))
             (when (ci-ok s)
               (let* ((results (it-template-results s call v (at template 4)))
                      (refs (tn-chain s (ci-pack s results) false true (ci-nil)))
                      (args (add (add (add (two "args" call block) template) (at packet 0)) refs)))
                 (when (ci-ok s)
                   (ve-template-call s (add (add args (ci-nil)) info) true)
                   (when (ci-ok s) (it-result s call block results v) (progn0)))))
             (node "values"))))))
