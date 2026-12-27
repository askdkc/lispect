; SBCL 2.6.11 src/compiler/arm64/{call,macros}.lisp and
; src/assembly/arm64/assem-rtns.lisp RETURN-MULTIPLE. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Non-TLS ARM64 values ABI. X25 is the values pointer, X23 holds
; the tagged count. CMP XZR,XZR distinguishes multiple values.
(defun ar-add ((rd i64) (rn i64) (imm i64)) i64
  (+ 2432696320 (shl rn 5) rd
     (if (< imm 4096) (shl imm 10) (+ 4194304 (shl (shr imm 12) 10)))))
(defun ar-finish ((out node)) node
  (push! out (iv-num (ib-compare 31 31)))
  (push! out (iv-num (+ 2839543808 (shl 30 10) (shl 29 5) 29)))
  (push! out (iv-num (s64-branch-reg "ret" 30))) out)
(defun ar-fixed ((count i64)) node
  (if (= count 1) (ib-return-words true)
    (let ((out (mv-word 25 29)) (bytes0 (* count 8)))
      (if (s64-add-immediate? bytes0)
        (push! out (iv-num (ar-add 27 25 bytes0)))
        (progn (av-append out (mv-wide 9 bytes0 false)) (push! out (iv-num (s64-alu "add" true 27 25 9)))))
      (av-append out (mv-wide 23 (* 2 count) false))
      (fold (i (dt-min count 4) 4) (k 0) (av-move out (+ i 10) 26) k)
      (ar-finish out))))
(defun ar-bcond ((out node) (code i64) (position i64)) unit
  (push! out (iv-num (s64-branch (+ 1409286144 code) (size out) position true))))
; Offset labels are local word indices within this fixed-width routine.
; Copy values beyond R3 into the outgoing frame at CFP + 4 words.
(defun ar-multiple () node
  (let ((out (node "words")) (done 23) (loop0 14))
    (push! out (iv-num (ib-compare-imm 23 0)))
    (ar-bcond out 13 19)
    (push! out (iv-num (ib-compare-imm 23 4)))
    (push! out (iv-num (+ 2839543808 (shl 11 10) (shl 1 5) 10)))
    (ar-bcond out 13 21)
    (push! out (iv-num (ib-compare-imm 23 6)))
    (av-append out (mv-stack true 12 1 2))
    (ar-bcond out 13 22)
    (push! out (iv-num (ib-compare-imm 23 8)))
    (av-append out (mv-stack true 13 1 3))
    (ar-bcond out 13 done)
    (push! out (iv-num (ar-add 4 1 32))) (push! out (iv-num (ar-add 14 29 32)))
    (push! out (iv-num (+ 3506438144 (shl 8 10) (shl 23 5) 3)))
    (push! out (iv-num (+ 4043309056 (shl 2 10) (shl 3 5) 3)))
    (push! out (iv-num (+ 4160783360 (shl 1 22) (shl 4 5) 15)))
    (push! out (iv-num (+ 4160783360 (shl 14 5) 15)))
    (ar-bcond out 10 loop0)
    (push! out (iv-num (s64-branch 335544320 (size out) done false)))
    (fold (i 0 4) (k 0) (av-move out (+ i 10) 26) k)
    (av-move out 25 29)
    (push! out (iv-num (+ (s64-alu "add" true 27 29 23) (shl 2 10))))
    (ar-finish out)))
; The private Lispect component has no assembler-routine linkage table.
; Append the routine at its sole tail transfer instead of calling a host.
(defun ar-variable ((s node) (values-reg i64) (count-reg i64)) node
  (if (or (= values-reg count-reg) (not (s64-gpr? values-reg)) (not (s64-gpr? count-reg)))
    (ci-type-error s "RETURN-MULTIPLE locations")
    (let ((out (one "words" (iv-num (ib-compare-imm count-reg 2)))))
      (ar-bcond out 1 7)
      (av-append out (mv-stack true 10 values-reg 0))
      (av-append out (ib-return-words true))
      (cond ((and (= values-reg 23) (= count-reg 1))
             (av-move out 9 1) (av-move out 1 23) (av-move out 23 9))
            ((= count-reg 1) (av-move out 23 1) (av-move out 1 values-reg))
            (else (av-move out 1 values-reg) (av-move out 23 count-reg)))
      (av-append out (ar-multiple)) out)))
