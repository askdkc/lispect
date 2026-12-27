; SBCL 2.6.11 src/code/{sc-offset,debug-info}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Preserve the two low SC bits in the first varint octet. Remaining
; SC bits sit above the 21-bit offset. Debug records coalesce ANY-REG
; with DESCRIPTOR-REG, but real TNs retain their original SC.
(defun so-pack ((sc i64) (offset i64)) i64
  (let ((n (if (= sc 4) 0 sc)))
    (logior (logior (logand n 3) (shl offset 2)) (shl (shr n 2) 23))))
(defun so-scn ((word i64)) i64
  (logior (logand word 3) (shl (logand (shr word 23) 15) 2)))
(defun so-offset ((word i64)) i64 (logand (shr word 2) 2097151))
(defun so-scn-bytes () node
  (ci-two (dl-pair (iv-num 2) (iv-num 0)) (dl-pair (iv-num 4) (iv-num 23))))
(defun so-offset-bytes () node (ci-one (dl-pair (iv-num 21) (iv-num 2))))
