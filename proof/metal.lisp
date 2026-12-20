; Integer model of the vertical-interval optimization in bench/solid/column.lisp.
; Every premise must be realizable. No samples or finite loop unrolling.
(defun law ((name str) (defs str) (premise str) (goal str)) unit
  (let* ((q (cat "(set-option :timeout 5000)\n" (cat defs
            (cat "\n(assert " (cat premise
            (cat ")\n(check-sat)\n(assert (not " (cat goal "))\n(check-sat)\n")))))))
         (response (z3-query q)))
    (if (= response "sat\nunsat\n") (print (cat "proved " name))
      (error (cat name (cat " failed " response))))))

(law "integer square root converts a squared-distance test into an interval"
  "(declare-const k Int) (declare-const d Int) (declare-const z Int)"
  "(and (>= d 0) (<= (* d d) k) (< k (* (+ d 1) (+ d 1))))"
  "(= (<= (* z z) k) (and (<= (- d) z) (<= z d)))")

(law "the two horizontal bores have a common center"
  "(declare-const aa Int) (declare-const bb Int) (declare-const hh Int)
   (declare-const cc Int)
   (define-fun cut () Int (- hh (ite (< aa bb) aa bb)))"
  "(and (>= aa 0) (>= bb 0) (>= hh 0) (>= cc 0))"
  "(= (and (> (+ aa cc) hh) (> (+ bb cc) hh)) (or (< cut 0) (> cc cut)))")

(law "a negative sphere remainder or an axial bore excludes the entire column"
  "(declare-const xx Int) (declare-const yy Int) (declare-const zz Int)
   (declare-const aa Int) (declare-const bb Int) (declare-const rr Int) (declare-const hh Int)"
  "(and (>= zz 0) (or (< (- rr xx yy) 0) (<= (+ aa bb) hh)))"
  "(not (and (<= (+ xx yy zz) rr) (> (+ aa bb) hh)))")

(defun interval-model () str
  "(declare-const m Int) (declare-const reach Int) (declare-const hole Bool)
   (declare-const d Int) (declare-const z Int)
   (define-fun mn ((x Int) (y Int)) Int (ite (< x y) x y))
   (define-fun mx ((x Int) (y Int)) Int (ite (> x y) x y))
   (define-fun lo () Int (mx (- m) (- reach)))
   (define-fun hi () Int (mn (- m 1) reach))
   (define-fun first () Int (mx lo (- (- 7) d)))
   (define-fun last () Int (mn hi (+ (- 7) d)))
   (define-fun length-to ((a Int) (b Int) (p Int)) Int (mx 0 (- (mn p (+ 1 b)) a)))
   (define-fun volume-to ((p Int)) Int
      (- (length-to lo hi p) (ite hole (length-to first last p) 0)))
   (define-fun inside ((p Int)) Bool
      (and (<= (- reach) p) (<= p reach)
           (or (not hole) (< (+ p 7) (- d)) (> (+ p 7) d))))")

(law "interval prefix starts empty" (interval-model)
  "(and (> m 0) (>= reach 0) (>= d 0))"
  "(= (volume-to (- m)) 0)")
(law "each prefix step adds exactly the voxel predicate" (interval-model)
  "(and (> m 0) (>= reach 0) (>= d 0) (<= (- m) z) (< z m))"
  "(= (volume-to (+ z 1)) (+ (volume-to z) (ite (inside z) 1 0)))")
(law "final count equals the clipped interval difference" (interval-model)
  "(and (> m 0) (>= reach 0) (>= d 0))"
  "(= (volume-to m) (- (+ 1 (- hi lo)) (ite hole (mx 0 (+ 1 (- last first))) 0)))")

(law "voxel and column IDs agree on x and y"
  "(define-sort W () (_ BitVec 32))
   (declare-const b W) (declare-const x W) (declare-const y W) (declare-const z W)
   (define-fun side () W (bvshl (_ bv1 32) b))
   (define-fun mask () W (bvsub side (_ bv1 32)))
   (define-fun plane () W (bvor x (bvshl y b)))
   (define-fun voxel () W (bvor plane (bvshl z (bvadd b b))))"
  "(and (bvuge b (_ bv6 32)) (bvule b (_ bv9 32))
        (bvult x side) (bvult y side) (bvult z side))"
  "(and (= (bvand voxel mask) x) (= (bvand plane mask) x)
        (= (bvand (bvlshr voxel b) mask) y) (= (bvlshr plane b) y)
        (= (bvlshr voxel (bvadd b b)) z))")

