; SBCL 2.6.11 src/compiler/generic/core.lisp CODE-HEADER/TRAILER-ADJUST.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; If a cold allocator supplies an extra doubleword, copy the trailer
; backwards, zero the vacated bytes, and include the padding in its size.
(defun gc-code-adjust ((s node) (bytes0 node) (expected i64) (serial i64)) node
  (let ((physical (/ (size bytes0) 8)) (end (* expected 8)))
    (cond ((or (/= (rem (size bytes0) 16) 0) (< expected 6)
               (and (/= physical expected) (/= physical (+ expected 2)))
               (/= (nf-read bytes0 4 4) physical))
           (ci-error s "error" "unexpected physical code size"))
          (else
           (let ((header (nf-read bytes0 8 8)) (len (nf-read bytes0 (- end 2) 2)))
             (cond ((or (< header 32) (/= (rem header 16) 0) (< len 4) (/= (rem len 4) 0)
                        (> (+ header 8 len) end) (> (+ len (- (size bytes0) end)) 65535))
                    (ci-error s "error" "invalid code header or trailer"))
                   (else
                    (let ((word (nf-read bytes0 header 8)))
                      (if (or (<= word 0) (>= word 16384)) (ci-error s "error" "invalid jump table word")
                        (progn
                          (ge-put bytes0 header (logior (shl (logand serial 4294967295) 32) word))
                          (when (/= physical expected)
                            (fold (i 1 (+ len 1)) (k 0)
                              (set-at! bytes0 (- (size bytes0) i) (at bytes0 (- end i))) k)
                            (fold (i 0 (dt-min len 16)) (k 0)
                              (set-at! bytes0 (+ (- end len) i) (iv-num 0)) k)
                            (set-at! bytes0 (- (size bytes0) 2) (iv-num (logand (+ len 16) 255)))
                            (set-at! bytes0 (- (size bytes0) 1) (iv-num (shr (+ len 16) 8))))
                          bytes0))))))))))
(defun gc-code-offset ((bytes0 node) (index i64)) i64
  (nf-read bytes0 (- (size bytes0) (* 4 (+ 2 index))) 4))
