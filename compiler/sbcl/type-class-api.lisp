; SBCL 2.6.11 src/code/{type-class,type}.lisp and src/compiler/generic/vm-type.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun nt-install ((s node)) unit
  (let ((kernel (ci-package s "sb-kernel")) (table (node "vector")))
    (each (read-all "(nil nil nil) (real float single-float) (real float double-float)
                    (complex float single-float) (complex float double-float)
                    (real integer nil) (complex integer nil) (real rational nil) (complex rational nil)")
      (lambda ((row node)) unit
        (let ((id (nt-aspect-id (get row 0) (get row 1) (get row 2))))
          (require (= id (size table)) "inconsistent numeric aspects")
          (push! table (nt-aspects (if (= id 0) (ci-nil) (ci-keyword s (get row 0)))
                          (ci-cl-symbol s (get row 1)) (ci-cl-symbol s (get row 2)) (iv-num id))))))
    (sv-special s (ci-intern kernel "*numeric-aspects-v*") table)
    (pe-functions s "sb-kernel" "numeric-model" "numeric-type-p numeric-type-low numeric-type-high
      numeric-type-complexp numeric-type-class numeric-type-format numeric-union-type-p")
    (xm-private s "sb-kernel" "numeric-model"
      "numeric-union-type-ranges !compute-numtype-aspect-id !make-numeric-aspects numeric-type-aspects numeric-union-type-aspects
       numeric-union-type-low numeric-union-type-high numeric-union-typep numtype-aspects-id
       numtype-aspects-complexp numtype-aspects-class numtype-aspects-precision")))
(defun nt-read ((s node) (op str) (x node)) node
  (let ((a (at x 2)) (ranges (at x 3)))
    (cond ((= op "numeric-type-class") (at a 2))
          ((= op "numeric-type-complexp") (at a 1))
          ((= op "numeric-type-format") (at a 3))
          ((ci-has " numeric-type-aspects numeric-union-type-aspects " op) a)
          ((= op "numeric-union-type-ranges") ranges)
          ((and (= op "numeric-union-type-low") (>= (size ranges) 2)) (nt-low x))
          ((and (= op "numeric-union-type-high") (> (size ranges) 0)) (nt-high x))
          ((and (= op "numeric-type-low") (ci-has " 2 3 " (decimal (size ranges)))) (at ranges (- (size ranges) 2)))
          ((and (= op "numeric-type-high") (ci-has " 2 3 " (decimal (size ranges)))) (nt-high x))
          (else (ci-type-error s op)))))
(defun nt-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= n 1) (= op "numeric-type-p")) (dl-bool (nt-single? x)))
        ((and (= n 1) (= op "numeric-union-type-p")) (dl-bool (nt-union? x)))
        ((and (= n 2) (= op "numeric-union-typep") (nt-union? y)) (dl-bool (nt-typep x y)))
        ((and (= n 3) (= op "!compute-numtype-aspect-id"))
         (let ((id (nt-aspect-id (ci-name x) (ci-key y) (ci-key z))))
           (if (< id 0) (ci-type-error s op) (iv-num id))))
        ((and (= n 4) (= op "!make-numeric-aspects") (bn-count? (at args 3) 255)) (nt-aspects x y z (at args 3)))
        ((and (= n 1) (ir-kind? x "sb-kernel::numtype-aspects") (= (size x) 5))
         (cond ((= op "numtype-aspects-complexp") (at x 1)) ((= op "numtype-aspects-class") (at x 2))
               ((= op "numtype-aspects-precision") (at x 3)) ((= op "numtype-aspects-id") (at x 4))
               (else (ci-type-error s op))))
        ((and (= n 1) (nt-union? x)) (nt-read s op x))
        (else (ci-type-error s op))))
