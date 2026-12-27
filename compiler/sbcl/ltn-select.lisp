; SBCL 2.6.11 src/compiler/ltn.lisp and ir1util.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun lt-args-ok? ((s node) (template node) (call node) (check (fn (node node node) bool))) bool
  (let ((args (dl-box (at call 10))) (types (dl-box (at template 3))) (more (at template 5))
        (ok (node "yes")))
    (while (and (ci-more args) (found ok) (ci-budget s))
      (let* ((v (ci-pop args)) (fixed (ci-more types)) (spec (if fixed (ci-pop types) more)))
        (unless (and (not (ci-null spec)) (ir-lvar? v) (ir-kind? (at v 6) "sb-c::ir2-lvar")
                     (funcall check spec (at (at v 6) 2) (if fixed v (ci-nil))))
          (set-tag! ok ""))))
    (and (ci-ok s) (found ok) (ci-null (at types 0)) (ci-null (at args 0)))))
(defun lt-results-ok? ((s node) (template node) (ty node) (single bool) (check (fn (node node) bool))) bool
  (let ((types (at template 4)) (optional (if (> (size template) 29) (at template 29) (ci-nil))))
    (cond ((not (ci-null (at template 6))) (ci-bad s "variable results with :translate") false)
          ((/= (ci-key (ci-car ty)) "values") (or (ci-null types) (funcall check (ci-car types) ty)))
          ((and single (ci-pair optional) (/= (tag (ci-car optional)) "0")
                (= (size (ci-pack s optional)) (- (size (ci-pack s types)) 1)))
           (funcall check (ci-car types) (ci-first ty (if (= (ci-key (ci-first ty 1)) "&optional") 2 1))))
          (else
           (let ((actual (dl-box (ci-cdr ty))) (rs (dl-box types)) (ok (node "yes")))
             (while (and (ci-more rs) (found ok) (ci-budget s))
               (let ((spec (ci-pop rs)))
                 (unless (if (or (not (ci-more actual)) (= (ci-key (ci-car (at actual 0))) "&optional"))
                           (= (ci-key spec) "*") (funcall check spec (ci-pop actual)))
                   (set-tag! ok ""))))
             (and (ci-ok s) (found ok)))))))
(defun lt-fast? ((s node) (template node) (safety i64)) bool
  (let ((policy (ci-kw (at template 8))))
    (cond ((or (= policy "fast-safe") (= policy "safe")) true)
          ((= policy "fast") (= safety 0))
          (else (ci-bad s "invalid translation policy") false))))
; FUN-INFO-TEMPLATES is already ordered by cost. A matching tagged
; implementation may be retained alongside an untagged alternative.
(defun lt-select ((s node) (templates node) (safety i64) (usable (fn (node) bool))) node
  (let ((p (dl-box templates)) (first (dl-box (ci-nil))) (rejected (dl-box (ci-nil))))
    (while (and (ci-more p) (ci-null (at first 0)) (ci-budget s))
      (let ((v (ci-pop p)))
        (if (and (funcall usable v) (lt-fast? s v safety))
          (set-at! first 0 v) (set-at! rejected 0 v))))
    (when (and (not (ci-null (at first 0))) (ci-has " tagged commutative " (ci-kw (at (at first 0) 37))))
      (while (and (ci-more p) (not (ci-pair (at first 0))) (ci-budget s))
        (let ((v (ci-pop p)))
          (when (and (= (ci-kw (at v 37)) "untagged") (funcall usable v) (lt-fast? s v safety))
            (set-at! first 0 (ci-two (at first 0) v)) (set-at! rejected 0 (ci-nil))))))
    (two "values" (at first 0) (at rejected 0))))
