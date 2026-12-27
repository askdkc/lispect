; SBCL 2.6.11 src/compiler/packed-info.lisp. Derived from CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; ARM64 packs ten 6-bit fields into each 63-bit fixnum. Descriptor
; words grow forward and values grow backward. A group count consumes
; a field, and every group after the primary one has an auxiliary key.
(defun gp-number? ((x node)) bool
  (and (integer? (tag x)) (<= 0 (pos x)) (< (pos x) 64)))
(defun gp-size ((fields i64)) i64 (+ (/ (+ fields 9) 10) (- fields 1)))
(defun gp-field ((cells node) (i i64)) i64
  (logand 63 (shr (pos (at cells (/ i 10))) (* 6 (rem i 10)))))
(defun gp-put ((cells node) (i i64) (value i64)) unit
  (let ((j (/ i 10)) (shift (* 6 (rem i 10))))
    (set-at! cells j (iv-num (logior (pos (at cells j)) (shl value shift))))))
(defun gp-unpacked-fields ((s node) (input node) (end i64)) i64
  (let ((p (iv-num 0)) (fields (iv-num 0)))
    (when (or (<= end 0) (> end (size input))) (ci-bad s "invalid unpacked info size") (progn0))
    (while (and (ci-ok s) (< (pos p) end))
      (let ((len (at input (pos p))))
        (cond ((not (and (integer? (tag len)) (> (pos len) 0) (<= (pos len) 127)
                         (= (rem (pos len) 2) 1) (<= (+ (pos p) (pos len)) end)))
               (ci-bad s "invalid info group length") (progn0))
              (else
                (move fields (+ (pos fields) (+ 1 (/ (pos len) 2))))
                (move p (+ (pos p) (+ (pos len) 1)))))))
    (when (and (ci-ok s) (/= (pos p) (+ end 1))) (ci-bad s "missing auxiliary group") (progn0))
    (pos fields)))
(defun gp-pack ((s node) (input node) (end i64)) node
  (let* ((fields (gp-unpacked-fields s input end)) (len (gp-size fields))
         (cells (fold (i 0 len) (v (node "vector")) (add v (iv-num 0))))
         (p (iv-num 0)) (field (iv-num 0)))
    (while (and (ci-ok s) (< (pos p) end))
      (let* ((i (pos p)) (n (/ (pos (at input i)) 2)))
        (gp-put cells (pos field) n)
        (fold (k 0 n) (unused 0)
          (let* ((j (+ (+ i 1) (* k 2))) (id (at input j)))
            (move field (+ (pos field) 1))
            (if (gp-number? id)
              (progn (gp-put cells (pos field) (pos id))
                     (set-at! cells (- len (pos field)) (at input (+ j 1))))
              (progn (ci-type-error s "info number") (progn0))) 0))
        (move field (+ (pos field) 1))
        (move p (+ i (+ 1 (* 2 n))))
        (when (< (pos p) end)
          (set-at! cells (- len (pos field)) (at input (pos p)))
          (move p (+ (pos p) 1)))))
    (if (ci-ok s) cells (ci-nil))))
(defun gp-valid-word? ((x node)) bool
  (and (integer? (tag x)) (>= (pos x) 0) (< (pos x) 1152921504606846976)))
; Emit groups to a consumer without unpacking values to perform lookup.
; The consumer returns true to stop. Reject descriptors overlapping data.
(defun gp-walk ((s node) (cells node) (visit (fn (node i64 i64) bool))) i64
  (let ((len (size cells)) (p (iv-num 0)) (done (missing)))
    (while (and (not (found done)) (ci-ok s))
      (let* ((i (pos p)) (start (/ i 10)))
        (cond ((or (>= start len) (not (gp-valid-word? (at cells start))))
               (ci-bad s "invalid packed info descriptor") (progn0))
              (else
                (let* ((n (gp-field cells i)) (end (+ i (+ n 1))) (needed (gp-size end)))
                  (cond ((or (> needed len)
                             (not (fold (w (+ start 1) (/ (+ end 9) 10)) (ok true)
                                    (and ok (gp-valid-word? (at cells w))))))
                         (ci-bad s "packed info overlaps data") (progn0))
                        (else
                          (let ((key (if (= i 0) (iv-num 0) (at cells (- len i)))))
                            (when (or (funcall visit key i n) (= needed len)) (set-tag! done "done"))
                            (move p end)))))))))
    (pos p)))
