; SBCL src/compiler/{fun-info,knownfun,vmdef}.lisp. CMUCL, Carnegie
; Mellon University. See COPYING and CREDITS. The constructor receives
; a subset of the FUN-INFO slots in a different order from the layout.
(defun fi-new ((args node)) node
  (let ((v (tn-record "sb-c::fun-info" 25)))
    (set-at! v 1 (at args 0)) (set-at! v 3 (at args 1)) (set-at! v 4 (at args 2))
    (set-at! v 16 (at args 3)) (set-at! v 17 (at args 4)) (set-at! v 18 (at args 5))
    (set-at! v 19 (at args 6)) (set-at! v 23 (at args 7)) v))
(defun fi-valid? ((info node)) bool
  (and (= (tag info) "struct") (= (size info) 26) (= (get info 0) "sb-c::fun-info")))
(defun fi-before? ((a node) (b node) (spelling (fn (node) str))) bool
  (let ((cmp (dl-cmp (at a 9) (at b 9))))
    (if (/= cmp 0) (< cmp 0)
      (let* ((x (funcall spelling (at a 1))) (y (funcall spelling (at b 1)))
             (len (dt-min (bytes x) (bytes y))) (i (iv-num 0)))
        (while (and (< (pos i) len) (= (byte-at x (pos i)) (byte-at y (pos i)))) (move i (+ (pos i) 1)))
        (if (= (pos i) len) (< (bytes x) (bytes y)) (< (byte-at x (pos i)) (byte-at y (pos i))))))))
; ADJOIN-TEMPLATE replaces the same name and orders by cost, then
; spelling. Insertion sorting retains stability for equal sort keys.
(defun fi-adjoin ((template node) (old node) (spelling (fn (node) str))) node
  (let ((items (one "templates" template)))
    (each old (lambda ((v node)) unit
      (unless (se-eq (at v 1) (at template 1))
        (let ((j (iv-num (size items))))
          (push! items v)
          (while (and (> (pos j) 0) (fi-before? v (at items (- (pos j) 1)) spelling))
            (set-at! items (pos j) (at items (- (pos j) 1)))
            (move j (- (pos j) 1)))
          (set-at! items (pos j) v)))))
    (dl-suffix items 0)))
