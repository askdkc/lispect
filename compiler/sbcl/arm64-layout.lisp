; SBCL 2.6.11 src/{code/early-classoid,compiler/generic/utils,compiler/arm64/type-vops}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; The host keeps the depthoid and id as separate slots. Target layouts
; start their packed ancestor IDs at ID-WORD0 (DSD 11 on 64-bit Darwin).
(defun tp64-id-offset ((depth i64)) i64 (+ 96 (* (- depth 2) 4)))
(defun tp64-layout-bit ((name str)) i64
  (cond ((= name "condition") 8) ((= name "pathname") 2) ((= name "structure-object") 1) (else 0)))
(defun tp64-id-test ((out node) (id i64) (tmp i64) (test node) (layout node)) unit
  (if (and (integer? (tag test)) (>= (pos test) -128) (< (pos test) 128))
    (push! out (iv-num (- (ib-compare-imm id (pos test)) 2147483648)))
    (progn
      (push! out (two "id-literal" (iv-num tmp) layout))
      (push! out (iv-num (s64-alu "subs" false 31 id tmp))))))
(defun tp64-layout-flags ((out node) (reg i64) (tmp i64) (bit i64)) unit
  (push! out (iv-num (+ 3095396352 (shl 13 12) (shl reg 5) tmp)))
  (push! out (iv-num (sy64-mask 3 31 tmp bit))))
(defun tp64-layout-id ((out node) (reg i64) (tmp i64) (id i64) (layout node) (depth i64)
                       (test node) (branch bool) (neg bool)) unit
  (when (and branch (> depth 7))
    (push! out (iv-num (+ 3095396352 (shl 17 12) (shl reg 5) tmp)))
    (tp64-cmp-value out tmp (* depth 2))
    (tp64-b out "lt" (if neg 0 1)))
  (av-append out (tp64-id-load reg id (tp64-id-offset depth)))
  (tp64-id-test out id tmp test layout))
(defun tp64-layout-branch ((out node) (bit bool) (neg bool)) unit
  (tp64-b out (if (= bit neg) "eq" "ne") 0))