(defun gp-unpack ((s node) (cells node)) node
  (let ((out (node "vector")) (len (size cells)))
    (gp-walk s cells (lambda ((key node) (i i64) (n i64)) bool
      (when (> i 0) (push! out key))
      (push! out (iv-num (+ 1 (* 2 n))))
      (fold (k 1 (+ n 1)) (unused 0)
        (push! out (iv-num (gp-field cells (+ i k))))
        (push! out (at cells (- len (+ i k)))) 0)
      false))
    (if (ci-ok s) out (ci-nil))))
(defun gp-index ((s node) (cells node) (aux node) (id i64)) node
  (let ((hit (dl-box (ci-nil))))
    (gp-walk s cells (lambda ((key node) (i i64) (n i64)) bool
      (if (not (se-eq key aux)) false
        (progn
          (fold (k 1 (+ n 1)) (unused 0)
            (when (and (ci-null (at hit 0)) (= id (gp-field cells (+ i k))))
              (dl-store hit (iv-num (- (size cells) (+ i k)))) (progn0)) 0)
          true))))
    (at hit 0)))
; FDEFN (63) leads each group. The remaining primary infos are sorted.
; SETF, when first inserted, immediately follows the primary group.
(defun gp-group ((raw node) (aux node)) i64
  (if (= (tag aux) "0") 0
    (let ((p (iv-num 0)))
      (while (and (< (pos p) (size raw)) (or (= (pos p) 0) (not (se-eq (at raw (- (pos p) 1)) aux))))
        (move p (+ (pos p) (+ 1 (pos (at raw (pos p)))))))
      (if (< (pos p) (size raw)) (pos p) -1))))
(defun gp-insertion ((raw node) (group i64) (id i64)) i64
  (let* ((first (+ group 1)) (len (pos (at raw group))) (end (+ group len)))
    (cond ((= id 63) first) ((/= group 0) end)
          (else (fold (i 0 (/ len 2)) (point end)
                  (let* ((k (+ first (* 2 i))) (old (pos (at raw k))))
                    (if (and (= point end) (/= old 63) (< id old)) k point)))))))
(defun gp-insert ((s node) (cells node) (aux node) (id node) (value node)) node
  (let ((raw (gp-unpack s cells)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (gp-number? id)) (ci-type-error s "info number"))
          (else
            (let* ((group (gp-group raw aux)) (new (< group 0))
                   (point (if new (if (= (ci-key aux) "setf") (pos (at raw 0)) (size raw))
                            (gp-insertion raw group (pos id))))
                   (items (fold (i 0 point) (v (node "vector")) (add v (at raw i)))))
              (if new (progn (push! items aux) (push! items (iv-num 3)))
                (set-at! items group (iv-num (+ 2 (pos (at raw group))))))
              (push! items id) (push! items value)
              (fold (i point (size raw)) (k 0) (push! items (at raw i)) 0)
              (gp-pack s items (size items)))))))
(defun gp-remove ((s node) (cells node) (aux node) (ids node)) node
  (let* ((raw (gp-unpack s cells)) (group (if (ci-ok s) (gp-group raw aux) -1)))
    (if (< group 0) (ci-nil)
      (let* ((len (pos (at raw group))) (kept (node "pairs")))
        (fold (i 0 (/ len 2)) (k 0)
          (let ((j (+ group (+ 1 (* 2 i)))))
            (unless (fold (p 0 (size ids)) (skip false) (or skip (= (get raw j) (get ids p))))
              (push! kept (at raw j)) (push! kept (at raw (+ j 1)))) 0))
        (if (= (+ 1 (size kept)) len) (ci-nil)
          (let* ((drop (and (> group 0) (= (size kept) 0)))
                 (start (if drop (- group 1) group))
                 (out (fold (i 0 start) (v (node "vector")) (add v (at raw i)))))
            (unless drop
              (push! out (iv-num (+ 1 (size kept))))
              (each kept (lambda ((v node)) unit (push! out v))))
            (fold (i (+ group len) (size raw)) (k 0) (push! out (at raw i)) 0)
            (gp-pack s out (size out))))))))
