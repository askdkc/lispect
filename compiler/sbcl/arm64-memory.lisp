; SBCL 2.6.11 src/compiler/arm64/{memory,cell}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Compute a cell address from an unboxed constant or a tagged fixnum.
(defun me64-address ((object i64) (index i64) (literal node) (offset i64) (lowtag i64) (addr i64)) node
  (let* ((constant (found literal)) (n (+ offset (if constant (pos literal) 0)))
         (delta (- (* n 8) lowtag)) (out (node "words")) (base (if constant object addr)))
    (unless constant (push! out (iv-num (+ (s64-alu "add" true addr object index) (shl 2 10)))))
    (av-append out (af-adjust (< delta 0) addr base (if (< delta 0) (- delta) delta))) out))
(defun me64-slot ((load bool) (rt i64) (base i64) (offset i64) (lowtag i64)) node
  (let ((n (- (* offset 8) lowtag)))
    (if (s64-fits-signed? n 9)
      (one "words" (iv-num (+ (if load 4164943872 4160749568) (shl (logand n 511) 12) (shl base 5) rt)))
      (cc64-memory load false rt base 8 n))))
(defun me64-card ((address i64) (temp i64)) node
  ; 65536-byte pages, 32 cards per page. GENESIS patches IMMS.
  (two "words" (iv-num (+ 3544186880 (shl 11 16) (shl address 5) temp))
       (iv-num (+ 941647872 (shl temp 16) (shl 28 5) 31))))
(defun me64-cas ((old i64) (new i64) (rd i64) (addr i64) (lse bool)) node
  (let ((out (node "words")))
    (if lse
      (progn (av-move out rd old)
             (push! out (iv-num (+ 3370187776 (shl rd 16) (shl addr 5) new))))
      (progn
        (push! out (iv-num 3573759903))
        (push! out (iv-num (+ 3361700864 (shl addr 5) rd)))
        (push! out (iv-num (ib-compare rd old)))
        (ar-bcond out 1 6)
        (push! out (iv-num (+ 3356097536 (shl addr 5) new)))
        (push! out (iv-num (s64-branch 3036676105 5 1 true)))
        (push! out (iv-num 3573759839))
        (push! out (iv-num 3573759935))))
    out))
(defun me64-hash ((object i64) (rd i64) (header i64) (base i64) (lse bool)) node
  (let ((out (one "words" (iv-num (+ 3506438144 (shl 3 10) (shl object 5) base)))))
    (if lse
      (progn (av-append out (mv-wide header 256 false))
             (push! out (iv-num (+ 4162859008 (shl header 16) (shl base 5) 31))))
      (progn
        (push! out (iv-num (+ 3361733632 (shl base 5) header)))
        (push! out (iv-num (s64-logical-imm 64 1 header header (s64-logical-code 256 64))))
        (push! out (iv-num (+ 3356097536 (shl base 5) header)))
        (push! out (iv-num (s64-branch 3036676105 4 1 true)))))
    (av-move out rd object) out))
(defun me64-pair ((s node) (args node) (out node) (addr i64)) node
  (let ((words (node "words")))
    (fold (i 0 4) (k 0) (av-move words (+ i 10) (vg-reg s args (+ i 2))) k)
    (push! words (iv-num (+ 1214315520 (shl 10 16) (shl addr 5) 12)))
    (av-move words (vg-reg s out 0) 10)
    (av-move words (vg-reg s out 1) 11) words))
