; SBCL 2.6.11 src/compiler/modarith.lisp and src/compiler/arm64/arith.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; One class per (representation, signedness) with prototype and reverse
; indexes. Each version records its name, width, class and argument count.
(defun mc-class ((kind str)) node (two kind (ci-table 15) (ci-table 15)))
(defun mc-classes () node
  (add (two "classes" (mc-class "unsigned") (mc-class "signed")) (mc-class "tagged")))
(defun mc-index ((tagged bool) (signed bool)) i64 (if tagged 2 (if signed 1 0)))
(defun mc-define ((class node) (op str) (name str) (width i64) (arity i64)) node
  (let* ((versions (at class 1)) (entries (ci-get (at class 0) op))
         (same (fold (i 0 (size entries)) (hit (missing))
                 (if (= (pos (at (at entries i) 1)) width) (at entries i) hit)))
         (info (if (found same) same
                 (add (add (two op (node name) (iv-num width)) (node (tag class))) (iv-num arity)))))
    (cond ((found same)
           (unless (= name (get same 0)) (ci-put versions (get same 0) (missing)) (progn0))
           (set-at! same 0 (node name)) (set-at! same 3 (iv-num arity)))
          ((found entries) (push! entries info))
          (else (ci-put (at class 0) op (one "versions" info)) (progn0)))
    (ci-put versions name info)))
(defun mc-find ((class node) (op str) (width i64)) node
  (let ((entries (ci-get (at class 0) op)))
    (fold (i 0 (size entries)) (hit (missing))
      (let* ((info (at entries i)) (bits (pos (at info 1))))
        (if (and (>= bits width) (or (not (found hit)) (< bits (pos (at hit 1))))) info hit)))))
; BEST-MODULAR-VERSION prefers an exact untagged width, then a tagged
; version. An unsigned value needs one additional bit in a signed class.
(defun mc-best ((classes node) (op str) (width i64) (signed bool)) node
  (let* ((plain (mc-find (at classes (mc-index false signed)) op width))
         (need (if signed width (+ width 1)))
         (tagged (mc-find (at classes 2) op need)))
    (cond ((and (found plain) (= (pos (at plain 1)) width)) plain)
          ((found tagged) tagged)
          (signed plain)
          (else (let ((other (mc-find (at classes 1) op need)))
                  (if (and (found other) (or (not (found plain)) (< (pos (at other 1)) (pos (at plain 1)))))
                    other plain))))))
; ARM64 DEFINE-MODULAR-FUN and the DEF expansions for +, - and *.
(defun mc-arm64 () node
  (let* ((classes (mc-classes)) (word (at classes 0)) (fx (at classes 2)))
    (each (read-all "+ - * %negate") (lambda ((name node)) unit
      (let ((op (tag name)) (n (if (= (tag name) "%negate") 1 2)))
        (mc-define word op (cat op "-mod64") 64 n)
        (mc-define fx op (cat op "-modfx") 63 n) (progn0))))
    (mc-define word "lognot" "lognot-mod64" 64 1)
    (mc-define word "logandc2" "logandc2-mod64" 64 2)
    classes))
