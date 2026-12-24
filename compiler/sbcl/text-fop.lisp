; SBCL 2.6.11 src/compiler/dump.lisp DUMP-CHARS and src/code/load.lisp
; FOP-CHARACTER, FOP-BASE-STRING and FOP-CHARACTER-STRING.
; Derived from CMUCL. See COPYING and CREDITS.
(defun tf-dump ((value node)) node
  (let* ((text (get value 0)) (char (= (tag value) "char"))
         (base (and (not char) (fold (i 0 (bytes text)) (ok true) (and ok (< (byte-at text i) 128)))))
         (out (one "text-fop" (iv-num (if char 76 (if base 100 101))))))
    (cond (char (dv-write out (pos (dl-char-code value))) (progn0))
          (base (dv-write out (bytes text))
                (fold (i 0 (bytes text)) (k 0) (push! out (iv-num (byte-at text i))) 0) (progn0))
          (else (each (dv-string-octets text) (lambda ((b node)) unit (push! out b)))))
    out))
(defun tf-scalar? ((n i64)) bool
  (and (>= n 0) (< n 1114112) (or (< n 55296) (> n 57343))))
; Return the number of bytes in the image, including the two-byte NUL.
(defun tf-size ((n i64)) i64
  (cond ((and (> n 0) (< n 128)) 1) ((< n 2048) 2) ((< n 65536) 3) (else 4)))
(defun tf-walk ((r node) (emit (fn (i64) unit))) bool
  (let ((field (fp-varint-read r 1)))
    (if (or (/= (tag field) "varint") (not (integer? (get r 0)))) false
      (let* ((op (pos (at r 0))) (n (pos (at field 0))) (index (at field 1))
             (count (iv-num 0)) (length0 (iv-num 0)))
        (cond ((= op 76)
               (and (tf-scalar? n) (= (pos index) (size r)) (progn (funcall emit n) true)))
              ((or (and (/= op 100) (/= op 101)) (> n 1048576)
                   (> n (- (size r) (pos index)))) false)
              (else
                (while (and (>= (pos count) 0) (< (pos count) n))
                  (let* ((v (if (= op 100)
                              (if (and (< (pos index) (size r)) (integer? (get r (pos index))))
                                (two "varint" (at r (pos index)) (iv-num (+ (pos index) 1))) (missing))
                              (fp-varint-read r (pos index))))
                         (code (if (= (tag v) "varint") (pos (at v 0)) -1)))
                    (if (or (not (tf-scalar? code)) (and (= op 100) (> code 127))
                            (> (+ (pos length0) (tf-size code)) 1048576))
                      (move count -1)
                      (progn (funcall emit code) (move index (pos (at v 1)))
                             (move length0 (+ (pos length0) (tf-size code)))
                             (move count (+ (pos count) 1))))))
                (and (= (pos count) n) (= (pos index) (size r)))))))))
(defun tf-valid? ((r node)) bool
  (tf-walk r (lambda ((code i64)) unit (progn0))))
(defun tf-load ((s node) (r node)) node
  (let ((items (node "args")))
    (if (tf-walk r (lambda ((code i64)) unit (push! items (ca-char-scalar s (iv-num code)))))
      (if (= (get r 0) "76") (at items 0) (ca-text s items))
      (ci-error s "file-error" "invalid FASL character sequence"))))
