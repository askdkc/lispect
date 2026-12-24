; SBCL 2.6.11 src/code/cross-char.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; Newline is separate from the contiguous printable ASCII table.
(defun sc-ascii () str
  " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~")
(defun sc-standard-code? ((code i64)) bool
  (or (= code 10) (and (>= code 32) (<= code 126))))
(defun sc-code-char ((s node) (n node)) node
  (cond ((not (and (integer? (tag n)) (sc-standard-code? (pos n)))) (ci-type-error s "sb-xc:code-char"))
        ((= (pos n) 10) (one "char" (node "\n")))
        (else (let ((i (- (pos n) 32))) (one "char" (node (slice (sc-ascii) i (+ i 1))))))))
(defun sc-char-code ((s node) (x node)) node
  (if (not (and (= (tag x) "char") (= (bytes (get x 0)) 1))) (ci-type-error s "sb-xc:char-code")
    (let* ((n (byte-at (get x 0) 0)) (index (- n 32)))
      (cond ((= n 10) (iv-num 10))
            ((and (sc-standard-code? n) (= (byte-at (sc-ascii) index) n)) (iv-num (+ index 32)))
            (else (ci-type-error s "sb-xc:char-code"))))))
