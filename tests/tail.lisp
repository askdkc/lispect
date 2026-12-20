; Each program runs through the default compiler and through C explicitly.
(defun t-tail ((src str) (expected str)) unit
  (t-has (t-cli "emit-c -" src) "goto tail;")
  (t-compare src "" expected)
  (t-equal (t-cli "run --c -" src) expected))
(defun test-tail () unit
  (t-section "parallel parameter replacement and deep unit recursion")
  (t-tail "
    (defun swap ((a i64) (b i64) (n i64)) i64
      (if (<= n 0) a (let ((k (- n 1))) (swap b a k))))
    (print (swap 1 2 100001))
    (defun do-n ((n i64)) unit (when (> n 0) (do-n (- n 1))))
    (do-n 2500)
    (print (swap 7 9 1000000))" "2\n7\n")
  (t-section "multiple tail sites, short circuit and macro expansion")
  (t-tail "
    (defmacro again (n a) `(walk ,n ,a))
    (defun walk ((n i64) (a i64)) i64
      (cond ((= n 0) a)
            ((= (rem n 2) 0) (progn (assert true) (again (- n 1) (+ a 1))))
            (else (let* ((m (- n 1)) (b (+ a 2))) (walk m b)))))
    (defun descend ((n i64)) bool
      (or (= n 0) (and (> n 0) (descend (- n 1)))))
    (defun down ((n i64)) unit (unless (= n 0) (down (- n 1))))
    (down 5000)
    (print (walk 10000 0)) (print (descend 5000)) (print (descend -1))"
    "15000\ntrue\nfalse\n")
  (t-section "argument effects run once from left to right")
  (t-tail "
    (defun step ((n i64) (a i64) (b i64)) i64
      (if (= n 0) (+ (* 10 a) b)
        (step (- n 1) (progn (print a) b) (progn (print b) a))))
    (print (step 3 1 2))" "1\n2\n2\n1\n1\n2\n21\n")
  (t-section "traced tail arguments and closure captures")
  (t-tail "
    (defun keep ((n i64) (a node) (b node) (f (fn () str))) str
      (gc)
      (if (= n 0) (cat (tag a) (funcall f))
        (keep (- n 1) b (node (decimal n)) (lambda () str (gc) (tag a)))))
    (print (keep 2500 (node \"a\") (node \"b\") (lambda () str \"c\")))" "23\n")
  (t-section "preconditions are rechecked and postconditions still unwind")
  (let ((src "(defun f ((n i64)) i64 (requires (>= n 0)) (f (- n 1))) (f 3000)"))
    (t-runtime-error src "requires failed")
    (t-fail (t-run "run --c -" src) "requires failed"))
  (let ((src "(defun f ((n i64)) i64 (ensures (/= n 1)) (if (= n 0) 0 (f (- n 1)))) (f 2)"))
    (assert (not (repl-contains (t-cli "emit-c -" src) "goto tail;")))
    (t-runtime-error src "ensures failed"))
  (t-section "verification and inference accept deep direct recursion")
  (let ((src "(defun count-down ((n i64)) i64 (requires (>= n 0)) (decreases n)
                 (if (= n 0) 42 (count-down (- n 1))))
               (print (count-down 100000))"))
    (t-equal (t-cli "run --verified -" src) "42\n"))
  (t-equal (t-cli "repl" "(defun descend (n) (if (= n 0) 42 (descend (- n 1))))\n(descend 100000)\n") "42\n")
  (t-section "nested calls retain their continuations")
  (let ((src "
    (defun a ((x i64)) i64 (if (= x 0) 0 (let ((y (a (- x 1)))) (+ 1 y))))
    (defun b ((x i64)) bool (if (= x 0) true (and (b (- x 1)) false)))
    (defun c ((x i64)) i64 (if (= x 0) 0 (progn (c (- x 1)) x)))
    (defun d ((x i64)) i64 (if (= x 0) 0 (funcall (lambda () i64 (d (- x 1))))))
    (defun e ((x i64)) i64 (if (= x 0) 0 (fold (i 0 2) (s 0) (e (- x 1)))))
    (print (a 3)) (print (b 3)) (print (c 3)) (print (d 3)) (print (e 3))"))
    (assert (not (repl-contains (t-cli "emit-c -" src) "goto tail;")))
    (t-compare src "" "3\nfalse\n3\n0\n0\n")))
