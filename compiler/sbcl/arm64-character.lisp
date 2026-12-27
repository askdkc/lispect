; SBCL 2.6.11 src/compiler/arm64/{char,move,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun ch64-code ((d i64) (x i64) (boxed-x bool) (boxed-d bool)) node
  (cond (boxed-x (one "words" (iv-num (ch64-shift d x (if boxed-d -7 -8) false))))
        (boxed-d (one "words" (iv-num (ch64-shift d x 1 false))))
        (else (ch64-copy d x))))
(defun ch64-character ((d i64) (x i64) (boxed-x bool) (boxed-d bool)) node
  (cond (boxed-d (ch64-tag d x (if boxed-x 7 8)))
        (boxed-x (one "words" (iv-num (ch64-shift d x -1 false))))
        (else (ch64-copy d x))))
; Keep the unboxed operand in Rn. If this exchanges X and Y the
; comparison's condition is reversed, not complemented.
(defun ch64-compare ((x i64) (y i64) (boxed-x bool) (boxed-y bool) (flag str)) node
  (let* ((swap (and boxed-x (not boxed-y))) (rn (if swap y x)) (rm (if swap x y))
         (cond0 (cond ((not swap) flag) ((= flag "gt") "lt") ((= flag "lt") "gt") (else flag)))
         (shift (if (= boxed-x boxed-y) 0 (+ (shl 2 22) (shl 8 10)))))
    (two "compare" (iv-num (+ (s64-alu "subs" true 31 rn rm) shift)) (node cond0))))
(defun ch64-immediate? ((x node)) bool
  (and (= (tag x) "char") (s64-add-immediate? (pos (dl-char-code x)))))
(defun ch64-base ((kind str) (x i64) (tmp i64)) node
  (cond ((= kind "base-char-p-character-reg")
         (one "words" (iv-num (ib-compare-imm x 128))))
        ((= kind "base-char-p-character")
         (one "words" (iv-num (s64-logical-imm 64 3 31 x (s64-logical-code -32768 64)))))
        (else
          (two "words" (iv-num (s64-logical-imm 64 0 tmp x (s64-logical-code (logxor 32512 -1) 64)))
               (iv-num (ib-compare-imm tmp 81))))))
