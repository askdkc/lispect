; Darwin Emacs sort.c. The caller lends a contiguous slice of Lisp_Object
; words for this call. Hold no borrowed word across a Lisp callback.
(defun lp_sort_reverse ((data (borrow-mut cap)) (cap i64)) i64
  (when (or (< cap 0) (/= (logand cap 7) 0)) (sys_abort))
  (fold (i 0 (shr cap 4)) (ignored 0)
    (let* ((lo (* i 8)) (hi (- (- cap 8) lo))
           (a (lp_mem_read data cap lo)) (b (lp_mem_read data cap hi)))
      (lp_mem_write data cap lo b)
      (lp_mem_write data cap hi a))))

; Accumulate the sticky bit removed by the right shifts. At most 58
; levels for a nonnegative ptrdiff_t, independent of the input contents.
(defun lp_sort_minrun_bits ((n i64) (sticky i64)) i64
  (if (< n 64) (+ n sticky)
    (lp_sort_minrun_bits (shr n 1) (logior sticky (logand n 1)))))

(defun lp_sort_minrun ((n i64)) i64
  (when (< n 0) (sys_abort))
  (lp_sort_minrun_bits n 0))

; Find the first different bit of the two normalized run midpoints.
; Each descent doubles the strictly positive distance, so the search
; ends before the word width. Both remainders stay below n before doubling.
(defun lp_sort_split ((a i64) (b i64) (n i64) (depth i64)) i64
  (if (>= a n)
    (lp_sort_split (* 2 (- a n)) (* 2 (- b n)) n (+ depth 1))
    (if (>= b n) depth
      (lp_sort_split (* 2 a) (* 2 b) n (+ depth 1)))))

(defun lp_sort_power ((start i64) (left i64) (right i64) (n i64)) i64
  (when (or (< n 2) (> n 1152921504606846975) (< start 0) (> start n)
            (<= left 0) (> left (- n start)) (<= right 0) (> right (- (- n start) left)))
    (sys_abort))
  (let* ((a (+ (* 2 start) left)))
    (lp_sort_split a (+ (+ a left) right) n 1)))
