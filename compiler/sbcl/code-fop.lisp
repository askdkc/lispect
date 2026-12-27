; SBCL 2.6.11 src/compiler/dump.lisp DUMP-CODE-OBJECT and
; src/code/load.lisp FOP-LOAD-CODE. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS.
; FOP 17 consumes the constants, debug info and fixup fields from the
; operand stack. The entry count is a little-endian u32 after the three
; varints, outside the payload length.
(defun fc-bytes? ((v node)) bool
  (fold (i 0 (size v)) (ok true)
    (and ok (integer? (get v i)) (>= (pos (at v i)) 0) (<= (pos (at v i)) 255))))
(defun fc-offset ((data node) (i i64)) i64
  (nf-read data (- (size data) (* 4 (+ i 2))) 4))
(defun fc-count ((data node)) i64 (shr (nf-read data (- (size data) 4) 2) 5))
(defun fc-size ((data node)) i64
  (let ((end (size data)))
    (- (- end (nf-read data (- end 2) 2)) (logand (nf-read data (- end 4) 2) 31))))
(defun fc-layout? ((data node) (n i64) (boxed i64)) bool
  (let ((end (size data)))
    (and (>= end 16) (= (rem end 16) 0) (>= n 0) (< n 2048)
         (>= boxed 4) (<= boxed 2147483647)
         (= (nf-read data (- end 2) 2) (* 4 (+ n 1))) (= (fc-count data) n)
         (let* ((limit (fc-size data)) (start (nf-read data 0 8)))
           (and (> start 0) (< start 16384) (<= (* start 8) limit)
                (fold (i 0 n) (ok true)
                  (and ok
                       (let ((off (fc-offset data i)))
                         (and (>= off (* 8 start)) (= (rem off 16) 0) (<= (+ off 16) limit)
                              (or (= i 0) (< (fc-offset data (- i 1)) off))
                              (= (nf-read data off 8) (logior 65 (shl (+ (ig-header-bytes boxed) off) 5))))))))))))
(defun fc-dump ((s node) (data node) (boxed i64) (immobile bool) (fixups i64) (n i64)) node
  (if (not (and (>= fixups 2) (<= fixups 4294967295) (fc-bytes? data) (fc-layout? data n boxed)))
    (ci-error s "error" "malformed code component")
    (let ((out (one "octets" (iv-num 17))))
      (dv-write out (+ (* boxed 2) (if immobile 1 0)))
      (dv-write out (size data)) (dv-write out fixups) (nf-put out n 4)
      (each data (lambda ((octet node)) unit (push! out octet))) out)))
(defun fc-load ((s node) (src node) (cursor node)) node
  (let ((start (pos cursor)))
    (if (or (< start 0) (>= start (size src)) (/= (get src start) "17"))
      (ci-error s "error" "expected FOP-LOAD-CODE")
      (let* ((p (iv-num (+ start 1))) (header (dv-read s src p))
             (length0 (if (ci-ok s) (dv-read s src p) (ci-nil)))
             (count (if (ci-ok s) (dv-read s src p) (ci-nil))))
        (cond ((not (ci-ok s)) (ci-nil))
              ((or (< (pos header) 8) (< (pos count) 2) (> (+ (pos p) 4 (pos length0)) (size src)))
               (ci-error s "error" "invalid LOAD-CODE operands or truncated body"))
              (else
               (let* ((body (+ (pos p) 4)) (end (+ body (pos length0)))
                      (boxed (shr (pos header) 1)) (n (nf-read src (pos p) 4))
                      (data (fold (i body end) (bytes0 (node "octets")) (add bytes0 (at src i)))))
                 (if (not (and (fc-bytes? data) (fc-layout? data n boxed)))
                   (ci-error s "error" "inconsistent code component trailer")
                   (progn (move cursor end)
                     (add (add (two "load-code" header count) (iv-num n)) data))))))))))
