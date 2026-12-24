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

;; Stock differential: the terminating arithmetic LOOP value remains visible.
(terpri)
(prin1 (loop for x from 10 above 0 do (progn) finally (return x)))
(terpri)


;; Compare field rendering and residual FORMATTER arguments on both engines.
(dolist (n '(0 -1 12 19 20 -21 100 101 1000 1000001 12345678901234567890))
  (prin1 (list (format nil "~R" n) (format nil "~:R" n)
               (format nil "~20,'0,'_,4:@D" n)
               (format nil "~:O" n) (format nil "~@B" n)
               (format nil "~36,8,'0R" n)))
  (terpri))
(dolist (n '(1 9 14 49 499 1999 3999))
  (prin1 (list (format nil "~@R" n) (format nil "~:@R" n)))
  (terpri))
(prin1 (list (format nil "~10,3,1,'*@A" "雨")
             (format nil "~v,v,v,vS" 10 3 1 #\. "A")
             (format nil "~? ~D" "~:D" '(1234) 22)
             (format nil "~@? ~A" "~8,'0X" 42 5)
             (with-output-to-string (s)
               (let ((rest (funcall (formatter "~4,'0B") s 7 :tail)))
                 (format s "~A" (car rest))))))
(terpri)

(defun probe-divide (a b)
  (multiple-value-bind (q r) (truncate a b)
    (assert (= a (+ (* q b) r)))
    (assert (< (abs r) (abs b)))
    (assert (or (zerop r) (eq (minusp a) (minusp r))))
    (prin1 (list q r))
    (terpri)))
(dolist (a '(1000000000000000000 999999999999999999999999999
             1000000000000000000000000000 9223372036854775808
             1000000000000000001000000000000000001
             538149026984036250918432080277690600095031372003841677679477198675200000000
             999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999
             340282366920938463463374607431768211455))
  (dolist (b '(1 2 3 10 268435456 999999999 1000000000 1000000001
               999999999999999999 1000000000000000000 1000000000000000001 4611686018427387904
               9223372036854775808 999999999999999999999999999
               500000000000000000000000001 500000000999999999000000001
               99999999999999999999999999999999999999999999999999))
    (probe-divide a b)
    (probe-divide a (- b))
    (probe-divide (- a) b)
    (probe-divide (- a) (- b))))
(let ((x 12345678901234567890123456789))
  (dotimes (i 240)
    (setq x (mod (+ (* x 15485863) 982451653) 1000000000000000000000000000000000000000000000000000000000001))
    (let ((y (1+ (mod x (expt 10 (1+ (mod i 49)))))))
      (probe-divide x y)
      (probe-divide (- x) (- y)))))
(probe-divide (1- (ash 1 2048)) (1+ (ash 1 997)))
t
