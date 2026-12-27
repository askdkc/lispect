; Lispect ARM64 entry convention and SBCL 2.6.11 arm64/{call,vm}.lisp.
; See COPYING and CREDITS. The compiler supplies a closed, single-result
; fixnum function. The ABI accepts no external addresses.
; Only the two-word SBCL control frame is live while executing the leaf.
(defun ab-pair ((load bool) (a i64) (b i64) (offset i64)) i64
  (+ (if load 2839543808 2835349504) (shl (/ offset 8) 15) (shl b 10) (shl 31 5) a))
(defun ab-service ((f node) (services node) (name str)) unit
  (let ((index (fold (i 0 (size services)) (k -1) (if (= (get services i) name) i k))))
    (require (>= index 0) "missing Lispect runtime service") (arm-service f index)))
(defun ab-save ((f node) (load bool)) unit
  (fold (i 0 6) (k 0)
    (let ((r (+ 19 (* i 2))))
      (arm-word f (ab-pair load r (+ 1 r) (* i 16)))) k)
  (progn0))
(defun ab-enter ((f node)) unit
  (arm-word f 335544321) ; B to the first instruction
  (arm-word f 3506570239) ; SUB SP,SP,#128
  (ab-save f false)
  (arm-word f (ab-pair false 0 3 96)) ; output root and service vector
  (arm-word f (ab-pair false 29 30 112)) ; old FP and LR save slot
  (arm-add f 29 31 112)
  (arm-add f 27 31 128)
  (arm-word f 3531603991) ; zero argument count
  (arm-word f 3531604218)) ; Lispect NIL descriptor (7)
(defun ab-leave ((f node) (services node) (display bool)) unit
  (arm-word f (ch64-shift 19 10 -1 true)) ; ASR X19,X10,#1
  (arm-word f (ab-pair true 22 23 96))
  ; Allocate the temporary string in the precise root arena. A collection
  ; during P_NODE must see it even when the caller's output is unrooted.
  (arm-word f 3531604000) (ab-service f services "enter")
  (arm-add f 20 0 0)
  (arm-word f 4177527443) ; STR X19,[X20]
  (arm-add f 1 20 0) (ab-service f services "p_decimal")
  (arm-add f 0 22 0) (arm-add f 1 20 0) (ab-service f services "p_node")
  (when display
    (arm-add f 0 20 0) (arm-add f 1 22 0) (ab-service f services "p_tag")
    (arm-add f 0 22 0) (arm-add f 1 20 0) (ab-service f services "p_print"))
  (arm-add f 0 20 0) (ab-service f services "leave")
  (ab-save f true)
  (arm-word f 2432828415) ; ADD SP,SP,#128
  (arm-word f 3596551104))
(defun ab-link ((s node) (data node) (display bool)) str
  (if (not (and (fc-bytes? data) (fc-layout? data 1 4) (= (nf-read data 0 8) 1)))
    (progn (ci-error s "error" "invalid leaf code layout") "")
    (let* ((words (node "words")) (f (add (add (two "entry" (ci-nil) (ci-nil)) (ci-nil)) words))
           (services (at (arm-unit) 0)))
      (ab-enter f)
      (let ((pc (arm-pc f)))
        (arm-word f 0)
        (ab-leave f services display)
        (while (/= (rem (arm-pc f) 4) 0) (arm-word f 3573751839))
        (arm-patch f pc (s64-branch 2483027968 pc (+ (arm-pc f) 4 (/ (fc-offset data 0) 4)) false))
        (fold (i 0 (/ (size data) 4)) (k 0) (arm-word f (nf-read data (* i 4) 4)) k)
        (cat "// lispect-arm64-v1\n" (join words "\n"))))))

; Only admit the closed immediate-return leaf emitted by the current
; port. Check the entire executed range independently of user-modifiable
; template tables. Broader calling conventions need their own ABI checks.
(defun ab-fixnum-code? ((data node) (value node)) bool
  (and (sx-fixnum? value) (fc-bytes? data) (fc-layout? data 1 4)
       (= (nf-read data 0 8) 1)
       (let* ((start (+ (fc-offset data 0) 16)) (end (fc-size data))
              (body (mv-wide 10 (shl (pos value) 1) true)) (ret (ib-return-words true)))
         (and (= (+ start (* 4 (+ 2 (size body) (size ret)))) end)
              (= (nf-read data start 4) (ae-save-lr))
              (= (nf-read data (+ start 4) 4) (ae-setup-sp 2))
              (fold (i 0 (size body)) (ok true)
                (and ok (= (nf-read data (+ start 8 (* i 4)) 4) (pos (at body i)))))
              (fold (i 0 (size ret)) (ok true)
                (and ok (= (nf-read data (+ (- end 16) (* i 4)) 4) (pos (at ret i)))))))))

; Decode only enough metadata to check a previously emitted fixnum
; leaf. The canonical sequence check includes every executable word.
(defun ab-decode ((data node)) node
  (if (not (and (fc-bytes? data) (fc-layout? data 1 4))) (missing)
    (let* ((start (+ (fc-offset data 0) 24)) (end (- (fc-size data) 16)) (n (/ (- end start) 4)))
      (if (not (and (>= n 1) (<= n 4) (= (+ start (* n 4)) end))) (missing)
        (let* ((raw (fold (i 0 n) (value 0)
                     (let* ((word (nf-read data (+ start (* i 4)) 4))
                            (part (logand (shr word 5) 65535))
                            (shift (* (logand (shr word 21) 3) 16)))
                       (if (and (= i 0) (= (logand (shr word 29) 3) 0))
                         (logxor -1 (shl part shift)) (s64-field value shift 16 part)))))
               (value (iv-num (shr raw 1))))
          (if (and (= (logand raw 1) 0) (ab-fixnum-code? data value)) value (missing)))))))
