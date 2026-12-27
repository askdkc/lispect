; SBCL 2.6.11 src/compiler/select-tagging.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; The four growable node vectors are private to the selection pass.
; Adjacent edge indices are residual partners, including when BACK>0.
(defun tg-net ((table node)) node
  (let ((net (tn-record "sb-c::net" 5)))
    (set-at! net 1 table)
    (fold (i 2 6) (k 0) (set-at! net i (node "vector")) k)
    net))
(defun tg-id ((s node) (net node) (x node)) node
  (let* ((table (at net 1)) (old (cf-hash-value s table x)))
    (if (found old) old
      (let ((n (iv-num (size (at net 2)))))
        (push! (at net 2) (iv-num -1))
        (cf-hash-set s table x n)))))
(defun tg-new ((s node) (table node) (tagged node) (raw node)) node
  (let ((net (tg-net table)))
    (tg-id s net tagged) (tg-id s net raw) net))
(defun tg-directed ((net node) (u node) (v node) (cap i64)) node
  (let ((id (iv-num (size (at net 3)))) (heads (at net 2)))
    (push! (at net 3) v) (push! (at net 4) (iv-num cap))
    (push! (at net 5) (at heads (pos u))) (set-at! heads (pos u) id) id))
(defun tg-edge ((s node) (net node) (a node) (b node) (cap i64) (back i64)) node
  (let* ((u (tg-id s net a)) (v (tg-id s net b)))
    (tg-directed net u v cap) (tg-directed net v u back)))
(defun tg-path ((s node) (net node) (path node) (queue node)) bool
  (let ((heads (at net 2)) (to (at net 3)) (cap (at net 4)) (next (at net 5))
        (front (iv-num 0)) (end (iv-num 1)))
    (fold (i 0 (size path)) (k 0) (set-at! path i (iv-num -1)) k)
    (set-at! path 0 (iv-num -2)) (set-at! queue 0 (iv-num 0))
    (while (and (< (pos front) (pos end)) (= (get path 1) "-1") (ci-budget s))
      (let* ((u (pos (at queue (pos front)))) (e (iv-num (pos (at heads u)))))
        (move front (+ 1 (pos front)))
        (while (>= (pos e) 0)
          (let ((v (at to (pos e))))
            (when (and (= (get path (pos v)) "-1") (> (pos (at cap (pos e))) 0))
              (set-at! path (pos v) (iv-num (pos e)))
              (set-at! queue (pos end) v) (move end (+ 1 (pos end))))
            (move e (pos (at next (pos e))))))))
    (/= (get path 1) "-1")))
(defun tg-augment ((net node) (path node)) unit
  (let ((to (at net 3)) (cap (at net 4)) (v (iv-num 1)) (bot (iv-num 4294967295)))
    (while (/= (pos v) 0)
      (let ((e (pos (at path (pos v)))))
        (move bot (dt-min (pos bot) (pos (at cap e)))) (move v (pos (at to (logxor e 1))))))
    (move v 1)
    (while (/= (pos v) 0)
      (let* ((e (pos (at path (pos v)))) (back (logxor e 1)))
        (set-at! cap e (iv-num (- (pos (at cap e)) (pos bot))))
        (set-at! cap back (iv-num (+ (pos (at cap back)) (pos bot))))
        (move v (pos (at to back)))))))
(defun tg-cut ((s node) (net node)) node
  (let* ((n (size (at net 2))) (path (fold (i 0 n) (p (node "path")) (add p (ci-nil))))
         (queue (copy path)))
    (if (< n 2) (ci-bad s "empty tagging network")
      (progn
        (while (and (ci-ok s) (tg-path s net path queue)) (tg-augment net path))
        path))))
(defun tg-tagged? ((s node) (net node) (path node) (x node)) bool
  (let ((v (cf-hash-value s (at net 1) x)))
    (and (found v) (< (pos v) (size path)) (/= (get path (pos v)) "-1"))))
