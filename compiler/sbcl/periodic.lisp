; Closed sums for an already interval-checked nonnegative loop.
; An integer polynomial at i and i+d has the same residue modulo d.
; Only expand small periods. Unsupported expressions keep the loop.
(defun up-poly? ((x node)) bool
  (or (= (tag x) "index") (integer? (tag x))
      (and (= (size x) 3) (ci-has " + - * " (head x))
           (up-poly? (at x 1)) (up-poly? (at x 2)))))
(defun up-eval ((x node) (i i64)) i64
  (cond ((= (tag x) "index") i)
        ((integer? (tag x)) (pos x))
        (else (let ((a (up-eval (at x 1) i)) (b (up-eval (at x 2) i)))
                (cond ((= (head x) "+") (+ a b)) ((= (head x) "-") (- a b))
                      (else (* a b)))))))
(defun up-period ((x node)) i64
  (if (and (= (size x) 3) (integer? (get x 2)) (up-poly? (at x 1)))
    (let ((c (pos (at x 2))))
      (cond ((and (ci-has " rem fast-rem " (head x)) (> c 0) (<= c 128)) c)
            ((and (= (head x) "logand") (>= c 0) (< c 128) (= (logand c (+ c 1)) 0)) (+ c 1))
            (else 0)))
    0))
(defun up-residue ((expr node) (i i64) (d i64)) i64
  (let ((v (rem (up-eval (at expr 1) i) d))) (if (< v 0) (+ v d) v)))
(defun up-sum ((term node)) node
  (let* ((test (and (iv-arity term "if" 3) (iv-arity (at term 1) "<" 2)
                    (integer? (get (at term 1) 2)) (= (get term 2) "1") (= (get term 3) "0")))
         (expr (if test (at (at term 1) 1) term)) (d (up-period expr)))
    (if (= d 0) (missing)
      (let* ((table (node "literal"))
             (total (fold (i 0 d) (v 0)
                      (let ((x (up-residue expr i d)))
                        (push! table (iv-num v))
                        (+ v (if test (if (< x (pos (at (at term 1) 2))) 1 0) x)))))
             (n (node "bound")) (k (iv-num d)))
        (iv-bin "+" (iv-bin "*" (iv-bin "/" n k) (iv-num total))
                (sr-project table (iv-bin "rem" n k)))))))
(defun up-series ((term node)) node
  (let ((n (node "bound")))
    (cond ((= (tag term) "index") (ur-triangle n))
          ((and (iv-arity term "*" 2) (= (get term 1) "index") (= (get term 2) "index"))
           (ur-power-sum n))
          ((and (iv-arity term "+" 2) (= (get term 1) "index") (integer? (get term 2))
                (>= (pos (at term 2)) 0))
           (iv-bin "+" (ur-triangle n) (iv-bin "*" n (at term 2))))
          (else (up-sum term)))))
(defun up-add ((s node) (deps node) (seed i64) (term node)) node
  (let ((sum (up-series term)))
    (if (found sum) (ur-native s deps 1000000 (repl-text (iv-bin "+" (iv-num seed) sum)))
      (ui-transition s deps seed (iv-bin "+" (node "state") term) 1000000))))
; The first k odd numbers sum to k^2, the even progression from
; zero sums to k*(k-1). Include the initial value even for n=0.
(defun up-parity ((s node) (deps node) (seed node) (even bool)) node
  (let* ((n (node "bound"))
         (k (iv-bin "shr" (if even (iv-bin "+" n (iv-num 1)) n) (iv-num 1)))
         (sum (iv-bin "*" k (if even (iv-bin "-" k (iv-num 1)) k))))
    (ur-native s deps 1000000 (repl-text (iv-bin "+" (iv-num (pos seed)) sum)))))

; Initialize counters with the contribution of all complete periods.
; The existing indexed update loop then handles only the remainder.
(defun up-frequencies ((idx node) (d i64) (count i64)) node
  (let ((bins (fold (i 0 count) (out (node "bins")) (add out (iv-num 0)))))
    (fold (i 0 d) (v 0)
      (let ((bin (at bins (up-residue idx i d))))
        (move bin (+ 1 (pos bin))) 0))
    bins))
