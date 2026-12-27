; SBCL 2.6.11 src/compiler/arm64/target-insts.lisp. See COPYING and CREDITS.
; Work on extracted instruction fields. All offsets are byte offsets.
(defun di64-scaled ((size0 i64) (opc i64) (imm i64) (simd i64)) i64
  (shl imm (if (= simd 1) (logior (shl opc 2) size0) size0)))
(defun di64-pair ((opc i64) (imm i64) (simd i64)) i64
  (shl (sa-signed-lane imm 64) (+ 2 (shr opc (logxor 1 simd)))))
(defun di64-fp ((imm i64) (wide bool)) node
  (let* ((e (logand (shr imm 4) 7)) (exponent (+ (if wide 1024 128) (if (< e 4) e (- e 8)))))
    (cn-from-bits (if wide "double" "single") (shr imm 7) exponent
                  (shl (logand imm 15) (if wide 48 19)))))
(defun di64-low ((n i64)) i64 (if (= n 0) 0 (cn-trailing-zeros n)))
(defun di64-modified ((imm i64) (cmode i64)) i64
  (cond ((= (shr cmode 1) 6)
         (let ((n (shl 8 (logand cmode 1)))) (logior (shl imm n) (- (shl 1 n) 1))))
        ((< cmode 8) (shl imm (* 8 (shr cmode 1))))
        ((= cmode 11) (shl imm 8))
        (else imm)))
(defun di64-mask ((imm i64)) i64
  (fold (i 0 8) (v 0)
    (if (= (logand imm (shl 1 i)) 0) v (logior v (shl 255 (* i 8))))))
(defun di64-size ((q i64) (size0 i64) (twice bool)) str
  (let ((n (+ size0 (if twice 1 0))))
    (if (or (< size0 0) (> size0 (if (or twice (= q 0)) 2 3))) ""
      (cat (decimal (shr (shl 8 q) n)) (slice "BHSD" n (+ n 1))))))
(defun di64-element ((q i64) (size0 i64)) str
  (if (< size0 (+ 2 q)) (di64-size q size0 false) ""))
(defun di64-imm ((n i64)) str (cat "#" (decimal n)))
(defun di64-ubfm ((r i64) (end i64) (name bool)) str
  (cond ((and (/= end 63) (= r (+ end 1))) (if name "LSL" (di64-imm (- 63 end))))
        ((< end r) (if name "UBFIZ" (cat3 (di64-imm (- 64 r)) ", " (di64-imm (+ end 1)))))
        (else (if name "UBFM" (cat3 (di64-imm r) ", " (di64-imm end))))))
(defun di64-writeback ((imm i64) (mode i64)) str
  (cond ((= imm 0) "]") ((= mode 1) (cat "], " (di64-imm imm)))
        (else (cat3 ", " (di64-imm imm) (if (= mode 3) "]!" "]")))))
(defun di64-shift ((kind i64) (amount i64)) str
  (if (= amount 0) ""
    (let ((i (* kind 3)))
      (cat3 ", " (slice "LSLLSRASRROR" i (+ i 3)) (cat " " (di64-imm amount))))))
(defun di64-extend ((kind i64) (amount i64) (sp bool)) str
  (let ((i (* kind 4)))
    (cat3 ", " (if (and sp (= kind 3)) "LSL" (slice "UXTBUXTHUXTWUXTXSXTBSXTHSXTWSXTX" i (+ i 4)))
          (if (> amount 0) (cat " " (di64-imm amount)) ""))))
(defun di64-reg ((r i64) (narrow bool) (sp bool)) str
  (let ((name (if (and sp (= r 31)) "NSP" (dialect-upper (get (vm64-registers) r)))))
    (if narrow (cat "W" name) name)))
(defun di64-prfop ((rt i64)) str
  (let ((op (shr rt 3)) (kind (logand rt 7)))
    (if (or (> op 2) (> kind 5)) "NIL"
      (cat3 (cond ((= op 0) "PLDL") ((= op 1) "PLIL") (else "PSTL"))
            (decimal (+ 1 (shr kind 1))) (if (= (logand kind 1) 0) "KEEP" "STRM")))))
(defun di64-barrier ((kind i64)) str
  (cond ((= kind 15) "SY") ((= kind 14) "ST") ((= kind 13) "LD")
        ((= kind 11) "ISH") ((= kind 10) "ISHST") ((= kind 9) "ISHLD")
        ((= kind 7) "NSH") ((= kind 6) "NSHT") ((= kind 3) "OSH")
        ((= kind 2) "OSHST") ((= kind 1) "OSHLD") (else (di64-imm kind))))
(defun di64-vreg ((reg i64) (shape str)) str
  (cat3 (cat "V" (decimal reg)) "." (if (= shape "") "NIL" shape)))
(defun di64-lane ((reg i64) (index i64) (n i64)) str
  (cat3 (di64-vreg reg (slice "BHSD" index (+ index 1))) (cat "[" (decimal n)) "]"))
(defun di64-count ((opcode i64)) i64
  (cond ((or (= opcode 7) (= opcode 12)) 1)
        ((or (= opcode 10) (= opcode 8) (= opcode 28)) 2)
        ((or (= opcode 6) (= opcode 4) (= opcode 14)) 3)
        ((or (= opcode 2) (= opcode 0) (= opcode 30)) 4) (else 0)))
(defun di64-registers ((offset i64) (count i64) (shape str)) str
  (let ((parts (node "parts")))
    (fold (i 0 count) (k 0) (put parts (di64-vreg (+ offset i) shape)) k)
    (cat3 "{ " (join parts ", ") " }")))
(defun di64-immh-shift ((h i64) (b i64) (right bool)) i64
  (let* ((imm (+ (* h 8) b)) (width (shl 1 (- (cn-word-length imm) 1))) (left (- imm width)))
    (if right (- width left) left)))
(defun di64-cmode ((q i64) (mode i64) (offset i64) (op i64)) str
  (cond ((and (= mode 14) (= op 1) (= q 0)) (cat "D" (decimal offset)))
        (else (di64-vreg offset
                (cond ((= mode 14) (di64-size q (if (= op 1) 3 0) false))
                      ((and (>= mode 8) (< mode 12)) (di64-size q 1 false))
                      ((< mode 14) (di64-size q 2 false)) (else ""))))))
