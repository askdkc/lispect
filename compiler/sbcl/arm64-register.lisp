; SBCL src/compiler/arm64/insts.lisp. CMUCL, Carnegie Mellon University.
; See COPYING and CREDITS. Encodings use the SBCL DEF-EMITTER fields.
(defun s64-gpr? ((n i64)) bool (and (>= n 0) (< n 32)))
(defun s64-reg3 ((base i64) (rd i64) (rn i64) (rm i64)) i64
  (require (and (s64-gpr? rd) (s64-gpr? rn) (s64-gpr? rm)) "invalid ARM64 register")
  (+ base rd (shl rn 5) (shl rm 16)))
(defun s64-register-base ((op str)) i64
  (let ((logical (shl 10 24)) (add-sub (shl 11 24)) (two-op (shl 214 21)))
    (cond ((ci-has " + add " op) add-sub)
          ((= op "adds") (+ add-sub (shl 1 29)))
          ((ci-has " - sub neg " op) (+ add-sub (shl 2 29)))
          ((ci-has " subs negs " op) (+ add-sub (shl 3 29)))
          ((ci-has " logand and " op) logical)
          ((ci-has " logior or orr " op) (+ logical (shl 1 29)))
          ((ci-has " logxor eor " op) (+ logical (shl 2 29)))
          ((= op "ands") (+ logical (shl 3 29)))
          ((= op "bic") (+ logical (shl 1 21)))
          ((ci-has " orn mvn " op) (+ logical (shl 1 29) (shl 1 21)))
          ((= op "eon") (+ logical (shl 2 29) (shl 1 21)))
          ((= op "bics") (+ logical (shl 3 29) (shl 1 21)))
          ((ci-has " mul * " op) (+ (shl 27 24) (shl 31 10)))
          ((= op "udiv") (+ two-op (shl 2 10)))
          ((= op "sdiv") (+ two-op (shl 3 10)))
          ((ci-has " lslv lsl shl " op) (+ two-op (shl 8 10)))
          ((ci-has " lsrv lsr " op) (+ two-op (shl 9 10)))
          ((ci-has " asrv asr shr " op) (+ two-op (shl 10 10)))
          ((ci-has " rorv ror " op) (+ two-op (shl 11 10)))
          (else 0))))
(defun s64-alu ((op str) (wide bool) (rd i64) (rn i64) (rm i64)) i64
  (let ((base (s64-register-base op)))
    (require (/= base 0) "unsupported register instruction")
    (s64-reg3 (+ base (if wide 2147483648 0)) rd rn rm)))
(defun s64-madd ((sub bool) (wide bool) (rd i64) (rn i64) (rm i64) (ra i64)) i64
  (require (s64-gpr? ra) "invalid multiply accumulator")
  (s64-reg3 (+ (if wide 2147483648 0) (shl 27 24) (if sub 32768 0) (shl ra 10)) rd rn rm))
(defun s64-ao-op ((op str)) i64
  (if (ci-has " + - * logand and logior or logxor shl shr " op)
    (+ 2147483648 (s64-register-base op)) 0))
