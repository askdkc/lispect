; SBCL 2.6.11 src/code/target-random.lisp, %RANDOM-FIXNUM,
; %RANDOM-SINGLE-FLOAT and %RANDOM-DOUBLE-FLOAT. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun mt-fixnum ((state node) (bound i64)) node
  (if (= bound 1) (iv-num 0)
    (let ((bits (cn-word-length (- bound 1))) (value (iv-num bound)))
      (while (>= (pos value) bound) (move value (mt-partial-digit state bits)))
      value)))
(defun mt-integer ((state node) (bound node)) node
  (if (sx-fixnum? bound) (mt-fixnum state (pos bound)) (mt-bignum state bound)))
; DPB into the significand of 1.0 discards the top chunk bit. Form the
; exact dyadic difference from 1.0 before doing the rounded multiply.
(defun mt-fraction ((state node) (kind str)) node
  (let ((upper (mt-chunk state)))
    (if (= kind "single")
      (cn-dyadic (logand (shr upper 8) 8388607) -23)
      (cn-dyadic (cn-join-words (logand (shr upper 11) 1048575) (mt-chunk state)) -52))))
(defun mt-float ((s node) (state node) (bound node)) node
  (let ((kind (tag bound)) (out (dl-box bound)))
    (while (and (ci-ok s) (cn-real-equal (at out 0) bound))
      (let ((product (dl-exact-op (dl-exact bound) (mt-fraction state kind) "*")))
        (dl-store out (cn-fit s product kind))))
    (at out 0)))
; src/code/string-hash.lisp HASH-LAYOUT-NAME owns a separate state.
(defun shx-layout-anonymous ((state node)) i64
  (logior 2305843009213693952 (pos (mt-fixnum state 1152921504606846976))))
