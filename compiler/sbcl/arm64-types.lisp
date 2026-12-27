; SBCL 2.6.11 src/compiler/{type-vop-macros,arm64/type-vops}.lisp.
; Derived from CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; Branch destinations are indices into the generator's label vector.
; 0 = target, 1 = fall-through, 2 = single digit, 3 = sign test, 4 = NIL.
(defun tp64-b ((out node) (cc str) (dest i64)) unit
  (push! out (two "b" (node cc) (iv-num dest))))
(defun tp64-bit ((out node) (reg i64) (bit i64) (nz bool) (dest i64)) unit
  (push! out (add (two (if nz "tbnz*" "tbz*") (iv-num reg) (iv-num bit)) (iv-num dest))))
(defun tp64-test ((out node) (reg i64) (value i64) (yes str) (no str) (neg bool)) unit
  (push! out (iv-num (ib-compare-imm reg value)))
  (tp64-b out (if neg no yes) 0))
(defun tp64-range ((out node) (reg i64) (tmp i64) (lo i64) (hi i64) (neg bool)) unit
  (let ((diff (logxor lo hi)))
    (cond ((= lo hi) (tp64-test out reg lo "eq" "ne" neg))
          ((and (/= lo 17) (= (s64-population diff) 1) (= hi (+ lo 4)))
           (push! out (iv-num (sy64-mask 0 tmp reg (logxor -1 diff))))
           (tp64-test out tmp (logand lo hi) "eq" "ne" neg))
          ((= lo 17) (tp64-test out reg hi "le" "gt" neg))
          ((= hi 249) (tp64-test out reg lo "ge" "lt" neg))
          (else
           (push! out (iv-num (+ 3506438144 (shl lo 10) (shl reg 5) tmp)))
           (tp64-test out tmp (- hi lo) "ls" "hi" neg)))))
(defun tp64-test-headers ((out node) (reg i64) (tmp i64) (ranges node) (neg bool)) unit
  (let ((n (size ranges)) (yes (if neg 1 0)) (no (if neg 0 1)))
    (fold (i 0 n) (done false)
      (let* ((item (at ranges i)) (lo (pos (at item 0))) (hi (pos (at item 1)))
             (next (if (< (+ i 1) n) (at ranges (+ i 1)) item)) (last (pos (at next 1))))
        (cond (done true)
              ((= (+ i 1) n) (tp64-range out reg tmp lo hi neg) true)
              ((and (= (+ i 2) n) (= lo hi) (= (pos (at next 0)) last) (= (s64-population (logxor lo last)) 1))
               (push! out (iv-num (sy64-mask 0 tmp reg (logxor -1 (logxor lo last)))))
               (tp64-test out tmp (logand lo last) "eq" "ne" neg) true)
              ((= lo hi) (push! out (iv-num (ib-compare-imm reg lo))) (tp64-b out "eq" yes) false)
              (else
               (when (/= lo 17) (push! out (iv-num (ib-compare-imm reg lo))) (tp64-b out "lt" no))
               (push! out (iv-num (ib-compare-imm reg hi))) (tp64-b out "le" yes) false))))
    (progn0)))
(defun tp64-load-tag ((out node) (x i64) (tmp i64) (tag0 i64) (no i64)) unit
  (rr64-mask out tmp x tag0)
  (tp64-b out "ne" no)
  (push! out (iv-num (sy64-byte tmp x (- tag0)))))
(defun tp64-null ((out node) (x i64) (dest i64)) unit
  (push! out (iv-num (ib-compare x 26))) (tp64-b out "eq" dest))
