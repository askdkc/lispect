; SBCL 2.6.11 src/compiler/{early-assem,assem}.lisp.
; CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
; A segment distinguishes the next backing-vector index from the logical
; byte position. An annotation captures both before any reserved bytes.
(defun as-label ((comment node)) node
  (let ((label (tn-record "sb-assem::label" 4)))
    (set-at! label 1 (iv-num 0)) (set-at! label 3 comment) label))
(defun as-buffer ((n i64)) node
  (two "array" (one "vector" (iv-num n)) (one "(unsigned-byte 8)" (sb-packed-raw 157 n 0 0))))
(defun as-segment ((skew i64)) node
  (let ((v (tn-record "sb-assem::segment" 24)))
    (set-at! v 1 (as-buffer 100))
    (set-at! v 4 (iv-num 0)) (set-at! v 5 (iv-num 0))
    (set-at! v 9 (iv-num 5)) (set-at! v 10 (iv-num skew))
    (set-at! v 11 (iv-num 0)) (set-at! v 12 (as-label (ci-nil)))
    (set-at! v 13 (iv-num 0)) (set-at! v 14 (iv-num 0))
    (set-at! v 16 (iv-num 0)) (set-at! v 17 (dl-vector (node "args")))
    (set-at! v 18 (dl-vector (node "args"))) (set-at! v 20 (st-empty))
    v))
(defun as-segment? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 25) (= (get v 0) "sb-assem::segment")))
(defun as-index ((s node) (segment node) (index i64)) unit
  (cond ((or (< index 0) (>= index (ca-size-limit))) (ci-type-error s "assembly segment index") (progn0))
        (else
          (let* ((buf (sa-raw-data (at segment 1))) (n (size buf)))
            (when (>= index n)
              (let ((capacity (iv-num (dt-max 1 n))))
                (while (<= (pos capacity) index) (move capacity (* 2 (pos capacity))))
                (let* ((next (as-buffer (dt-min (pos capacity) (ca-size-limit)))) (dst (sa-raw-data next)))
                  (fold (i 0 n) (k 0) (sb-lane-set-raw dst i (sb-lane-get-raw buf i)) 0)
                  (set-at! segment 1 next))))
            (set-at! segment 5 (iv-num index))))))
(defun as-bytes ((s node) (segment node) (count i64) (value i64) (pattern bool)) node
  (let ((start (pos (at segment 5))) (position (pos (at segment 4))))
    (when (and (ci-ok s) (> count 0))
      (as-index s segment (+ start count))
      (when (ci-ok s)
        (let ((data (sa-raw-data (at segment 1))))
          (fold (i 0 count) (k 0)
            (sb-lane-set-raw data (+ start i) (logand 255 (shr value (if pattern 0 (* i 8))))) 0)
          (set-at! segment 4 (iv-num (+ position count))))))
    (node "values")))
(defun as-note ((s node) (segment node) (note node)) node
  (cond ((not (and (= (tag note) "struct") (>= (size note) 3)
                   (ci-has " sb-assem::annotation sb-assem::alignment-note sb-assem::label sb-assem::back-patch sb-assem::chooser sb-assem::filler " (get note 0))))
         (ci-type-error s "assembly annotation"))
        ((not (ci-null (at note 2))) (ci-error s "error" "annotation was already emitted"))
        (else
          (set-at! note 2 (at segment 4)) (set-at! note 1 (at segment 5))
          (let ((last (at segment 8)) (fresh (ci-one note)))
            (if (ci-null last) (set-at! segment 6 fresh) (set-at! last 1 fresh))
            (set-at! segment 8 fresh) (node "values")))))
(defun as-align ((s node) (segment node) (bits i64) (pattern i64)) node
  (let* ((mask (- (shl 1 bits) 1)) (delta (- (pos (at segment 4)) (pos (at segment 11))))
         (known (pos (at segment 9))) (reserve (> bits known))
         (low (- (shl 1 (dt-min bits known)) 1))
         (count (logior (logand (- delta) low) (logxor mask low)))
         (a (tn-record "sb-assem::alignment-note" 5)))
    (set-at! a 3 (iv-num bits)) (set-at! a 4 (iv-num (if reserve count 0))) (set-at! a 5 (iv-num pattern))
    (when reserve
      (as-note s segment a)
      (set-at! segment 7 (dl-pair a (at segment 7))))
    (as-bytes s segment count pattern true)
    (when (ci-ok s)
      (if reserve (progn (set-at! segment 9 (iv-num bits)) (set-at! segment 11 (at segment 4)))
        (progn (as-note s segment a) (progn0))))
    (node "values")))
