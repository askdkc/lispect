; SBCL 2.6.11 src/code/type.lisp, LOW-GT-HIGH-P, FP-LOW-GT-HIGH-P,
; TYPEP-{INTEGER,RATIONAL,FLOAT} and NUMERIC-UNION-TYPEP.
; Derived from CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
; Ranges are sorted. Rational runs use bit 0 for integers and bit 1
; for ratios. Float ranges have no run word. NIL means an open end.
(defun st-end ((x node)) node (if (ci-pair x) (ci-car x) x))
(defun st-past? ((a node) (b node)) bool
  (and (not (ci-null a)) (not (ci-null b))
       (let ((cmp (cn-order (st-end a) (st-end b))))
         (if (or (ci-pair a) (ci-pair b)) (>= cmp 0) (> cmp 0)))))
(defun st-ranges? ((v node) (ranges node) (fp bool)) bool
  (let* ((n (size ranges)) (step (if fp 2 3)) (i (iv-num (if fp 0 1)))
         (run (if (dl-number? v) 1 2)))
    (cond ((or (= n 0) (/= (rem n step) 0)) false)
          ((and fp (cn-nan? v))
           (and (= n 2) (ci-null (at ranges 0)) (ci-null (at ranges 1))))
          (else
            (while (and (< (pos i) n) (st-past? v (at ranges (+ 1 (pos i)))))
              (move i (+ (pos i) step)))
            (and (< (pos i) n) (not (st-past? (at ranges (pos i)) v))
                 (or fp (/= (logand (pos (at ranges (- (pos i) 1))) run) 0)))))))
(defun st-class? ((v node) (name str)) bool
  (cond ((= name "integer") (dl-number? v)) ((= name "rational") (dl-rational? v))
        ((= name "real") (dl-real? v)) ((= name "float") (dl-float? v))
        ((ci-has " single-float short-float " name) (= (tag v) "single"))
        ((ci-has " double-float long-float " name) (= (tag v) "double"))
        (else false)))
(defun st-limit ((args node)) node
  (if (or (ci-null args) (= (ci-name (ci-car args)) "*")) (ci-nil) (ci-car args)))
(defun st-valid-limit? ((bound node) (name str)) bool
  (or (ci-null bound)
      (and (or (not (ci-pair bound)) (ci-null (ci-cdr bound)))
           (st-class? (st-end bound) name) (not (cn-nan? (st-end bound))))))
(defun st-interval? ((v node) (name str) (args node)) bool
  (and (st-class? v name) (ci-null (ci-cdr (ci-cdr args)))
       (let ((lo (st-limit args)) (hi (st-limit (ci-cdr args))))
         (and (st-valid-limit? lo name) (st-valid-limit? hi name)
              (if (dl-float? v)
                (st-ranges? v (two "ranges" lo hi) true)
                (st-ranges? v (add (two "ranges" (iv-num (if (= name "integer") 1 3)) lo) hi) false))))))
; UPGRADED-COMPLEX-PART-CTYPE discards bounds when both components
; have a known representation. (COMPLEX INTEGER) upgrades to RATIONAL.
(defun st-complex? ((v node) (args node)) bool
  (and (= (tag v) "complex") (ci-null (ci-cdr args))
       (or (ci-null args) (= (ci-key (ci-car args)) "*")
           (let ((kind (cf-complex-part-kind (ci-car args))))
             (and (st-class? (at v 1) kind) (st-class? (at v 0) kind))))))
