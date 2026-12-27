; SBCL 2.6.11 src/compiler/arm64/{sap,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The offset is in bytes except for the indexed integer variants.
(defun ap64-offset? ((offset node) (width i64)) bool
  (and (integer? (tag offset))
       (let ((x (pos offset)))
         (or (s64-fits-signed? x 9) (and (>= x 0) (= (rem x width) 0) (< (/ x width) 4096))))))
(defun ap64-format ((row node) (load bool)) i64
  (let* ((n (pos (at row 4))) (size0 (cond ((= n 8) 3) ((= n 4) 2) ((= n 2) 1) (else 0)))
         (op (cond ((not load) 0) ((and (= (get row 6) "signed") (< n 8)) 2) (else 1))))
    (+ (shl size0 30) (if (ci-has " single-reg double-reg " (get row 2)) 67108864 0) (shl op 22))))
(defun ap64-offset-word ((row node) (load bool) (rt i64) (base i64) (off i64)) i64
  (let ((n (pos (at row 4))) (bits (+ (ap64-format row load) (shl base 5) rt)))
    (cond ((and (>= off 0) (= (rem off n) 0) (< (/ off n) 4096))
           (+ 956301312 bits (shl (/ off n) 10)))
          ((s64-fits-signed? off 9) (+ 939524096 bits (shl (logand off 511) 12)))
          (else -1))))
(defun ap64-index-word ((row node) (load bool) (rt i64) (base i64) (index i64) (scaled bool)) i64
  (+ 941647872 (ap64-format row load) (shl index 16) (if scaled 4096 0) (shl base 5) rt))
(defun ap64-offset-size ((name str)) i64
  (cond ((= name "ldr-str-8-offset-encodable") 1) ((= name "ldr-str-16-offset-encodable") 2)
        ((= name "ldr-str-32-offset-encodable") 4) (else 8)))

; CAS-SAP-REF from DEF-SYSTEM-REF-AND-SET. Narrow signed loads
; require a sign extension before comparison and on the LSE return.
(defun ap64-cas ((row node) (lse bool) (old i64) (new i64) (sap i64)
                 (index i64) (dst i64) (addr i64)) node
  (let* ((width (pos (at row 4))) (signed (and (= (get row 6) "signed") (< width 8)))
         (size0 (logand (ap64-format row false) 3221225472))
         (base (+ size0 (shl addr 5)))
         (extend (+ 2470445056 (shl (- (* width 8) 1) 10) (shl dst 5) dst))
         (out (one "words" (iv-num (s64-alu "add" true addr sap index)))))
    (if lse
      (progn
        (unless (= dst old) (push! out (iv-num (s64-alu "orr" true dst 31 old))))
        (push! out (iv-num (+ 148962304 base (shl dst 16) new)))
        (when signed (push! out (iv-num extend))))
      (progn
        (push! out (iv-num (+ 140508160 base dst)))
        (when signed (push! out (iv-num extend)))
        (push! out (iv-num (s64-alu "subs" (= width 8) 31 dst old)))
        (push! out (iv-num (s64-branch 1409286145 0 3 true)))
        (push! out (iv-num (+ 134282240 base (shl 9 16) new)))
        (push! out (iv-num (s64-branch 889192457 (size out) 1 true)))
        (push! out (iv-num 3573759839))
        (push! out (iv-num 3573759935))))
    out))
(defun ap64-cas-row? ((row node)) bool
  (not (ci-has " single-reg double-reg " (get row 2))))
(defun ap64-pointer ((op str) (rd i64) (x i64) (y i64)) i64
  (cond ((= op "vector-sap") (+ 2432696320 1024 (shl x 5) rd))
        ((= op "pointer+") (s64-alu "add" true rd x y))
        ((= op "pointer-") (s64-alu "sub" true rd x y))
        ((ci-has " pointer+-unsigned-c pointer+-signed-c " op)
         (let ((v (if (< y 0) (- y) y)))
           (if (not (s64-add-immediate? v)) -1
             (+ (if (< y 0) 3506438144 2432696320) (shl x 5) rd
                (if (< v 4096) (shl v 10) (+ 4194304 (shl (shr v 12) 10)))))))
        (else (s64-alu "orr" true rd 31 x))))
