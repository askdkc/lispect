;;; Differential checks for the image ABI. Run unchanged in both engines.
(defun sample-list (x)
  (list (car x) (second x) (caddr x) (fourth x) (fifth x)
        (tenth x) (list-length x) (butlast x 2)
        (ldiff x (cddr x)) (tailp (cddr x) x)))
(prin1 (sample-list '(1 2 3 4 5 6 7 8 9 10)))
(terpri)
(let ((xs (list 1 2 3)))
  (rplacd (last xs) xs)
  (prin1 (list-length xs)))
(terpri)
(prin1 (list (pairlis '(a b) '(1 2)) (acons 'x 1 nil)
             (copy-alist '((a . b) (d . e))) (revappend '(1 2 3) '(z))
             (nbutlast (list 1 2 3 4) 1) (nreconc (list 1 2 3) '(z))
             (nreverse (list 1 2 3))))
(terpri)
(prin1 (list (tree-equal '(1 (a)) '(1 (a)))
             (subst-if 'x #'numberp '(1 (2 . a) c))
             (nsubst 'z 'x (list 'x 'y 'x))
             (sublis '((a . 1) (c . 2)) '(a b c))
             (funcall (complement #'zerop) 3) (funcall (constantly 42) 5)))
(terpri)
(prin1 (list (+) (*) (- 2) (/ 4) (+ 1 2 3 4) (- 19 3 6) (* 2 3 4) (/ 21 2 3)
             (gcd) (gcd -60 36) (lcm) (lcm -8 12 14) (conjugate #C(17 3))))
(terpri)
(dotimes (i 80)
  (let* ((width (mod (* i 7) 101)) (offset (mod (* i 29) 106))
         (field (byte width offset)) (a (+ 11 (ash 1 (+ 40 i)))) (b (- (+ 257 (ash i 49)))))
    (prin1 (list (byte-size field) (byte-position field)
                 (ldb field a) (ldb field b) (ldb-test field a)
                 (dpb b field a) (deposit-field a field b) (mask-field field b)
                 (logand a b) (logior a b) (logxor a b) (lognot b)
                 (logbitp (+ i 40) a) (logtest a b)))
    (terpri)))
(prin1 (list (digit-char-p #\z 36) (digit-char-p #\٣) (digit-char-p #\９)
             (char-int #\桜) (char-code (char-upcase #\é))
             (char-code (char-downcase #\Σ)) (graphic-char-p #\桜)
             (standard-char-p #\Space) (both-case-p #\z)
             (alpha-char-p #\雨) (alphanumericp #\1)
             (string< "aab" "aba") (string/= "xyz" "xyz")
             (string= "xabc" "abc" :start1 1) (string-trim "ab" "abxyba")))
(terpri)
(prin1 (list (handler-case (car 42) (type-error () t))
             (handler-case (list-length '(1 . 2)) (type-error () t))
             (handler-case (digit-char-p #\3 1) (type-error () t))
             (handler-case (/ 1 0) (division-by-zero () t))
             (= (1+ most-positive-double-float) most-positive-double-float)))
(terpri)

;; Signed-word boundaries in tagged cons payloads and arithmetic results.

(dolist (x '(0 1 -1 -2 4611686018427387903 4611686018427387904
             -4611686018427387904 -4611686018427387905
             9223372036854775807 9223372036854775808
             -9223372036854775808 -9223372036854775809
             18446744073709551615 -18446744073709551616
             18446744073709551616 -18446744073709551617
             340282366920938463463374607431768211455
             -340282366920938463463374607431768211456
             340282366920938463463374607431768211457
             -340282366920938463463374607431768211457))
  (prin1 (list x (typep x 'fixnum) (typep x 'bignum)
               (integer-length x) (logcount x) (logcount (lognot x))
               (1+ x) (1- x) (+ x x)))
  (terpri))
