; SBCL 2.6.11 src/code/early-raw-slots.lisp and src/code/defstruct.lisp.
; Derived from CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. ARM64 uses one-word alignment for all six kinds.
; Reuse Lispect's array lane codecs. Zero denotes a boxed descriptor.
(defun sr-kind ((ty node)) i64
  (let ((name (ci-key ty)))
    (cond ((ca-target-float-type? ty) 0)
          ((ci-has " sb-ext::word sb-vm::word sb-kernel::word " name) 185)
          ((ci-has " sb-ext::signed-word sb-vm::signed-word sb-kernel::signed-word " name) 205)
          ((= name "sb-kernel::complex-single-float") 217)
          ((= name "sb-kernel::complex-double-float") 221)
          ((and (= (tag (sd-first ty)) "sym") (/= (ci-key (sd-first ty)) (ci-name (sd-first ty)))) 0)
          (else (let ((k (sa-data-tag (sa-upgrade-number ty))))
                  (cond ((= k 181) 185)
                        ((or (= k 185) (>= k 205)) k)
                        (else 0)))))))
(defun sr-width ((kind i64)) i64 (if (= kind 221) 2 1))
(defun sr-skip-scan? ((ty node)) bool
  (let ((kind (ca-raw-element-kind ty)))
    (or (ci-has " fixnum character bit " kind)
        (and (sa-byte-type? kind) (<= (sa-byte-width kind) 62)))))
; A descriptor gives the ARM64 DSD index and a dense offset into the
; pointer-free payload. The instance layout occupies word zero on Darwin.
(defun sr-descriptor ((ty node) (index i64) (offset i64)) node
  (let ((kind (sr-kind ty)))
    (add (add (two (decimal kind) (iv-num index) (iv-num offset)) ty)
         (node (if (and (= kind 0) (not (sr-skip-scan? ty))) "scan" "")))))
(defun sr-append ((layout node) (desc node)) unit
  (let ((kind (pos desc)))
    (push! (at layout 0) desc)
    (move (at layout 1) (+ (pos (at desc 0)) (sr-width kind)))
    (when (/= kind 0) (move (at layout 2) (+ (pos (at desc 1)) (sr-width kind))))))
(defun sr-layout ((inherited node) (types node)) node
  (let ((layout (add (two "layout" (node "slots") (iv-num 1)) (iv-num 0))))
    (when (found inherited)
      (each (at inherited 0) (lambda ((d node)) unit (sr-append layout d))))
    (each types (lambda ((ty node)) unit
      (sr-append layout (sr-descriptor ty (pos (at layout 1)) (pos (at layout 2))))))
    layout))
; CALCULATE-DD-BITMAP. Build the signed integer from high to low, including
; the layout bit. A long bitmap must not truncate to an i64.
(defun sr-minimal? ((layout node)) bool
  (let* ((slots (at layout 0)) (n (size slots))
         (needed (fold (i 0 n) (k 0) (if (found (at (at slots i) 3)) (+ k 1) k))))
    (or (= needed 0) (> (pos (at layout 2)) 0) (and (> n 10) (< needed (/ n 2))))))
(defun sr-scan? ((d node) (minimal bool)) bool
  (and (= (pos d) 0) (or (not minimal) (found (at d 3)))))
(defun sr-bitmap ((layout node) (rest str)) node
  (let* ((slots (at layout 0)) (n (size slots)) (minimal (sr-minimal? layout))
         (extend (or (= rest "tagged") (and (= rest "unspecific") (> n 0)
                                            (sr-scan? (at slots (- n 1)) minimal))))
         (bits (fold (i 0 n) (v (iv-num (if extend -1 0)))
                 (let* ((d (at slots (- (- n 1) i))) (twice (dl-add v v)))
                   (cond ((= (pos d) 221) (dl-add twice twice))
                         ((sr-scan? d minimal) (dl-add twice (iv-num 1)))
                         (else twice))))))
    (dl-add bits bits)))
; Raw words are little-endian. Single floats occupy the low 32 bits.
(defun sr-load ((kind i64) (offset i64) (read (fn (i64) i64))) node
  (let ((bits (funcall read offset)))
    (if (= kind 221)
      (two "complex" (cn-make-float "double" bits) (cn-make-float "double" (funcall read (+ offset 1))))
      (sa-decode-lane kind (if (= kind 209) (logand bits 4294967295) bits)))))
(defun sr-store ((kind i64) (offset i64) (v node) (write (fn (i64 i64) unit))) unit
  (sa-emit-element kind 0 v
    (lambda ((i i64) (bits i64)) unit
      (funcall write (+ offset i) (if (= kind 209) (logand bits 4294967295) bits)))))
(defun sr-copy-words ((n i64) (read (fn (i64) i64)) (write (fn (i64 i64) unit))) unit
  (fold (i 0 n) (k 0) (funcall write i (funcall read i)) 0) (progn0))
; The storage type can be wider than the declared interval. Reject the
; value before modifying either word of a complex slot.
(defun sr-fits? ((d node) (v node)) bool
  (let* ((ty (at d 2)) (name (ci-name (sd-first ty))) (kind (pos d)))
    (and (sa-element-fits? (sa-storage-kind kind) v)
         (cond ((not (ci-pair ty)) true)
               ((= name "integer") (st-interval? v name (ci-cdr ty)))
               ((= name "mod") (< (dl-cmp v (ci-first ty 1)) 0))
               ((and (= name "unsigned-byte") (= (tag (ci-first ty 1)) "63")) (integer? (tag v)))
               ((and (/= name "and") (or (= kind 209) (= kind 213))) (st-interval? v name (ci-cdr ty)))
               (else true)))))
