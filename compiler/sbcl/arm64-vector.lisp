; SBCL 2.6.11 src/compiler/arm64/{array,macros,insts}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; Vector data starts at 16-15, dimensions at 56-15. Except on a
; barrier path the index adjustment precedes a byte-offset load/store.
(defun vr64-base ((bits i64) (sc str) (signed bool) (load bool)) i64
  (let* ((scale (cond ((= bits 64) 3) ((= bits 32) 2) ((= bits 16) 1) (else 0)))
         (fp (ci-has " single-reg double-reg complex-single-reg complex-double-reg " sc)))
    (+ (cond ((= bits 128) 1015021568)
             (else (+ (if fp 1006632960 939524096) (shl scale 30))))
       (cond ((not load) 0) (signed 8388608) (else 4194304)))))
(defun vr64-memory ((out node) (base i64) (reg i64) (object i64) (offset i64)) unit
  (let ((op (+ base (shl object 5) reg)))
    (if (and (>= offset -256) (< offset 256))
      (push! out (iv-num (+ op (shl (logand offset 511) 12))))
      (progn
        (av-append out (mv-wide 9 offset false))
        (push! out (iv-num (+ op 2123776 (shl 9 16))))))))
(defun vr64-indexed ((rd i64) (object i64) (idx i64) (shift i64)) i64
  (+ (s64-alu "add" true rd object idx) (if (< shift 0) (+ (shl 2 22) 1024) (shl shift 10))))
(defun vr64-vector ((meta node) (object i64) (index i64) (tagged bool) (literal node) (reg i64)) node
  (let* ((bits (pos (at meta 1))) (scale (- (cn-word-length bits) 4)) (out (node "words"))
         (base (vr64-base bits (get meta 6) (= (get meta 2) "signed") (= (get meta 4) "load")))
         (offset (pos (at meta 3))))
    (if (found literal)
      (vr64-memory out base reg object (+ offset (shl (pos literal) scale)))
      (progn
        (push! out (iv-num (vr64-indexed 9 object index (- scale (if tagged 1 0)))))
        (vr64-memory out base reg 9 offset)))
    out))
(defun vr64-packed-constant ((bits i64) (load bool) (test bool) (object i64) (index i64) (reg i64) (old i64)) node
  (let* ((out (node "words")) (posn (* bits index)) (bit (logand posn 63))
         (offset (+ 1 (shl (shr posn 6) 3))) (rd (if load reg old)))
    (vr64-memory out 4164943872 rd object offset)
    (cond (test (push! out (iv-num (sy64-mask 3 31 rd (shl 1 bit)))))
          (load (push! out (iv-num (+ 3544186880 (shl bit 16) (shl (- (+ bit bits) 1) 10) (shl rd 5) rd))))
          (else
           (push! out (iv-num (+ 3007315968 (shl (logand (- bit) 63) 16) (shl (- bits 1) 10) (shl reg 5) old)))
           (vr64-memory out 4160749568 old object offset)))
    out))
(defun vr64-packed-address ((out node) (object i64) (index i64) (bits i64) (tmp i64) (addr i64) (old i64)) unit
  (push! out (iv-num (ch64-shift tmp index (- (cn-word-length bits) 7) false)))
  (push! out (iv-num (vr64-indexed addr object tmp 3)))
  (vr64-memory out 4164943872 old addr 1))
(defun vr64-packed-shift ((out node) (bits i64) (index i64) (shift i64)) unit
  (unless (= bits 1)
    (push! out (iv-num (sy64-mask 0 shift index (- (/ 64 bits) 1))))
    (push! out (iv-num (ch64-shift shift shift (- (cn-word-length bits) 1) false)))))
(defun vr64-packed-ref ((bits i64) (test bool) (object i64) (index i64) (rd i64) (temp i64)) node
  (let ((out (node "words")) (shift (if (= bits 1) index temp)))
    (vr64-packed-address out object index bits temp temp rd)
    (vr64-packed-shift out bits index shift)
    (push! out (iv-num (s64-alu "lsr" true rd rd shift)))
    (push! out (iv-num (sy64-mask (if test 3 0) (if test 31 rd) rd (- (shl 1 bits) 1)))) out))
(defun vr64-packed-set ((bits i64) (object i64) (index i64) (value i64) (imm node)
                        (shift i64) (old i64) (temp i64) (addr i64)) node
  (let* ((out (node "words")) (mask (- (shl 1 bits) 1)) (k (if (found imm) (pos imm) -1)))
    (vr64-packed-address out object index bits temp addr old)
    (vr64-packed-shift out bits index shift)
    (unless (= k mask)
      (av-append out (mv-wide temp mask false))
      (push! out (iv-num (s64-alu "lsl" true temp temp shift)))
      (push! out (iv-num (s64-alu "bic" true old old temp))))
    (unless (= k 0)
      (when (found imm) (av-append out (mv-wide temp (logand k mask) false)))
      (push! out (iv-num (s64-alu "lsl" true temp (if (found imm) temp value) shift)))
      (push! out (iv-num (s64-alu "orr" true old old temp))))
    (vr64-memory out 4160749568 old addr 1) out))
