; Adapted from SBCL src/code/bignum.lisp, %BIGNUM-TRUNCATE and
; BIGNUM-TRUNCATE-SINGLE-DIGIT-TO. See compiler/sbcl/COPYING.
; The arithmetic interface exchanges decimal magnitudes. Use base 10^9
; in the work buffers so every double-digit operation fits signed i64.
; Digits are little endian. Both inputs have a spare high digit.
(defun sb_limb ((x i64) (i i64)) i64 (field x (* 8 i)))
(defun sb_set_limb ((x i64) (i i64) (v i64)) i64 (st (+ x (* 8 i)) v))
(defun sb_read_limbs ((src i64) (n i64) (len i64)) i64
  (let* ((x (storage (* 8 (+ 1 len)))))
    (fold (i 0 len) (unused 0)
      (let* ((end (- n (* 9 i))) (start (if (> end 9) (- end 9) 0))
             (word (fold (j start end) (v 0)
                     (let* ((digit (- (ld8 (+ src j)) 48)))
                       (when (or (< digit 0) (> digit 9)) (die (addr "invalid CL magnitude")))
                       (+ (* 10 v) digit)))))
        (sb_set_limb x i word) 0))
    x))
(defun sb_scale_limbs ((x i64) (len i64) (scale i64)) i64
  (let* ((carry (fold (i 0 len) (c 0)
                  (let* ((v (+ (* scale (sb_limb x i)) c)))
                    (sb_set_limb x i (rem v 1000000000)) (/ v 1000000000)))))
    (sb_set_limb x len carry)))
(defun sb_short_div ((x i64) (len i64) (digit i64) (quot i64)) i64
  (fold (k 0 len) (r 0)
    (let* ((i (- (- len 1) k)) (v (+ (* r 1000000000) (sb_limb x i))))
      (sb_set_limb quot i (/ v digit)) (rem v digit))))
; With the high divisor digit normalized, the two-digit estimate can
; exceed the quotient by at most two. Correct it against the next digit.
(defun sb_correct_q ((guess i64) (r i64) (hi i64) (lo i64) (next i64)) i64
  (if (and (< r 1000000000) (> (* guess lo) (+ (* r 1000000000) next)))
    (sb_correct_q (- guess 1) (+ r hi) hi lo next)
    guess))
(defun sb_div_step ((x i64) (y i64) (n i64)) i64
  (let* ((hi (sb_limb y (- n 1)))
         (top (+ (* 1000000000 (sb_limb x n)) (sb_limb x (- n 1))))
         (raw (/ top hi)) (guess (if (>= raw 1000000000) 999999999 raw))
         (q (sb_correct_q guess (- top (* guess hi)) hi (sb_limb y (- n 2)) (sb_limb x (- n 2))))
         (borrow (fold (i 0 n) (c 0)
                   (let* ((product (+ (* q (sb_limb y i)) c))
                          (diff (- (sb_limb x i) (rem product 1000000000))))
                     (sb_set_limb x i (if (< diff 0) (+ 1000000000 diff) diff))
                     (+ (/ product 1000000000) (if (< diff 0) 1 0)))))
         (last (- (sb_limb x n) borrow)))
    (sb_set_limb x n 0)
    (if (< last 0)
      (let* ((carry (fold (i 0 n) (c 0)
                      (let* ((v (+ c (+ (sb_limb x i) (sb_limb y i)))))
                        (sb_set_limb x i (rem v 1000000000)) (/ v 1000000000)))))
        (unless (= (+ last carry) 0) (die (addr "invalid CL division correction")))
        (- q 1))
      (progn
        (unless (= last 0) (die (addr "invalid CL quotient digit"))) q))))
(defun sb_divide_limbs ((x i64) (m i64) (y i64) (n i64) (quot i64)) i64
  (if (= n 1)
    (let* ((r (sb_short_div x m (ld y) quot))) (st x r))
    (let* ((scale (/ 1000000000 (+ 1 (sb_limb y (- n 1))))) (end (- m n)))
      (sb_scale_limbs x m scale) (sb_scale_limbs y n scale)
      (fold (k 0 (+ 1 end)) (unused 0)
        (let* ((i (- end k)))
          (sb_set_limb quot i (sb_div_step (+ x (* 8 i)) y n)) 0))
      (unless (= (sb_short_div x n scale x) 0) (die (addr "invalid CL remainder"))) 0)))
