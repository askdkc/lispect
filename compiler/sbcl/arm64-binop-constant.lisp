; SBCL 2.6.11 src/compiler/arm64/arith.lisp DEFINE-BINOP constant
; cases. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(defun bo-logical-code ((op str) (word i64) (width i64) (tagged bool)) i64
  (let ((code (s64-logical-code word width)))
    (if (and (< code 0) tagged (= op "and"))
      (s64-logical-code (logior word 1) width) code)))
(defun bo-logical ((op str) (rd i64) (rn i64) (word i64) (tagged bool)) node
  (let* ((opcode (cond ((= op "and") 0) ((= op "orr") 1) (else 2)))
         (code (bo-logical-code op word 64 tagged))
         (narrow (and (< code 0) (= op "and") (>= word 0) (<= word 4294967295)))
         (imm (if narrow (bo-logical-code op word 32 tagged) code)))
    (if (< imm 0)
      (add (mv-wide 9 word false) (iv-num (s64-alu op true rd rn 9)))
      (one "words" (iv-num (s64-logical-imm (if narrow 32 64) opcode rd rn imm))))))
(defun bo-constant-words ((row node) (rd i64) (rn i64) (value node)) node
  (let* ((tagged (= (get row 2) "fixnum")) (op (get row 3))
         (word (if tagged (shl (pos value) 1) (cn-low-word value)))
         (mag (if (< word 0) (- word) word)))
    (cond ((ci-has " and orr eor " op) (bo-logical op rd rn word tagged))
          ((and (= op "sub") tagged (= word (shl 1 63))) (bo-logical "eor" rd rn word false))
          ((s64-add-immediate? mag)
           (let ((sub (/= (= op "sub") (< word 0))))
             (one "words" (iv-num (+ (if sub 3506438144 2432696320) (shl rn 5) rd
               (if (< mag 4096) (shl mag 10) (+ 4194304 (shl (shr mag 12) 10))))))))
          (else (add (mv-wide 9 word false) (iv-num (s64-alu op true rd rn 9)))))))
