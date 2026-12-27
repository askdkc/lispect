; SBCL 2.6.11 src/compiler/generic/{vm-type,primtype}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun wt-within? ((lo node) (hi node) (a str) (b str)) bool
  (and (dl-number? lo) (dl-number? hi) (>= (dl-cmp lo (node a)) 0) (<= (dl-cmp hi (node b)) 0)))
(defun wt-integer-name ((lo node) (hi node)) str
  (cond ((wt-within? lo hi "-4611686018427387904" "4611686018427387903") "fixnum")
        ((wt-within? lo hi "-9223372036854775808" "9223372036854775807") "signed-byte")
        ((wt-within? lo hi "0" "18446744073709551615") "unsigned-byte")
        (else "integer")))
(defun wt-full-number? ((type node)) bool
  (and (nt-single? type)
       (or (= (size (at type 3)) 2)
           (and (= (size (at type 3)) 3) (= (get (at type 3) 0) "3")))
       (ci-null (nt-low type)) (ci-null (nt-high type))))
(defun wt-exact ((type node)) i64
  (cond ((wt-full-number? type)
         (let ((id (get (at type 2) 4)))
           (cond ((= id "3") 37) ((= id "4") 41) ((= id "8") 33) (else -1))))
        ((and (= (tag type) "struct") (= (size type) 3)
              (= (get type 0) "sb-kernel::simd-pack-type") (= (get type 2) "1023")) 101)
        ((= (ci-key type) "sb-sys::system-area-pointer") 49)
        ((= (ci-key type) "sb-kernel::fdefn") 93)
        ((= (ci-key type) "sb-ext::simd-pack") 101)
        ((and (= (ci-key (ci-car type)) "complex") (ci-null (ci-cdr (ci-cdr type))))
         (let ((part (ci-key (ci-first type 1))))
           (cond ((= part "rational") 33) ((= part "single-float") 37) ((= part "double-float") 41) (else -1))))
        (else -1)))
(defun wt-bignum-side ((type node)) i64
  (if (not (and (nt-integer? type) (nt-single? type))) 0
    (cond ((and (ci-null (nt-low type)) (= (tag (nt-high type)) "-4611686018427387905")) 1)
          ((and (ci-null (nt-high type)) (= (tag (nt-low type)) "4611686018427387904")) 2)
          (else 0))))
(defun wt-integer-primitive ((table node) (type node)) node
  (let ((ranges (at type 3)))
    (if (and (= (size ranges) 6) (ci-null (at ranges 1)) (ci-null (at ranges 5))
             (= (get ranges 2) "-4611686018427387905") (= (get ranges 4) "4611686018427387904"))
      (two "values" (node "bignum") (ci-nil))
      (let ((choice (vp-range table (nt-low type) (nt-high type))))
        (unless (nt-single? type) (set-at! choice 1 (ci-nil))) choice))))
(defun wt-number-primitive ((table node) (type node)) node
  (let* ((aspects (at type 2)) (id (pos (at aspects 4))))
    (cond ((nt-integer? type) (wt-integer-primitive table type))
          ((or (= id 1) (= id 2)) (two "values" (node (ci-name (at aspects 3))) (dl-bool (wt-full-number? type))))
          ((or (= id 3) (= id 4))
           (two "values" (node (cat "complex-" (ci-name (at aspects 3)))) (dl-bool (wt-full-number? type))))
          ((or (= id 6) (= id 8)) (two "values" (node "complex") (ci-nil)))
          (else (two "values" (node "t") (ci-nil))))))
; SIMPLIFY-ARRAY-UNIONS groups by dimensions and complexity. A missing
; specialization is a set bit. -1 marks a bucket already emitted.
(defun wt-index ((props node) (element node)) i64
  (fold (i 0 (size props)) (index -1)
    (if (and (< index 0) (not (ci-null element)) (same-node? (at (at props i) 2) element)) i index)))
(defun wt-collect ((types node) (props node) (equal (fn (node node) bool))) node
  (let ((buckets (node "buckets")) (by-type (node "index")) (full (- (shl 1 (size props)) 1)))
    (each types (lambda ((x node)) unit
      (let ((idx (if (and (= (tag x) "struct") (= (size x) 6) (= (get x 0) "sb-kernel::array-type"))
                   (wt-index props (at x 5)) -1)))
        (if (< idx 0) (push! by-type (missing))
          (let* ((old (fold (j 0 (size buckets)) (match (missing))
                       (let ((b (at buckets j)))
                         (if (and (= (ci-key (at b 1)) (ci-key (at x 3)))
                                  (funcall equal (at b 0) (at x 2))) b match))))
                 (bucket (if (found old) old (add (two "bucket" (at x 2) (at x 3)) (iv-num full)))))
            (unless (found old) (push! buckets bucket))
            (set-at! bucket 2 (iv-num (logand (pos (at bucket 2)) (logxor -1 (shl 1 idx)))))
            (push! by-type bucket))))))
    by-type))
(defun wt-bucket-action ((bucket node) (typep bool) (n i64)) str
  (if (not (found bucket)) "keep"
    (let* ((mask (pos (at bucket 2))) (dims (at bucket 0))
           (simple-vector (and (ci-null (at bucket 1)) (ci-pair dims) (ci-null (ci-cdr dims))
                               (= (ci-key (ci-car dims)) "*"))))
      (cond ((= mask -1) "skip")
            ((and typep simple-vector) "keep")
            ((= mask 0) "wild")
            ((and typep (< (s64-population mask) (/ n 2))) "exclude")
            (else "keep")))))
