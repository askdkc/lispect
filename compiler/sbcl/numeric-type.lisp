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

; Use the same bounds as TYPEP. Integer intervals and concrete IEEE formats
; have adjacent representable values, so exclusive bounds can be inclusive.
(defun st-interval-bound ((name str) (bound node) (lower bool)) node
  (if (not (ci-pair bound)) bound
    (let ((v (st-end bound)))
      (cond ((= name "integer") (dl-add v (iv-num (if lower 1 -1))))
            ((and (ci-has " single-float short-float double-float long-float " name)
                  (not (cn-infinite? v)))
             (let ((kind (tag v)))
               (cn-make-float kind
                 (if (= (get v 0) "0")
                     (if lower 1 (+ (if (= kind "single") -2147483648 (shl 1 63)) 1))
                     (+ (cn-float-bits v) (if (= lower (cn-sign-bit-set v)) -1 1))))))
            (else bound)))))
(defun st-interval-kinds ((name str)) i64
  (cond ((or (= name "integer") (= name "fixnum")) 1)
        ((= name "rational") 3)
        ((ci-has " short-float single-float " name) 4)
        ((ci-has " double-float long-float " name) 8)
        ((= name "float") 12)
        ((= name "real") 15)
        (else 0)))
(defun st-type-interval ((s node) (type node)) node
  (let* ((compound (ci-pair type))
         (name (ci-key (if compound (ci-car type) type)))
         (kinds (st-interval-kinds name)))
    (cond ((and (= name "bit") (not compound)) (two "1" (iv-num 0) (iv-num 1)))
          ((ci-has " signed-byte unsigned-byte " name)
           (let ((width (ci-first type 1)) (signed (= name "signed-byte")))
             (cond ((or (not compound) (ci-null (ci-cdr type)) (= (ci-key width) "*"))
                    (two "1" (if signed (ci-nil) (iv-num 0)) (ci-nil)))
                   ((and (ci-null (ci-cdr (ci-cdr type))) (integer? (tag width))
                         (>= (pos width) (if signed 1 0)) (< (pos width) (ca-size-limit)))
                    (let ((bound (dl-pow 2 (- (pos width) (if signed 1 0)))))
                      (two "1" (if signed (dl-neg bound) (iv-num 0)) (dl-sub bound (iv-num 1)))))
                   (else (missing)))))
          ((= kinds 0) (missing))
          ((= name "fixnum")
           (if compound (missing)
             (two "1" (ci-var s "most-negative-fixnum") (ci-var s "most-positive-fixnum"))))
          (else
           (let* ((args (if compound (ci-cdr type) (ci-nil)))
                  (lo (st-limit args)) (hi (st-limit (ci-cdr args))))
             (if (and (ci-null (ci-cdr (ci-cdr args))) (st-valid-limit? lo name) (st-valid-limit? hi name))
                 (two (decimal kinds) (st-interval-bound name lo true) (st-interval-bound name hi false))
                 (missing)))))))
(defun st-bound-contains? ((outer node) (inner node) (lower bool)) bool
  (or (ci-null outer)
      (and (not (ci-null inner))
           (let ((order (if lower (cn-order (st-end inner) (st-end outer))
                            (cn-order (st-end outer) (st-end inner)))))
             (or (> order 0) (and (= order 0) (or (not (ci-pair outer)) (ci-pair inner))))))))
(defun st-interval-subtype ((s node) (x node) (y node)) node
  (let* ((from (st-type-interval s x)) (to (if (found from) (st-type-interval s y) (missing))))
    (if (not (found to)) (missing)
      (let* ((kinds (pos from)) (target (pos to)) (common (logand kinds target))
             (lo (at from 0)) (hi (at from 1))
             (subset (and (st-bound-contains? (at to 0) lo true)
                          (st-bound-contains? (at to 1) hi false))))
        (cond ((st-past? lo hi) (cf-dual (ci-yes) true))
              ((= common 0) (cf-dual (ci-nil) true))
              ((and (= common kinds) subset) (cf-dual (ci-yes) true))
              ; Rational and real intervals with distinct endpoints
              ; contain rationals throughout their interior.
              ((and (or (= kinds 3) (= kinds 15))
                    (or (ci-null lo) (ci-null hi) (< (cn-order (st-end lo) (st-end hi)) 0))
                    (or (not subset) (/= 3 (logand common 3)))) (cf-dual (ci-nil) true))
              ; A concrete float interval has normalized, representable
              ; endpoints. A failed containment check supplies a witness
              ; against a broader float category with tighter bounds.
              ((and (or (= kinds 4) (= kinds 8)) (= target 12) (not subset))
               (cf-dual (ci-nil) true))
              ((or (= kinds target) (= kinds 1)
                   (and (ci-null lo) (ci-null hi) (/= common kinds))) (cf-dual (ci-nil) true))
              (else (missing)))))))
; UPGRADED-COMPLEX-PART-CTYPE discards bounds when both components
; have a known representation. (COMPLEX INTEGER) upgrades to RATIONAL.
(defun st-complex-kind? ((v node) (kind str)) bool
  (let* ((mask (cf-complex-kind-mask kind))
         (part (at v 0)) (class (cond ((dl-rational? part) "rational")
                                     ((= (tag part) "single") "single-float")
                                     (else "double-float"))))
    (and (/= 0 (logand mask (cf-complex-kind-mask class))) (st-class? (at v 1) class))))
(defun st-complex? ((v node) (args node)) bool
  (and (= (tag v) "complex") (ci-null (ci-cdr args))
       (or (ci-null args) (= (ci-key (ci-car args)) "*")
           (st-complex-kind? v (cf-complex-part-kind (ci-car args))))))
