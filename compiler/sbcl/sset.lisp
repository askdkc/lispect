; SBCL 2.6.11 src/compiler/sset.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. SSET-ELEMENT-NUMBER lives in
; the first inherited slot. Collisions compare object identity, not number.
(defun st-set ((vector node) (limit node) (count node)) node
  (add (add (two "struct" (node "sb-int::sset") vector) limit) count))
(defun st-zeroes ((n i64)) node
  (dl-vector (fold (i 0 n) (xs (node "args")) (add xs (iv-num 0)))))
(defun st-empty () node (st-set (st-zeroes 0) (iv-num 0) (iv-num 0)))
(defun st-copy ((set node)) node (st-set (dl-vector (at set 1)) (at set 2) (at set 3)))
(defun st-count ((set node)) i64 (pos (at set 3)))
(defun st-home ((element node) (mask i64)) i64
  (logand mask (shx-mix (pos (at element 1)) 0)))
(defun st-probe ((element node) (table node)) i64
  (let* ((mask (- (size table) 1)) (home (st-home element mask)) (i (iv-num home)))
    (while (and (/= (get table (pos i)) "0") (not (same-node? (at table (pos i)) element)))
      (move i (logand mask (+ (pos i) 1)))
      (require (/= (pos i) home) "corrupt SSET without an empty slot"))
    (pos i)))
(defun st-member? ((element node) (set node)) bool
  (and (> (st-count set) 0)
       (let ((table (at set 1))) (same-node? element (at table (st-probe element table))))))
(defun st-grow ((set node)) unit
  (let* ((old (at set 1)) (n (* 2 (size old))))
    (set-at! set 1 (st-zeroes n))
    (set-at! set 2 (iv-num (- n (/ n 4))))
    (set-at! set 3 (iv-num 0))
    (each old (lambda ((el node)) unit (unless (sx-fixnum? el) (st-adjoin el set) (progn0))))))
(defun st-adjoin ((element node) (set node)) bool
  (when (= (size (at set 1)) 0)
    (set-at! set 1 (st-zeroes 2)) (set-at! set 2 (iv-num 1)))
  (let* ((table (at set 1)) (i (st-probe element table)))
    (if (/= (get table i) "0") false
      (progn
        (set-at! table i element)
        (set-at! set 3 (iv-num (+ (st-count set) 1)))
        (when (> (st-count set) (pos (at set 2))) (st-grow set))
        true))))
; Shift only entries whose probe path crosses the vacant position,
; including a wrapped cluster. No tombstones remain after deletion.
(defun st-delete ((element node) (set node)) bool
  (if (= (st-count set) 0) false
    (let* ((table (at set 1)) (mask (- (size table) 1)) (hole (iv-num (st-probe element table)))
           (j (iv-num (logand mask (+ (pos hole) 1)))))
      (if (= (get table (pos hole)) "0") false
        (progn
          (set-at! set 3 (iv-num (- (st-count set) 1)))
          (while (/= (get table (pos j)) "0")
            (let* ((candidate (at table (pos j))) (start (st-home candidate mask)))
              (when (>= (logand mask (- (pos j) start)) (logand mask (- (pos j) (pos hole))))
                (set-at! table (pos hole) candidate) (move hole (pos j)))
              (move j (logand mask (+ (pos j) 1)))))
          (set-at! table (pos hole) (iv-num 0))
          true)))))
(defun st-same? ((a node) (b node)) bool
  (and (= (st-count a) (st-count b))
       (fold (i 0 (size (at a 1))) (yes true)
         (let ((x (at (at a 1) i))) (and yes (or (sx-fixnum? x) (st-member? x b)))))))
(defun st-union ((a node) (b node) (exclude node)) bool
  (let ((n (st-count a)))
    (each (at b 1) (lambda ((x node)) unit
      (unless (or (sx-fixnum? x) (and (found exclude) (st-member? x exclude)))
        (st-adjoin x a) (progn0))))
    (/= n (st-count a))))
(defun st-selected ((a node) (b node) (in-b bool)) node
  (let ((selected (node "elements")))
    (each (at a 1) (lambda ((x node)) unit
      (when (and (not (sx-fixnum? x)) (= in-b (st-member? x b))) (push! selected x))))
    selected))
(defun st-delete-all ((set node) (items node)) bool
  (let ((n (st-count set)))
    (each items (lambda ((x node)) unit (unless (sx-fixnum? x) (st-delete x set) (progn0))))
    (/= n (st-count set))))
(defun st-intersection ((a node) (b node)) bool
  (cond ((or (= (st-count a) 0) (same-node? a b)) false)
        ((<= (st-count b) (/ (st-count a) 2))
         (let* ((keep (st-selected b a true)) (table (at a 1)))
           (fold (i 0 (size table)) (k 0) (set-at! table i (iv-num 0)) 0)
           (set-at! a 3 (iv-num 0))
           (fold (i 0 (size keep)) (k 0) (st-adjoin (at keep (- (- (size keep) 1) i)) a) 0)
           true))
        (else (st-delete-all a (st-selected a b false)))))
(defun st-difference ((a node) (b node)) bool
  (st-delete-all a (if (<= (/ (st-count b) 2) (st-count a)) (at b 1) (st-selected a b true))))
