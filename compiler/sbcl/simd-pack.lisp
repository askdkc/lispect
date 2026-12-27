; SBCL src/compiler/arm64/simd-pack.lisp and generic/primtype.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Lispect's host object keeps both words unsigned and the SBCL element tag.
(defun ne-kind ((type node)) str
  (let ((head0 (ci-key (sd-first type))) (n (ci-first type 1)))
    (cond ((= head0 "single-float") "simd-pack-single")
          ((= head0 "double-float") "simd-pack-double")
          ((and (ci-has " signed-byte unsigned-byte " head0) (ci-has " 8 16 32 64 " (tag n)))
           (cat (if (= head0 "signed-byte") "simd-pack-sb" "simd-pack-ub") (tag n)))
          (else ""))))
(defun ne-element ((s node) (name str)) node
  (cond ((= name "simd-pack-single") (ci-cl-symbol s "single-float"))
        ((= name "simd-pack-double") (ci-cl-symbol s "double-float"))
        (else (ci-two (ci-cl-symbol s (if (begins name "simd-pack-sb") "signed-byte" "unsigned-byte"))
                      (node (slice name 12 (bytes name)))))))
(defun ne-type ((s node) (name str)) node
  (ci-two (ci-intern (ci-package s "sb-ext") "simd-pack") (ne-element s name)))
(defun ne-id ((name str)) i64
  (let ((items (s64-neon-types)))
    (fold (i 0 (size items)) (id -1) (if (= (get (at items i) 0) name) i id))))
(defun ne-pack ((kind i64) (low i64) (high i64)) node
  (add (two "simd-pack" (iv-num kind) (shx-unsigned-word low)) (shx-unsigned-word high)))
(defun ne-word? ((x node) (width i64)) bool
  (and (dl-number? x) (not (dl-neg? (tag x)))
       (<= (dl-cmp x (node (if (= width 32) "4294967295" "18446744073709551615"))) 0)))
(defun ne-valid? ((v node)) bool
  (and (= (tag v) "simd-pack") (= (size v) 3) (bn-count? (at v 0) 9)
       (ne-word? (at v 1) 64) (ne-word? (at v 2) 64)))
(defun ne-make ((s node) (op str) (args node)) node
  (let ((n (size args)) (x (ci-arg args 0)) (y (ci-arg args 1)))
    (cond ((and (= op "%make-simd-pack") (= n 3) (bn-count? x 9)
                (ne-word? y 64) (ne-word? (at args 2) 64)) (add (two "simd-pack" x y) (at args 2)))
          ((and (= op "%make-simd-pack-ub64") (= n 2) (ne-word? x 64) (ne-word? y 64))
           (add (two "simd-pack" (iv-num 5) x) y))
          ((and (= op "%make-simd-pack-ub32") (= n 4)
                (fold (i 0 4) (ok true) (and ok (ne-word? (at args i) 32))))
           (ne-pack 4 (cn-join-words (pos y) (pos x))
                      (cn-join-words (pos (at args 3)) (pos (at args 2)))))
          ((and (= op "%make-simd-pack-double") (= n 2) (= (tag x) "double") (= (tag y) "double"))
           (ne-pack 1 (cn-float-bits x) (cn-float-bits y)))
          ((and (= op "%make-simd-pack-single") (= n 4)
                (fold (i 0 4) (ok true) (and ok (= (get args i) "single"))))
           (ne-pack 0 (cn-join-words (cn-float-bits y) (cn-float-bits x))
                      (cn-join-words (cn-float-bits (at args 3)) (cn-float-bits (at args 2)))))
          (else (ci-type-error s op)))))
(defun ne-lane ((s node) (v node) (index node) (bits i64) (signed bool) (fp bool)) node
  (if (not (and (ne-valid? v) (bn-count? index (- (/ 128 bits) 1)))) (ci-type-error s "SIMD pack lane")
    (let* ((start (* bits (pos index))) (word (cn-low-word (at v (+ 1 (/ start 64)))))
           (lane (logand (shr word (rem start 64)) (sb_lane_mask bits)))
           (extended (if (= bits 64) lane (shr (shl lane (- 64 bits)) (- 64 bits)))))
      (cond (fp (cn-make-float (if (= bits 32) "single" "double") extended))
            (signed (iv-num extended)) (else (shx-unsigned-word lane))))))
(defun ne-access ((s node) (op str) (args node) (x node) (y node)) node
  (cond ((begins op "%make-simd-pack") (ne-make s op args))
        ((and (= op "simd-pack-p") (= (size args) 1)) (dl-bool (ne-valid? x)))
        ((not (ne-valid? x)) (ci-type-error s op))
        ((and (= op "%simd-pack-tag") (= (size args) 1)) (at x 0))
        ((and (= op "%simd-pack-low") (= (size args) 1)) (at x 1))
        ((and (= op "%simd-pack-high") (= (size args) 1)) (at x 2))
        ((and (= op "simd-pack-element-type") (= (size args) 1))
         (ne-element s (get (at (s64-neon-types) (pos (at x 0))) 0)))
        ((/= (size args) 2) (ci-bad s op))
        ((ci-has " %simd-pack-single-item %simd-pack-ref-single " op) (ne-lane s x y 32 false true))
        ((ci-has " %simd-pack-double-item %simd-pack-ref-double " op) (ne-lane s x y 64 false true))
        (else
         (let* ((signed (begins op "%simd-pack-signed-ref-"))
                (suffix (slice op (if signed 22 15) (bytes op))))
           (if (ci-has " 8 16 32 64 " suffix) (ne-lane s x y (integer suffix) signed false)
             (ci-bad s op))))))

(defun ne-dispatch ((s node) (form node)) node
  (let ((v (ci-first form 1)) (body (ci-cdr (ci-cdr form))) (cases (node "cases")))
    (if (not (dl-kind v "symbolp")) (ci-type-error s "SIMD-PACK-DISPATCH variable")
      (progn
        (each (s64-neon-types) (lambda ((ty node)) unit
          (push! cases (dl-pair (ne-type s (get ty 0)) body))))
        (dl-pair (ci-cl-symbol s "let")
          (ci-two (ci-one (ci-two v v))
                  (dl-pair (ci-cl-symbol s "etypecase") (dl-pair v (dl-suffix cases 0)))))))))
(defun ne-bits ((value node)) node
  (dl-add (at value 1) (bn-shift (at value 2) 64)))
