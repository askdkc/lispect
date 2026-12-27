; SBCL src/compiler/{gtn,ltn,node}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun rt-install ((s node)) unit
  (vp-record s "tail-set" "tail-set-" "funs type recursive-type optimistic-type optimistic-changes info" " ")
  (vp-record s "return-info" "return-info-" "kind count primitive-types types locations" " ")
  (xm-private s "sb-c" "returns" "make-tail-set make-return-info xep-p unboxed-specialized-return-p
    use-standard-returns return-info-for-set assign-return-locations assign-returns
    annotate-unknown-values-lvar annotate-fixed-values-lvar ltn-annotate-casts ltn-analyze-return ltn-analyze-returns"))
(defun rt-decide ((s node) (tails node)) node
  (rt-standard s tails
    (lambda ((f node)) bool
      (let ((info (vg-info-for s (at f 3))))
        (and (fi-valid? info) (/= (logand (pos (at info 1)) 65536) 0)
             (= (logand (pos (at f 2)) 256) 0))))
    (lambda ((f node)) bool (>= (ls-quality s (at f 20) 5) 2))))
(defun rt-describe ((s node) (tails node)) node
  (rt-for-set s tails (rt-decide s tails)
    (lambda ((ty node)) node (vp-resolve s ty))
    (lambda ((pt node) (state node) (raw bool)) node
      (if raw (al-fixed-tn s pt state) (ve-allocate s pt (ci-nil) (ci-nil) (ci-yes) false)))))
(defun rt-assign ((s node) (fun node)) node
  (let ((tails (at fun 27)))
    (if (not (ir-kind? tails "sb-c::tail-set")) (ci-type-error s "lambda tail set")
      (progn
        (when (ci-null (at tails 6)) (set-at! tails 6 (rt-describe s tails)))
        (when (and (ci-ok s) (rt-xep? fun) (not (ci-null (at fun 21)))
                   (= (ci-kw (at (at tails 6) 1)) "fixed"))
          (ci-error s "error" "fixed return convention on external entry") (progn0))
        (node "values")))))
(defun rt-annotate ((s node) (v node) (pts node) (types node) (unknown bool)) node
  (if unknown
    (rt-annotate-unknown s v (ci-two (al-stack s (dl-truth types)) (al-stack s (dl-truth pts))))
    (rt-annotate-fixed s v pts types (lambda ((pt node)) node
      (ve-allocate s pt (ci-nil) (ci-nil) (ci-yes) (ci-null pt)))))
  (when (ci-ok s) (rt-casts s v) (progn0)) (node "values"))
(defun rt-casts ((s node) (v node)) node
  (let ((p (dl-box (tg-uses v))) (info (at v 6)))
    (while (and (ci-more p) (ci-budget s))
      (let ((x (ci-pop p)))
        (when (cf-structure-instance? s x "sb-alien::cast")
          (let ((inner (at x 11)))
            (cond ((not (ir-kind? info "sb-c::ir2-lvar")) (ci-type-error s "unannotated CAST") (progn0))
                  ((= (ci-kw (at info 1)) "unknown") (rt-annotate s inner (ci-nil) (ci-nil) true) (progn0))
                  ((= (ci-kw (at info 1)) "fixed")
                   (let* ((spec (if (ci-null (at inner 2)) (lt-type s inner) (at inner 2)))
                          (types (ci-pack s (at (rt-values s spec) 0)))
                          (count (size (ci-pack s (at info 3)))) (pts (node "args")) (args (node "args")))
                     (fold (i 0 count) (k 0)
                       (let ((ty (if (< i (size types)) (at types i) (ci-cl-symbol s "null"))))
                         (push! pts (vp-resolve s ty)) (push! args ty)) k)
                     (rt-annotate s inner (dl-suffix pts 0) (dl-suffix args 0) false) (progn0)))
                  (else (ci-unsupported s "CAST value convention") (progn0)))))))
    (node "values")))
(defun rt-analyze-return ((s node) (x node)) node
  (let* ((fun (at x 7)) (v (at x 8)) (tails (if (ir-kind? fun "sb-c::clambda") (at fun 27) (ci-nil)))
         (info (if (ir-kind? tails "sb-c::tail-set") (at tails 6) (ci-nil))))
    (cond ((not (and (ir-lvar? v) (ir-kind? info "sb-c::return-info"))) (ci-type-error s "return info"))
          ((/= (ci-kw (at info 2)) "unknown") (rt-annotate s v (at info 3) (at info 4) false))
          (else
           (let ((p (dl-box (tg-uses v))) (signature (dl-box (missing))) (unknown (missing)))
             (while (and (ci-more p) (ci-budget s))
               (let ((use (ci-pop p)))
                 (unless (and (/= (logand (pos (at use 2)) 2) 0)
                              (cf-structure-instance? s use "sb-c::basic-combination")
                              (ci-has " local full " (ci-kw (at use 13))))
                   (let ((ty (at use 7)))
                     (if (found (at signature 0))
                       (unless (ci-equal s (at signature 0) ty) (set-tag! unknown "yes"))
                       (set-at! signature 0 ty))))))
             (let ((values0 (rt-values s (if (and (found (at signature 0)) (not (found unknown)))
                                            (at signature 0) (ci-nil)))))
               (if (= (ci-kw (at values0 1)) "unknown") (rt-annotate s v (ci-nil) (ci-nil) true)
                 (let ((pts (node "args")))
                   (each (ci-pack s (at values0 0)) (lambda ((ty node)) unit (push! pts (vp-resolve s ty))))
                   (rt-annotate s v (dl-suffix pts 0) (at values0 0) false)))))))))
(defun rt-component ((s node) (c node) (assign bool)) node
  (let ((p (dl-box (at c 6))))
    (while (and (ci-more p) (ci-budget s))
      (let ((fun (ci-pop p)))
        (if assign (rt-assign s fun)
          (if (ci-null (at fun 21)) (ci-nil) (rt-analyze-return s (at fun 21))))))
    (ci-nil)))
(defun rt-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "make-tail-set") (= n 1)) (rt-tail x (ci-cl-symbol s "*")))
        ((and (= op "make-return-info") (or (= n 4) (= n 5))) (rt-info x y z (at args 3) (ci-arg args 4)))
        ((and (= op "xep-p") (= n 1) (cf-structure-instance? s x "sb-c::functional")) (dl-bool (rt-xep? x)))
        ((and (= op "unboxed-specialized-return-p") (= n 1)) (rt-specialized s x))
        ((and (= op "use-standard-returns") (= n 1) (ir-kind? x "sb-c::tail-set")) (rt-decide s x))
        ((and (= op "return-info-for-set") (= n 1) (ir-kind? x "sb-c::tail-set")) (rt-describe s x))
        ((and (= op "assign-return-locations") (= n 1) (ir-kind? x "sb-c::clambda")) (rt-assign s x))
        ((and (= n 1) (ir-component? x) (ci-has " assign-returns ltn-analyze-returns " op))
         (rt-component s x (= op "assign-returns")))
        ((and (= n 1) (= op "ltn-analyze-return") (ir-kind? x "sb-c::creturn")) (rt-analyze-return s x))
        ((and (= n 1) (= op "ltn-annotate-casts") (ir-lvar? x)) (rt-casts s x))
        ((and (ir-lvar? x) (>= n 1) (<= n 3) (= op "annotate-unknown-values-lvar")) (rt-annotate s x y z true))
        ((and (ir-lvar? x) (>= n 2) (<= n 3) (= op "annotate-fixed-values-lvar")) (rt-annotate s x y z false))
        (else (ci-type-error s op))))