(defun up-counters ((f node) (idx node) (count i64) (pairs i64)) unit
  (let ((d (up-period idx)))
    (if (= d 0)
      (progn (fold (i 0 pairs) (v 0)
               (progn (arm-word f (co64-pair 2 2 31 (* 2 i))) 0)) (progn0))
      (let ((bins (up-frequencies idx d count)))
        (arm-imm f 5 d)
        (arm-word f (s64-alu "udiv" true 6 1 5))
        (arm-word f (s64-madd true true 1 6 5 1))
        (fold (i 0 count) (v 0)
          (let ((freq (pos (at bins i))))
            (when (> freq 0)
              (arm-imm f 5 freq)
              (arm-word f (s64-madd false true 5 6 5 2)))
            ; STR Xt,[SP,#8*i]
            (arm-word f (+ 4177527776 (shl i 10) (if (> freq 0) 5 2))) 0))
        (progn0)))))
; A complete run of consecutive integer factors includes a multiple
; of any positive modulus no larger than the run. Zero is absorbing.
(defun up-product-period ((term node)) i64
  (if (and (ci-has " fast-rem rem " (head term)) (= (size term) 3)
           (integer? (get term 2)) (iv-arity (at term 1) "*" 2))
    (let* ((product (at term 1)) (left (= (get product 1) "state"))
           (x (at product (if left 2 1))))
      (if (and (or left (= (get product 2) "state"))
               (or (= (tag x) "index")
                   (and (iv-arity x "+" 2) (= (get x 1) "index") (integer? (get x 2)))))
        (pos (at term 2)) 0))
    0))
(defun up-shortcut ((f node) (term node)) unit
  (let ((d (up-product-period term)))
    (when (and (> d 0) (<= d 1000000))
      (arm-imm f 4 d)
      (arm-word f (s64-alu "subs" true 31 1 4))
      (arm-word f (fu64-csel 2 2 31 11))
      (arm-word f (fu64-csel 1 1 31 11)))))

; Split a modular product into four independent dependence chains.
; Each operand before a reduction is < 2*10^12. With d <= 10^6,
; x*d < 2^63, so the rounded reciprocal used by ui-remainder is exact.
(defun up-mul-mod ((f node) (rd i64) (factor i64) (q i64)) unit
  (arm-word f (s64-alu "*" true rd rd factor))
  (arm-word f (s64-reg3 2613083136 q rd 11))
  (arm-word f (s64-madd true true rd q 12 rd)))
(defun up-product-words ((seed i64) (offset i64) (d i64)) str
  (let ((f (ur-leaf-start)))
    (arm-imm f 2 seed)
    (arm-imm f 12 d)
    (arm-word f (s64-alu "subs" true 31 1 12))
    (arm-word f (fu64-csel 2 2 31 11))
    (arm-word f (fu64-csel 1 1 31 11))
    (let ((done (ui-start f)))
      (arm-imm f 11 (* 2 (+ 1 (/ 9223372036854775807 d))))
      (arm-imm f 10 4)
      (arm-imm f 3 offset)
      (fold (j 0 3) (v 0)
        (progn (arm-imm f (+ 4 j) 1) (arm-add f (+ 7 j) 3 (+ j 1)) 0))
      (arm-word f (s64-alu "subs" true 31 1 10))
      (let ((short (arm-pc f)))
        (arm-word f 0)
        (let ((pc (arm-pc f)))
          (up-mul-mod f 2 3 13)
          (fold (j 0 3) (v 0)
            (progn (up-mul-mod f (+ 4 j) (+ 7 j) (+ 14 j)) 0))
          (arm-add f 3 3 4)
          (fold (j 0 3) (v 0)
            (progn (arm-add f (+ 7 j) (+ 7 j) 4) 0))
          (arm-word f (s64-alu "-" true 1 1 10))
          (arm-word f (s64-alu "subs" true 31 1 10))
          (arm-word f (s64-branch 1409286154 (arm-pc f) pc true)))
        (up-mul-mod f 2 4 13)
        (up-mul-mod f 5 6 14)
        (up-mul-mod f 2 5 13)
        (arm-patch f short (s64-branch 1409286155 short (arm-pc f) true)))
      ; x3 holds the next factor. ui-start uses x3, so use x7 as counter.
      (arm-imm f 7 0)
      (let ((pc (arm-pc f)))
        (arm-word f (s64-alu "subs" true 31 7 1))
        (let ((end (arm-pc f)))
          (arm-word f 0)
          (up-mul-mod f 2 3 13)
          (arm-add f 3 3 1) (arm-add f 7 7 1)
          (arm-word f (s64-branch 335544320 (arm-pc f) pc false))
          (arm-patch f end (s64-branch 1409286144 end (arm-pc f) true))))
      (arm-patch f done (s64-branch 1409286144 done (arm-pc f) true)))
    (ur-leaf-end f)))
(defun up-product-offset ((term node)) i64
  (let* ((mul (at term 1)) (x (at mul (if (= (get mul 1) "state") 2 1))))
    (if (= (tag x) "index") 0 (pos (at x 2)))))
