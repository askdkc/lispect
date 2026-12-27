; SBCL 2.6.11 src/compiler/arm64/call.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS. Darwin non-TLS
; multiple values use Z set, OCFP as the values pointer and tagged NARGS.
(defun fu64-frame ((n i64) (rd i64)) node
  (if (<= n 4) (mv-stack false 29 27 0)
    (let ((out (mv-word rd 27)) (bytes0 (* n 8)))
      (if (< bytes0 256)
        (push! out (iv-num (+ 4160750592 (shl bytes0 12) (shl 27 5) 29)))
        (progn
          (av-append out (ao64-adjust 27 27 bytes0 9))
          (av-append out (mv-stack false 29 rd 0))))
      out)))
(defun fu64-csel ((rd i64) (yes i64) (no i64) (cond0 i64)) i64
  (+ 2592079872 (shl no 16) (shl cond0 12) (shl yes 5) rd))
(defun fu64-receive ((start i64) (count i64) (single bool)) node
  (let ((out (node "words")))
    (unless single (push! out (iv-num 0)))
    (when (>= start 0) (av-move out start 27))
    (when (and single (>= count 0)) (av-append out (mv-wide count 2 false)))
    (push! out (iv-num (av-post-store 10)))
    (unless single
      (when (>= count 0) (av-append out (mv-wide count 2 false)))
      (let ((skip (size out)))
        (push! out (iv-num 0))
        (set-at! out 0 (iv-num (s64-branch 1409286144 0 (size out) true)))
        (push! out (iv-num (co64-pair 10 11 25 0)))
        (push! out (iv-num (co64-pair 12 13 25 2)))
        (when (>= start 0) (av-move out start 25))
        (when (>= count 0) (av-move out count 23))
        (set-at! out skip (iv-num (s64-branch 335544320 skip (size out) false)))))
    out))
(defun fu64-stack-result ((s node) (out node) (tn node) (i i64) (tmp i64)) unit
  (unless (it-unused? tn)
    (let* ((stack (mv-stack? tn)) (reg (if stack tmp (pos (at tn 17))))
           (load (mv-stack true reg 25 i)) (cmp (ib-compare-imm 23 (* 2 (+ i 1)))))
      (cond ((not (or stack (mv-gpr? tn))) (ci-type-error s "stack result destination") (progn0))
            (else
             (av-move out reg 26)
             (if (>= cmp 0) (push! out (iv-num cmp))
               (progn (av-append out (mv-wide 9 (* 2 (+ i 1)) false))
                      (push! out (iv-num (ib-compare 23 9)))))
             (ar-bcond out 11 (+ (size out) 1 (size load)))
             (av-append out load)
             (when stack (av-append out (mv-stack false reg 29 (pos (at tn 17))))))))))
(defun fu64-default ((s node) (results node) (single bool) (tmp i64)) node
  (let ((out (node "words")) (n (size results)))
    (fold (i 1 (dt-min n 4)) (k 0)
      (unless (it-unused? (at results i))
        (push! out (iv-num (fu64-csel (+ i 10) 26 (+ i 10) 1)))) k)
    (cond ((> n 4)
           (push! out (iv-num (fu64-csel 25 27 25 1)))
           (av-append out (mv-wide 9 2 false))
           (push! out (iv-num (fu64-csel 23 9 23 1)))
           (fold (i 4 n) (k 0) (fu64-stack-result s out (at results i) i tmp) k)
           (av-move out 27 25))
          ((not single) (push! out (iv-num (fu64-csel 27 25 27 0))))
          (else (progn0))) out))
(defun fu64-call-name ((tail bool) (multiple bool) (named bool) (direct bool)) str
  (let ((op (cond (tail "tail-call") (multiple "multiple-call") (else "call"))))
    (cond (direct (cat3 "static-" op "-named")) (named (cat op "-named")) (else op))))
(defun fu64-templates () node
  ; Class, ordinary and static operand plans. CODEGEN-INFO includes
  ; an extra function name only for the static variant.
  (read-all "(fixed (3 1 4 (3887 259 3209 0 2953 2817) (5 7 13 1 15 2 0 14 9 11 3 4 6 8 10 12) (271))
                    (2 1 5 (3887 259 3209 0 2953) (4 6 12 1 0 8 10 2 3 5 7 9 11) ()))
             (tail (4 0 2 (3887 2953 2817) (5 7 0 9 1 2 3 6 8 4) (9))
                   (3 0 3 (3887 2953) (4 6 0 1 2 5 3) ()))
             (multiple (3 2 3 (3887 259 2953 2817 1281 2953 3209) (6 8 10 1 12 2 0 9 11 3 14 16 18 4 5 7 13 15 17) (268))
                       (2 2 4 (3887 259 2953 1281 2953 3209) (5 7 9 1 0 8 2 11 13 15 3 4 6 10 12 14) ()))"))
