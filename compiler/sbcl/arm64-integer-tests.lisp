; SBCL 2.6.11 src/compiler/arm64/type-vops.lisp, integer range tests.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun tp64-pair-flags ((op str) (lo i64)) node
  (let ((hi (+ lo 1)))
    (cond ((= op "signed-byte-64-p/s128")
           (one "program" (iv-num (+ (ib-compare hi lo) (shl 2 22) (shl 63 10)))))
          ((= op "unsigned-byte-64-p/s128") (one "program" (iv-num (ib-compare-imm hi 0))))
          (else
           (let ((out (one "program" (iv-num (ch64-shift 9 lo -62 true)))))
             (push! out (iv-num (s64-alu "adds" true 31 lo lo)))
             (push! out (iv-num (+ 4198498304 (shl 9 16) (shl 7 12) (shl hi 5)))) out)))))
(defun tp64-cmp-value ((out node) (x i64) (n i64)) unit
  (let ((imm (ib-compare-imm x n)))
    (if (>= imm 0) (push! out (iv-num imm))
      (progn (av-append out (mv-wide 9 n false)) (push! out (iv-num (ib-compare x 9)))))))
; The tagged header is (length << 8) + 17. Shifting by five gives
; exactly the byte offset of the last digit from the header.
(defun tp64-last-digit ((out node) (x i64) (header i64) (digit i64) (no i64)) unit
  (rr64-load out header x -15)
  (push! out (iv-num (sy64-mask 0 9 header 255)))
  (push! out (iv-num (ib-compare-imm 9 17))) (tp64-b out "ne" no)
  (push! out (iv-num (+ (s64-alu "add" true digit x header) (shl 1 22) (shl 5 10))))
  (rr64-load out digit digit -15))
(defun tp64-wide-unsigned ((x i64) (digit i64) (tmp i64) (width i64) (neg bool)) node
  (let ((out (node "program")) (left (rem width 64)) (yes (if neg 1 0)) (no (if neg 0 1)))
    (push! out (iv-num (sy64-mask 0 digit x (logior (shl 1 63) 15))))
    (tp64-bit out digit 0 false 3)
    (push! out (iv-num (- (ib-compare-imm digit 15) 2147483648)))
    (tp64-b out "ne" no)
    (tp64-last-digit out x tmp digit no)
    (push! out (iv-num (ch64-shift tmp tmp -8 false)))
    (tp64-cmp-value out tmp (+ 1 (/ width 64)))
    (tp64-b out "gt" no) (tp64-b out "lt" 3)
    (if (= left 0) (push! out (two "cbnz" (iv-num digit) (iv-num no)))
      (progn
        (push! out (iv-num (sy64-mask 3 31 digit (shl -1 left))))
        (tp64-b out "eq" yes) (tp64-b out "" no)))
    (push! out (one "label" (iv-num 3))) (tp64-bit out digit 63 neg 0)
    out))
(defun tp64-fix-compare ((out node) (cc str) (x i64) (reg i64) (imm node) (yes i64) (no i64)) unit
  (cond ((and (= (tag imm) "4611686018427387903") (ci-has " gt le " cc))
         (tp64-bit out x 0 false (if (= cc "gt") no yes)))
        ((and (= (tag imm) "-4611686018427387904") (ci-has " lt ge " cc))
         (tp64-bit out x 0 false (if (= cc "lt") no yes)))
        ((and (= (tag imm) "0") (= cc "ge"))
         (push! out (iv-num (sy64-mask 3 31 x (logior (shl 1 63) 1))))
         (tp64-b out "eq" yes))
        (else
         (tp64-bit out x 0 true 2)
         (cond ((and (= (tag imm) "0") (= cc "lt")) (tp64-bit out x 63 true yes))
               ((and (= (tag imm) "-1") (ci-has " le gt " cc)) (tp64-bit out x 63 (= cc "le") yes))
               (else
                (if (found imm) (tp64-cmp-value out x (shl (pos imm) 1))
                  (push! out (iv-num (ib-compare x reg))))
                (tp64-b out cc yes)))
         (tp64-b out "" no)
         (push! out (one "label" (iv-num 2))))))
(defun tp64-integer-compare ((cc str) (x i64) (reg i64) (imm node) (tmp i64) (neg bool)) node
  (let ((out (node "program")) (no (if neg 0 1)))
    (tp64-fix-compare out cc x reg imm (if neg 1 0) no)
    (rr64-mask out tmp x 15) (tp64-b out "ne" no)
    (tp64-last-digit out x tmp tmp no)
    (tp64-bit out tmp 63 (if (ci-has " gt ge " cc) neg (not neg)) 0)
    out))
; For the combined test slots 5 and 6 hold the unsigned target and
; the unsigned fall-through supplied by the IR2 optimizer.
(defun tp64-dual ((x i64) (rs i64) (ru i64) (tmp i64) (neg bool) (uneg bool)) node
  (let ((out (one "program" (iv-num (ch64-shift rs x -1 true)))) (yes (if neg 1 0)) (no (if uneg 6 1)))
    (tp64-bit out x 0 false yes)
    (rr64-mask out tmp x 15) (tp64-b out "ne" no)
    (rr64-load out tmp x -15)
    (push! out (iv-num (ib-compare-imm tmp 273)))
    (rr64-load out rs x -7) (tp64-b out "eq" yes)
    (push! out (iv-num (ib-compare-imm tmp 529))) (tp64-b out "ne" no)
    (when (/= ru rs) (push! out (iv-num (s64-alu "orr" true ru 31 rs))))
    (rr64-load out tmp x 1)
    (push! out (two (if uneg "cbnz" "cbz") (iv-num tmp) (iv-num 5)))
    (tp64-b out "" 6) out))
(defun tp64-layout-load ((x i64) (r i64)) node
  (let ((out (node "program")))
    (rr64-mask out 9 x 3) (tp64-b out "ne" 0)
    (rr64-load out r x 5) out))
(defun tp64-id-load ((x i64) (rd i64) (offset i64)) node
  (let ((d (- offset 3)))
    (cond ((and (>= d -256) (< d 256))
           (one "program" (iv-num (+ 3091202048 (shl (logand d 511) 12) (shl x 5) rd))))
          (else
           (let ((out (mv-wide 9 d false)))
             (push! out (iv-num (+ 3093325824 (shl 9 16) (shl x 5) rd))) out)))))