(defun sb_result_limb_text ((d i64) (digits i64) (len i64) (negative bool)) i64
  (let* ((last (fold (i 1 len) (j 0) (if (= (sb_limb digits i) 0) j i)))
         (sign (if (and negative (or (> last 0) (/= (ld digits) 0))) 1 0))
         (buf (storage (+ 16 (* 9 len)))))
    (when (= sign 1) (st8 buf 45))
    (let* ((first (+ sign (format_int (+ buf sign) (sb_limb digits last))))
           (end (fold (i 0 last) (p first)
                  (let* ((a (+ buf p)))
                    (fold (j 0 9) (v (sb_limb digits (- (- last 1) i)))
                      (st8 (+ a (- 8 j)) (+ 48 (rem v 10))) (/ v 10))
                    (+ p 9)))))
      (string_out d buf end) (sys_free buf) (p_node d d))))
 ; SBCL src/code/bignum.lisp MULTIPLY-BIGNUMS. The native image already
; exchanges signed decimal strings with the division adapter. Accumulate
; in base 10^9: (B-1)^2 + (B-1) + (B-1) = B^2 - 1 fits signed i64.
(defun sb_mul_limbs ((x i64) (m i64) (y i64) (n i64) (out i64)) i64
  (fold (i 0 m) (unused 0)
    (let* ((digit (sb_limb x i))
           (carry (fold (j 0 n) (c 0)
                    (let* ((k (+ i j))
                           (v (+ (+ (* digit (sb_limb y j)) c) (sb_limb out k))))
                      (sb_set_limb out k (rem v 1000000000))
                      (/ v 1000000000)))))
      (sb_set_limb out (+ i n) carry) 0)))
(defun p_sb_multiply ((d i64) (a i64) (b i64)) i64
  (let* ((na (if (= (ld8 (text a)) 45) 1 0)) (nb (if (= (ld8 (text b)) 45) 1 0))
         (la (- (length_of a) na)) (lb (- (length_of b) nb))
         (m (/ (+ la 8) 9)) (n (/ (+ lb 8) 9)))
    (when (or (<= m 0) (<= n 0) (> (+ la lb) 268435455))
      (die (addr "invalid CL multiplication operands")))
    (let* ((x (sb_read_limbs (+ (text a) na) la m)) (y (sb_read_limbs (+ (text b) nb) lb n))
           (out (storage (* 8 (+ m n)))))
      (if (<= m n) (sb_mul_limbs x m y n out) (sb_mul_limbs y n x m out))
      (sys_free x) (sys_free y)
      (sb_result_limb_text d out (+ m n) (/= na nb))
      (sys_free out))))
(defun p_sb_divide ((d i64) (a i64) (b i64)) i64
  (let* ((na (if (= (ld8 (text a)) 45) 1 0)) (nb (if (= (ld8 (text b)) 45) 1 0))
         (la (- (length_of a) na)) (lb (- (length_of b) nb))
         (m (/ (+ la 8) 9)) (n (/ (+ lb 8) 9)))
    (when (or (<= n 0) (< m n) (> la 268435455) (= (ld8 (+ (text b) nb)) 48))
      (die (addr "invalid CL division operands")))
    (let* ((x (sb_read_limbs (+ (text a) na) la m)) (y (sb_read_limbs (+ (text b) nb) lb n))
           (width (+ 1 (- m n))) (quot (storage (* 8 width))) (root (enter 2)))
      (sb_divide_limbs x m y n quot)
      ; All input bytes have been consumed before any collecting allocation.
      (sb_result_limb_text root quot width (/= na nb))
      (sb_result_limb_text (item root 1) x n (= na 1))
      (sys_free quot) (sys_free y) (sys_free x)
      (p_sb_cons d root (item root 1)) (leave root))))
