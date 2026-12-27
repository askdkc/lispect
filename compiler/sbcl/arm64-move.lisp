; SBCL 2.6.11 src/compiler/arm64/{move,macros,insts}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; MOVZ/MOVN followed by MOVK for non-default halfwords. Descriptor
; registers must not hold an odd partially materialized pointer.
(defun mv-half ((v i64) (i i64)) i64 (logand (shr v (* 16 i)) 65535))
(defun mv-wide ((rd i64) (v i64) (descriptor bool)) node
  (let* ((zeros (fold (i 0 4) (n 0) (+ n (if (= (mv-half v i) 0) 1 0))))
         (ones (fold (i 0 4) (n 0) (+ n (if (= (mv-half v i) 65535) 1 0))))
         (invert (and (> ones zeros) (or (not descriptor) (= (logand v 1) 0))))
         (skip (if invert 65535 0)) (words (node "words")))
    (if (= v (if invert -1 0))
      (push! words (iv-num (+ (if invert 2457862144 3531603968) rd)))
      (progn (fold (j 0 4) (k 0)
        (let* ((i (if (and descriptor (/= (logand v 1) 0)) (- 3 j) j)) (h (mv-half v i)))
          (when (/= h skip)
            (let* ((first (= (size words) 0)) (neg (and first invert))
                   (base (cond (neg 2457862144) (first 3531603968) (else 4068474880))))
              (push! words (iv-num (s64-move-wide (+ base (shl i 21) rd)
                                      (if neg (logxor h 65535) h)))))) k))
      (progn0)))
    words))
; LDR/STR with an unsigned 12-bit scaled offset. Larger frames use
; TMP (X9) as a byte offset. X29 is the Lisp control frame pointer.
(defun mv-stack ((load bool) (reg i64) (base i64) (slot i64)) node
  (let ((opcode (+ (shl 3 30) (if load (shl 1 22) 0) (shl base 5) reg)))
    (if (< slot 4096)
      (one "words" (iv-num (+ 956301312 opcode (shl slot 10))))
      (add (mv-wide 9 (shl slot 3) false)
           (iv-num (+ 941623296 opcode (shl 9 16) (shl 3 13)))))))
(defun mv-sc ((tn node)) str
  (let ((sc (at tn 16))) (if (ci-null sc) "" (ci-name (at sc 1)))))
(defun mv-gpr? ((tn node)) bool
  (and (ci-has " any-reg descriptor-reg signed-reg unsigned-reg character-reg sap-reg non-descriptor-reg " (mv-sc tn))
       (integer? (get tn 17)) (s64-gpr? (pos (at tn 17)))))
(defun mv-word ((rd i64) (rn i64)) node
  (one "words" (iv-num (s64-alu "orr" true rd 31 rn))))
(defun mv-immediate ((s node) (table node) (x node) (y node)) node
  (let* ((v (at (at x 5) 8)) (rd (pos (at y 17))) (name (mv-sc y))
         (boxed (or (= name "descriptor-reg") (= name "any-reg"))))
    (cond ((and (sx-fixnum? v) (or boxed (= name "signed-reg") (= name "unsigned-reg")))
           (mv-wide rd (if boxed (shl (pos v) 1) (pos v)) boxed))
          ((and (= (tag v) "char") (or boxed (= name "character-reg")))
           (let ((code (pos (dl-char-code v))))
             (mv-wide rd (if boxed (logior (shl code 8) 81) code) boxed)))
          ((and boxed (ci-null v)) (mv-word rd 26))
          ((and boxed (not (ci-null (vm64-static-symbol table v))))
           (let ((offset (al-symbol-offset (pos (vm64-static-symbol table v)))))
             (one "words" (iv-num (+ 2432696320 (shl offset 10) (shl 26 5) rd)))))
          (else (ci-unsupported s "ARM64 immediate representation")))))
(defun mv-stack? ((tn node)) bool
  (and (= (mv-sc tn) "control-stack") (integer? (get tn 17))
       (>= (pos (at tn 17)) 0) (< (pos (at tn 17)) 2097152)))
; Non-descriptor saves live relative to the current number frame.
; A SINGLE-STACK index counts words although STR S writes four bytes.
(defun mv-number-slot? ((tn node)) bool
  (and (ci-has " signed-stack unsigned-stack sap-stack character-stack single-stack double-stack " (mv-sc tn))
       (integer? (get tn 17)) (>= (pos (at tn 17)) 0) (< (pos (at tn 17)) 2097152)))
(defun mv-number ((s node) (load bool) (reg node) (mem node)) node
  (let* ((kind (mv-sc mem)) (cls (cat (slice kind 0 (- (bytes kind) 6)) "-reg"))
         (fp (ci-has " single-reg double-reg " cls)))
    (if (not (and (= (mv-sc reg) cls) (if fp (ch64-fpr? reg) (mv-gpr? reg))))
      (ci-type-error s "number stack register class")
      (cc64-memory load fp (pos (at reg 17)) 24 (if (= cls "single-reg") 4 8) (* 8 (pos (at mem 17)))))))
(defun mv-generate ((s node) (table node) (x node) (y node) (fp i64)) node
  (cond ((or (not (tn-valid? x)) (not (tn-valid? y))) (ci-type-error s "MOVE operands"))
        ((mv-number-slot? x) (mv-number s true y x))
        ((mv-number-slot? y) (mv-number s false x y))
        ((or (ch64-fpr? x) (ch64-fpr? y)) (ch64-float s x y))
        ((and (mv-gpr? x) (mv-gpr? y)) (ch64-coerce s x y (mv-sc x) (mv-sc y)))
        ((and (= fp 29) (not (ci-null (at x 17))) (tn-location= x y)) (node "words"))
        ((and (= (mv-sc x) "immediate") (mv-gpr? y) (= (size (at x 5)) 9)) (mv-immediate s table x y))
        ((and (mv-stack? x) (mv-gpr? y)) (mv-stack true (pos (at y 17)) 29 (pos (at x 17))))
        ((and (mv-stack? y) (or (mv-gpr? x) (= (mv-sc x) "zero")) (s64-gpr? fp))
         (mv-stack false (if (= (mv-sc x) "zero") 31 (pos (at x 17))) fp (pos (at y 17))))
        ((and (mv-gpr? y) (= (mv-sc x) "zero")) (mv-word (pos (at y 17)) 31))
        (else (ci-unsupported s "unallocated or incompatible ARM64 MOVE"))))
