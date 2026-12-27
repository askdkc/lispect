; SBCL 2.6.11 src/compiler/arm64/{c-call,insts,sap}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun cc64-memory ((load bool) (fp bool) (reg i64) (base i64) (width i64) (offset i64)) node
  (let* ((scale (cond ((= width 8) 3) ((= width 4) 2) ((= width 2) 1) (else 0)))
         (bits (+ (shl scale 30) (if load 4194304 0) (shl base 5) reg)))
    (if (and (= (rem offset width) 0) (< (/ offset width) 4096))
      (one "words" (iv-num (+ (if fp 1023410176 956301312) bits (shl (/ offset width) 10))))
      (add (mv-wide 9 offset false) (iv-num (+ (if fp 1008756736 941647872) bits (shl 9 16)))))))
(defun cc64-bfi ((dst i64) (src i64) (shift i64) (bits i64)) i64
  (+ 3007315968 (shl (- 64 shift) 16) (shl (- bits 1) 10) (shl src 5) dst))
; SAP-REF-PARTIAL-64-C must not fetch bytes beyond the last field.
(defun cc64-partial ((rd i64) (sap i64) (tmp i64) (offset i64) (bytes0 i64)) node
  (let ((out (node "words")))
    (fold (i 0 4) (done 0)
      (let ((width (shr 8 i)))
        (if (< (- bytes0 done) width) done
          (progn
            (each (cc64-memory true false (if (= done 0) rd tmp) sap width (+ offset done))
              (lambda ((word node)) unit (push! out word)))
            (when (> done 0) (push! out (iv-num (cc64-bfi rd tmp (* done 8) (* width 8)))))
            (+ done width)))))
    out))
