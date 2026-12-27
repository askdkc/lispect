; SBCL 2.6.11 src/assembly/arm64/alloc.lisp ALLOC-TLS-INDEX and
; src/compiler/arm64/macros.lisp. See COPYING and CREDITS.
; W0 holds the TLS index. X1 is the address of the high lock word
; of *FREE-TLS-INDEX*. On little endian the index is four bytes earlier.
(defun tl64-access ((load bool) (reg i64) (base i64) (off i64)) i64
  (+ (if load 3091202048 3087007744) (shl (logand off 511) 12) (shl base 5) reg))
(defun tl64-break ((trap i64) (arg i64)) i64
  (+ 3558866944 (shl (+ (shl arg 8) trap) 5)))
(defun tl64-routine ((offset i64)) node
  (let* ((out (node "words")) (retry 2) (release 15) (full 22)
         (unlock (+ 2292186112 (shl 1 5) 31)))
    (push! out (iv-num (ar-add 1 26 (+ offset (- 16 15) 4))))
    (push! out (iv-num (ao64-begin)))
    (push! out (iv-num (+ 2287991808 (shl 1 5))))
    (push! out (iv-num (s64-branch 3036676096 (size out) retry true)))
    (push! out (iv-num (+ 2281733120 (shl 1 5) 26)))
    (push! out (iv-num (s64-branch 3036676096 (size out) retry true)))
    (push! out (iv-num (tl64-access true 0 20 (- 4 15))))
    (push! out (iv-num (s64-branch 3036676096 (size out) release true)))
    (push! out (iv-num (tl64-access true 0 1 -4)))
    (push! out (iv-num (+ 4181721088 (shl 32 10) (shl 21 5) 9)))
    (push! out (iv-num (s64-alu "subs" false 31 0 9)))
    (push! out (iv-num (s64-branch 1409286146 (size out) full true)))
    (push! out (iv-num (+ 285212672 (shl 8 10) 9)))
    (push! out (iv-num (tl64-access false 9 1 -4)))
    (push! out (iv-num (tl64-access false 0 20 (- 4 15))))
    (require (= (size out) release) "TLS lock release label")
    (push! out (iv-num unlock))
    (each (ao64-end-reg true 1) (lambda ((w node)) unit (push! out w)))
    (push! out (iv-num (s64-branch-reg "ret" 30)))
    (require (= (size out) full) "TLS exhaustion label")
    (push! out (iv-num unlock))
    (push! out (iv-num (tl64-break (+ 16 24) 31))) out))
