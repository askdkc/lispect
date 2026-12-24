; SBCL 2.6.11 src/compiler/dump.lisp DUMP-INTEGER, DUMP-RATIO,
; DUMP-COMPLEX and src/code/load.lisp LOAD-S-INTEGER, FOPs 34..40,70,71.
; CMUCL public domain. See COPYING and CREDITS.
(defun nf-append-big ((out node) (x node)) unit
  (let* ((negative (dl-neg? (tag x))) (complement (if negative 255 0))
         (mag (if negative (dl-sub (dl-neg x) (iv-num 1)) x))
         (bytes0 (dv-octets mag)) (n (size bytes0))
         (extra (>= (pos (at bytes0 (- n 1))) 128)))
    (push! out (iv-num 36))
    (dv-write out (+ n (if extra 1 0)))
    (each bytes0 (lambda ((b node)) unit (push! out (iv-num (logxor complement (pos b))))))
    (when extra (push! out (iv-num complement)))))
(defun nf-append-integer ((out node) (x node)) unit
  (if (not (integer? (tag x))) (nf-append-big out x)
    (let ((v (pos x)))
      (cond ((and (>= v 0) (<= v 2)) (push! out (iv-num (+ 37 v))))
            ((= v -1) (push! out (iv-num 40)))
            ((and (>= v -128) (< v 128)) (push! out (iv-num 35)) (nf-put out v 1))
            (else (push! out (iv-num 34)) (nf-put out v 8))))))
(defun nf-append-rational ((out node) (x node)) unit
  (if (= (tag x) "ratio")
    (progn (nf-append-integer out (at x 0)) (nf-append-integer out (at x 1)) (push! out (iv-num 70)))
    (nf-append-integer out x)))
(defun nf-dump-exact ((v node)) node
  (let ((out (node "numeric-fop")))
    (if (= (tag v) "complex")
      (progn (nf-append-rational out (at v 0)) (nf-append-rational out (at v 1)) (push! out (iv-num 71)))
      (nf-append-rational out v))
    out))
; The enclosing object table permits integers with up to 4096 decimal
; characters. Check the encoded byte bound before expanding a large word.
(defun nf-read-signed ((src node) (idx node) (n i64)) node
  (if (or (< n 1) (> n 1702) (> n (- (size src) (pos idx)))) (missing)
    (let* ((end (+ (pos idx) n)) (negative (>= (pos (at src (- end 1))) 128))
           (flip (if negative 255 0))
           (mag (fold (i 0 n) (acc "0")
                  (let ((b (pos (at src (- (- end i) 1)))))
                    (dl-combine (decimal (logxor b flip)) acc 256))))
           (x (if negative (dl-neg (dl-add (node mag) (iv-num 1))) (node mag))))
      (move idx end)
      (if (<= (bytes (tag x)) 4096) x (missing)))))
(defun nf-read-integer ((r node) (idx node) (op i64)) node
  (cond ((and (>= op 37) (<= op 39)) (iv-num (- op 37)))
        ((= op 40) (iv-num -1))
        ((= op 35) (nf-read-signed r idx 1))
        ((= op 34) (nf-read-signed r idx 8))
        ((= op 36)
         (let ((len (fp-varint-read r (pos idx))))
           (if (/= (tag len) "varint") (missing)
             (progn (move idx (pos (at len 1))) (nf-read-signed r idx (pos (at len 0)))))))
        (else (missing))))
; One rational needs at most two operands. The second component of
; a complex rational can use one additional slot while the first waits.
(defun nf-combine-exact ((op i64) (a node) (b node)) node
  (cond ((= op 70)
         (if (and (dl-number? a) (dl-number? b) (> (dl-cmp b (iv-num 1)) 0))
           (let ((v (dl-ratio a b))) (if (= (tag v) "ratio") v (missing))) (missing)))
        ((and (= op 71) (dl-rational? a) (dl-rational? b) (/= (tag b) "0")) (dl-complex a b))
        (else (missing))))
(defun nf-load-exact ((r node)) node
  (let ((idx (iv-num 0)) (stack (add (two "stack" (missing) (missing)) (missing))) (sp (iv-num 0)))
    (while (and (< (pos idx) (size r)) (>= (pos sp) 0))
      (let* ((op (pos (at r (pos idx)))) (combine (or (= op 70) (= op 71)))
             (i (if combine (- (pos sp) 2) (pos sp))))
        (move idx (+ (pos idx) 1))
        (cond ((or (< i 0) (>= i 3)) (move sp -1))
              (else
                (let ((v (if combine (nf-combine-exact op (at stack i) (at stack (+ i 1)))
                           (nf-read-integer r idx op))))
                  (if (found v) (progn (set-at! stack i v) (move sp (+ i 1))) (move sp -1)))))))
    (if (= (pos sp) 1) (at stack 0) (missing))))
