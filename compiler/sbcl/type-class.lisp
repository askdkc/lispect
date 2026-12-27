; SBCL 2.6.11 src/code/{type-class,type}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; NUMTYPE-ASPECTS and NUMERIC-UNION-TYPE have distinct layouts.
; Slot 1 of the latter is the inherited CTYPE %BITS.
(defun nt-aspect-id ((complexp str) (class str) (precision str)) i64
  (let ((real (= complexp "real")))
    (cond ((and (= complexp "nil") (= class "nil") (= precision "nil")) 0)
          ((not (or real (= complexp "complex"))) -1)
          ((= class "float")
           (if (ci-has " single-float double-float " precision)
             (+ (if real 1 3) (if (= precision "single-float") 0 1)) -1))
          ((/= precision "nil") -1)
          ((= class "integer") (if real 5 6))
          ((= class "rational") (if real 7 8))
          (else -1))))
(defun nt-aspects ((kind node) (class node) (format0 node) (id node)) node
  (add (add (add (two "struct" (node "sb-kernel::numtype-aspects") kind) class) format0) id))
(defun nt-union? ((x node)) bool
  (and (= (tag x) "struct") (= (size x) 4) (= (get x 0) "sb-kernel::numeric-union-type")
       (= (get x 2) "struct") (= (size (at x 2)) 5) (= (get (at x 2) 0) "sb-kernel::numtype-aspects")
       (= (get x 3) "vector")))
(defun nt-single? ((x node)) bool (and (nt-union? x) (<= (size (at x 3)) 3)))
(defun nt-low ((x node)) node
  (at (at x 3) (if (ci-has " integer rational " (ci-key (at (at x 2) 2))) 1 0)))
(defun nt-high ((x node)) node (at (at x 3) (- (size (at x 3)) 1)))
(defun nt-part? ((x node) (aspects node) (ranges node)) bool
  (let ((class (ci-key (at aspects 2))) (precision (ci-key (at aspects 3))))
    (cond ((dl-number? x) (and (ci-has " integer rational " class) (st-ranges? x ranges false)))
          ((= (tag x) "ratio") (and (= class "rational") (st-ranges? x ranges false)))
          ((dl-float? x) (and (= precision (cat (tag x) "-float")) (st-ranges? x ranges true)))
          (else false))))
(defun nt-typep ((value node) (type node)) bool
  (let ((a (at type 2)) (ranges (at type 3)))
    (cond ((and (ci-null (at a 1)) (ci-null (at a 2))) (dl-numeric? value))
          ((= (ci-name (at a 1)) "complex")
           (and (= (tag value) "complex") (nt-part? (at value 1) a ranges) (nt-part? (at value 0) a ranges)))
          (else (nt-part? value a ranges)))))
(defun nt-integer? ((x node)) bool
  (and (nt-union? x) (= (ci-key (at (at x 2) 2)) "integer") (= (ci-name (at (at x 2) 1)) "real")
       (> (size (at x 3)) 0) (= (rem (size (at x 3)) 3) 0)))
