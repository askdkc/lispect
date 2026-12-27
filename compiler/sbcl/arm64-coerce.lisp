; SBCL 2.6.11 src/compiler/arm64/{char,move,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; LSL/LSR are UBFM aliases. ASR uses SBFM. A positive shift is left.
(defun ch64-shift ((d i64) (x i64) (shift i64) (signed bool)) i64
  (let ((r (logand (- shift) 63)) (end (if (> shift 0) (- 63 shift) 63)))
    (+ (if signed 2470445056 3544186880) (shl r 16) (shl end 10) (shl x 5) d)))
(defun ch64-tag ((d i64) (x i64) (shift i64)) node
  (two "words" (iv-num (ch64-shift d x shift false))
       (iv-num (+ 2432696320 (shl 81 10) (shl d 5) d))))
(defun ch64-copy ((d i64) (x i64)) node
  (if (= d x) (node "words") (one "words" (iv-num (s64-alu "orr" true d 31 x)))))
(defun ch64-boxed? ((sc str)) bool (or (= sc "any-reg") (= sc "descriptor-reg")))
(defun ch64-word? ((sc str)) bool (or (= sc "signed-reg") (= sc "unsigned-reg")))
(defun ch64-fixnum? ((tn node)) bool
  (let ((pt (at tn 3)))
    (or (and (> (size pt) 1) (ci-has " fixnum sb-vm::positive-fixnum " (ci-key (at pt 1))))
        (= (ci-key (at tn 4)) "fixnum"))))
(defun ch64-coerce ((s node) (x node) (y node) (src str) (dst str)) node
  (let ((d (pos (at y 17))) (a (pos (at x 17))))
    (cond ((and (ch64-boxed? src) (= dst "sap-reg"))
           (one "words" (iv-num (+ 4167012352 (shl a 5) d))))
          ((or (and (= src "sap-reg") (= dst "unsigned-reg"))
               (and (= dst "sap-reg") (= src "unsigned-reg"))) (ch64-copy d a))
          ((and (ch64-boxed? src) (= dst "character-reg")) (one "words" (iv-num (ch64-shift d a -8 false))))
          ((and (= src "character-reg") (ch64-boxed? dst)) (ch64-tag d a 8))
          ((and (ch64-boxed? src) (ch64-word? dst))
           (if (or (ch64-fixnum? x) (ch64-fixnum? y)) (one "words" (iv-num (ch64-shift d a -1 true)))
             (ci-unsupported s "integer unboxing requires bignum dispatch")))
          ((and (ch64-word? src) (ch64-boxed? dst))
           (if (or (ch64-fixnum? x) (ch64-fixnum? y)) (one "words" (iv-num (ch64-shift d a 1 false)))
             (ci-unsupported s "boxing requires bignum allocation")))
          ((or (= src dst) (and (ch64-boxed? src) (ch64-boxed? dst))
               (and (ch64-word? src) (ch64-word? dst)))
           (ch64-copy d a))
          (else (ci-unsupported s "incompatible GPR classes")))))

; ARM64 FLOAT.LISP, scalar MOVE and coercions. X9 is the reserved TMP.
(defun ch64-fpr? ((tn node)) bool
  (and (ci-has " single-reg double-reg " (mv-sc tn)) (integer? (get tn 17)) (s64-gpr? (pos (at tn 17)))))
(defun ch64-fmov ((dst i64) (src i64) (double bool)) i64
  (+ (if double 2657550336 505872384) (shl src 5) dst))
(defun ch64-float-constant ((s node) (v node) (d i64) (double bool)) node
  (if (/= (tag v) (if double "double" "single")) (ci-type-error s "float immediate format")
    (let ((bits (cn-float-bits v)))
      (if (= bits 0) (one "words" (iv-num (ch64-fmov d 31 double)))
        (add (mv-wide 9 (if double bits (logand bits 4294967295)) false)
             (iv-num (ch64-fmov d 9 double)))))))
(defun ch64-float ((s node) (x node) (y node)) node
  (let ((src (mv-sc x)) (dst (mv-sc y)) (a (at x 17)) (b (at y 17)))
    (cond ((and (ch64-fpr? x) (ch64-fpr? y) (= src dst))
           (if (= (pos a) (pos b)) (node "words")
             (one "words" (iv-num (+ (if (= src "single-reg") 505430016 509624320) (shl (pos a) 5) (pos b))))))
          ((and (ch64-fpr? y) (ci-has " constant immediate fp-immediate " src) (= (size (at x 5)) 9))
           (ch64-float-constant s (at (at x 5) 8) (pos b) (= dst "double-reg")))
          ((and (ch64-fpr? y) (mv-gpr? x) (ch64-boxed? src))
           (if (= dst "single-reg")
             (two "words" (iv-num (ch64-shift 9 (pos a) -32 false)) (iv-num (ch64-fmov (pos b) 9 false)))
             (one "words" (iv-num (+ 4234121216 (shl (pos a) 5) (pos b))))))
          ((and (= src "single-reg") (ch64-fpr? x) (ch64-boxed? dst) (mv-gpr? y))
           (add (two "words" (iv-num (+ 505806848 (shl (pos a) 5) 9)) (iv-num (ch64-shift 9 9 32 false)))
                (iv-num (+ 2432696320 (shl 25 10) (shl 9 5) (pos b)))))
          (else (ci-unsupported s "ARM64 float move or double allocation")))))