(defun tp64-predicate ((codes node) (x i64) (tmp i64) (neg bool)) node
  (let* ((out (node "program")) (yes (if neg 1 0)) (no (if neg 0 1)) (first (pos (at codes 0)))
         (ranges (tp64-headers codes)))
    (cond ((= first 9) (tp64-test out x first "eq" "ne" neg))
          ((= first 81)
           (push! out (iv-num (sy64-mask 0 tmp x 255)))
           (tp64-test out tmp first "eq" "ne" neg))
          ((and (> first 0) (< first 16))
           (rr64-mask out tmp x first) (tp64-b out (if neg "ne" "eq") 0))
          (else
           (when (tp64-has codes 0) (tp64-bit out x 0 false yes))
           (when (tp64-has codes 25)
             (push! out (iv-num (- (ib-compare-imm x 25) 2147483648)))
             (tp64-b out "eq" yes))
           (when (> (size ranges) 0)
             (tp64-load-tag out x tmp (if (and (>= first 61) (<= first 69)) 11 15) no)
             (tp64-test-headers out tmp tmp ranges neg))))
    out))
(defun tp64-symbol ((op str) (x i64) (tmp i64) (neg bool)) node
  (let ((out (node "program")) (no (if neg 0 1)))
    (when (= op "symbolp") (tp64-null out x (if neg 1 0)))
    (tp64-load-tag out x tmp 15 no)
    (if (= op "keywordp")
      (progn
        (push! out (iv-num (ib-compare-imm tmp 45))) (tp64-b out "ne" no)
        ; The little-endian package id is at byte 2. KEYWORD has package id 1.
        (push! out (iv-num (+ 2017460224 (shl 499 12) (shl x 5) tmp)))
        (tp64-test out tmp 1 "eq" "ne" neg))
      (tp64-test out tmp 45 "eq" "ne" neg))
    out))
(defun tp64-word-type ((signed bool) (x i64) (tmp i64) (neg bool) (rd i64)) node
  (let ((out (node "program")) (yes (if neg 1 0)) (no (if neg 0 1)))
    (when (>= rd 0) (push! out (iv-num (ch64-shift rd x -1 true))))
    (cond (signed (tp64-bit out x 0 false yes) (rr64-mask out tmp x 15))
          (else
           (push! out (iv-num (sy64-mask 0 tmp x (logior (shl 1 63) 15))))
           (tp64-bit out tmp 0 false 3)
           (push! out (iv-num (- (ib-compare-imm tmp 15) 2147483648)))))
    (tp64-b out "ne" no)
    (rr64-load out tmp x -15)
    (when (>= rd 0) (rr64-load out rd x -7))
    (if signed (tp64-test out tmp 273 "eq" "ne" neg)
      (progn
        (push! out (iv-num (ib-compare-imm tmp 273))) (tp64-b out "eq" 2)
        (push! out (iv-num (ib-compare-imm tmp 529))) (tp64-b out "ne" no)
        (rr64-load out tmp x 1)
        (push! out (two "cbz" (iv-num tmp) (iv-num yes))) (tp64-b out "" no)
        (push! out (one "label" (iv-num 2)))
        (when (< rd 0) (rr64-load out tmp x -7))
        (push! out (one "label" (iv-num 3))) (tp64-bit out (if (< rd 0) tmp rd) 63 neg 0)))
    out))
(defun tp64-flags ((op str) (x i64) (tmp i64)) node
  (cond ((= op "fixnump") (one "program" (iv-num (sy64-mask 3 31 x 1))))
        ((= op "fixnump/signed") (one "program" (iv-num (s64-alu "adds" true 31 x x))))
        ((= op "fixnump/unsigned") (one "program" (iv-num (sy64-mask 3 31 x (shl 3 62)))))
        ((= op "signed-byte-64-p/unsigned") (one "program" (iv-num (sy64-mask 3 31 x (shl 1 63)))))
        ((= op "single-float-p") (one "program" (iv-num (- (ib-compare-imm x 25) 2147483648))))
        ((= op "pointerp") (two "program" (iv-num (sy64-mask 0 tmp x 3)) (iv-num (ib-compare-imm tmp 3))))
        ((= op "consp")
         (let ((out (node "program")))
           (rr64-mask out tmp x 7)
           (push! out (iv-num (+ 4198498304 (shl 26 16) (shl x 5) 4))) out))
        (else (missing))))
