; Lispect ABI bridge for an immutable argument returned unchanged by
; the SBCL ARM64 XEP. Validate every instruction between entry and RET,
; including the only branch and its trap. There are no host calls here.
(defun ab-unary-code? ((data node)) bool
  (and (fc-bytes? data) (fc-layout? data 1 4) (= (nf-read data 0 8) 1)
       (let* ((start (+ (fc-offset data 0) 16)) (ret (ib-return-words true)))
         (and (= (fc-size data) (+ start 36))
              (= (nf-read data start 4) (ae-save-lr))
              (= (nf-read data (+ start 4) 4) (ib-compare-imm 23 2))
              (= (nf-read data (+ start 8) 4) (s64-branch 1409286145 2 8 true))
              (= (nf-read data (+ start 12) 4) (ae-setup-sp 2))
              (fold (i 0 4) (ok true)
                (and ok (= (nf-read data (+ start 16 (* i 4)) 4) (pos (at ret i)))))
              (= (nf-read data (+ start 32) 4) 3558867424)))))
(defun ab-unary-entry ((s node) (data node) (f node)) unit
  (if (not (ab-unary-code? data)) (progn (ci-error s "error" "unexpected ARM64 argument return") (progn0))
    (progn
      (ab-enter f)
      ; P_SB_RUN roots dispatch and input in two consecutive VALUEs.
      ; The second VALUE's object word is at 24 + 8. This call has
      ; no safepoint, allocation, or pointer escape into machine code.
      (arm-word f (+ 4181721088 (shl 4 10) (shl 1 5) 10))
      (arm-word f (+ 3531603968 (shl 2 5) 23))
      (let ((pc (arm-pc f)))
        (arm-word f 0)
        (arm-word f (ab-pair true 22 23 96))
        ; REF_OUT stores (0, object, 0) into the caller's result root.
        (arm-word f (co64-pair 31 10 22 0))
        (arm-word f (+ 4177526784 (shl 2 10) (shl 22 5) 31))
        (ab-save f true)
        (arm-word f 2432828415) (arm-word f 3596551104)
        (while (/= (rem (arm-pc f) 4) 0) (arm-word f 3573751839))
        (arm-patch f pc (s64-branch 2483027968 pc (+ (arm-pc f) 4 (/ (fc-offset data 0) 4)) false))
        (fold (i 0 (/ (size data) 4)) (k 0) (arm-word f (nf-read data (* i 4) 4)) k)
        (progn0)))))
