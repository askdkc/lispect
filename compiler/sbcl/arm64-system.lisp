; SBCL src/compiler/arm64/system.lisp, threaded little-endian Darwin.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun sy64-mask ((opc i64) (rd i64) (x i64) (mask i64)) i64
  (s64-logical-imm 64 opc rd x (s64-logical-code mask 64)))
(defun sy64-byte ((rd i64) (base i64) (offset i64)) i64
  (+ 943718400 (shl (logand offset 511) 12) (shl base 5) rd))
(defun sy64-tbz ((reg i64) (bit i64) (delta i64)) i64
  (+ 905969664 (shl bit 19) (shl (logand delta 16383) 5) reg))
(defun sy64-tag ((x i64) (rd i64) (layout bool)) node
  (let ((out (node "words")))
    (if layout
      (progn
        (push! out (iv-num (sy64-mask 0 rd x 255)))
        (rr64-mask out 9 x 15)
        (ar-bcond out 1 5)
        (push! out (iv-num (sy64-byte rd x -15))))
      (progn
        (push! out (iv-num (sy64-mask 3 rd x 1)))
        (ar-bcond out 0 8)
        (push! out (iv-num (sy64-mask 0 rd x 255)))
        (push! out (iv-num (sy64-tbz x 1 5)))
        (push! out (iv-num (sy64-mask 0 rd x 15)))
        (push! out (iv-num (sy64-tbz x 3 3)))
        (push! out (iv-num (s64-alu "sub" true rd 31 rd)))
        (push! out (iv-num (+ 945842176 (shl rd 16) (shl x 5) rd)))))
    out))
(defun sy64-test ((s node) (x i64) (mask node)) node
  (if (not (and (bn-count? mask 65535) (> (pos mask) 0))) (ci-type-error s "header flag")
    (let* ((n (pos mask)) (first (<= n 255)) (bits (if first n (shr n 8)))
           (code (s64-logical-code bits 64)))
      (if (or (< code 0) (and (not first) (/= (logand n 255) 0))) (ci-bad s "header bit mask")
        (two "words" (iv-num (sy64-byte 9 x (if first -14 -13)))
                     (iv-num (s64-logical-imm 64 3 31 9 code)))))))
(defun sy64-set-header ((s node) (x i64) (data node) (tmp i64)) node
  (let ((out (one "words" (iv-num (sy64-byte tmp x -15)))))
    (cond ((and (= (mv-sc data) "any-reg") (mv-gpr? data))
           (push! out (iv-num (+ (s64-alu "orr" true tmp tmp (pos (at data 17))) (shl 7 10)))))
          ((and (= (mv-sc data) "immediate") (ir-kind? (at data 5) "sb-kernel::constant")
                (sx-fixnum? (at (at data 5) 8)))
           (av-append out (bo-logical "orr" tmp tmp (shl (pos (at (at data 5) 8)) 8) false)))
          (else (ci-type-error s "header data operand") (progn0)))
    (push! out (iv-num (ao64-store tmp x -15))) out))
(defun sy64-code ((kind str) (code i64) (offset i64) (rd i64) (tmp i64)) node
  (let ((out (node "words")))
    (cond ((= kind "code-trailer-ref")
           (push! out (iv-num (tl64-access true rd code -11)))
           (push! out (iv-num (+ (s64-alu "add" true rd offset rd) (shl 3 10))))
           (push! out (iv-num (+ 3506438144 (shl 15 10) (shl rd 5) rd)))
           (push! out (iv-num (+ 3093325824 (shl rd 16) (shl code 5) rd))))
          ((= kind "%closure-fun")
           (rr64-load out rd code -3)
           (push! out (iv-num (+ 3506438144 (shl 5 10) (shl rd 5) rd))))
          (else
           (push! out (iv-num (tl64-access true tmp code -7)))
           (if (= kind "compute-fun")
             (progn
               (push! out (iv-num (s64-alu "add" true tmp offset tmp)))
               (push! out (iv-num (+ 3506438144 (shl 4 10) (shl tmp 5) tmp)))
               (push! out (iv-num (s64-alu "add" true rd code tmp))))
             (progn
               (push! out (iv-num (s64-alu "add" true rd code tmp)))
               (push! out (iv-num (+ 3506438144 (shl 15 10) (shl rd 5) rd)))))))
    out))
(defun sy64-thread ((s node) (dst i64) (offset node)) node
  (if (not (and (integer? (tag offset)) (>= (pos offset) -32) (<= (pos offset) 4095)))
    (ci-type-error s "thread word offset")
    (cond ((= (pos offset) 24) (mv-word dst 21))
          ((< (pos offset) 0) (let ((out (node "words"))) (rr64-load out dst 21 (* 8 (pos offset))) out))
          (else (mv-stack true dst 21 (pos offset))))))
(defun sy64-plain ((s node) (op str)) node
  (cond ((ci-has " %compiler-barrier %data-dependency-barrier spin-loop-hint " op) (node "words"))
        ((= op "%memory-barrier") (one "words" (iv-num 3573758911)))
        ((= op "%read-barrier") (one "words" (iv-num 3573758399)))
        ((= op "%write-barrier") (one "words" (iv-num 3573758655)))
        ((= op "halt") (one "words" (iv-num (tl64-break 8 0))))
        ((= op "sb-unix::receive-pending-interrupt") (one "words" (iv-num (tl64-break 9 0))))
        (else (ci-bad s op))))
(defun sy64-next ((x i64) (tagged i64) (bits i64)) node
  (let ((out (one "words" (iv-num (ao64-begin)))))
    (rr64-load out bits x 13)
    (push! out (iv-num (sy64-mask 1 tagged bits 3)))
    (av-append out (ao64-end-reg false 9)) out))
