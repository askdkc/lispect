; SBCL 2.6.11 src/compiler/policy.lisp. Derived from CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Primary indices are complements of their positions in the name vector.
; Presence bits 26..31 belong to the six primary qualities.
(defun po-primary () node (read-all "compilation-speed debug safety space speed inhibit-warnings"))
(defun po-dependent () node
  (read-all "check-constant-modification type-check let-conversion alien-funcall-saves-fp-and-pc
             verify-arg-count insert-debug-catch recognize-self-calls float-accuracy
             insert-step-conditions compute-debug-fun store-source-form preserve-single-use-debug-variables
             preserve-constants insert-array-bounds-checks aref-trapping store-xref-data
             store-coverage-data instrument-consing store-closure-debug-pointer jump-table"))
(defun po-new ((primary i64) (presence i64) (dependent i64)) node
  (add (add (two "struct" (node "sb-c::policy") (iv-num presence)) (iv-num primary)) (iv-num dependent)))
(defun po-baseline () node (po-new 1365 4227858432 0))
(defun po-policy? ((x node)) bool
  (and (= (tag x) "struct") (= (size x) 4) (= (get x 0) "sb-c::policy")))
(defun po-equal? ((a node) (b node)) bool
  (or (and (ci-null a) (ci-null b))
      (and (po-policy? a) (po-policy? b)
           (= (get a 1) (get b 1)) (= (get a 2) (get b 2)) (= (get a 3) (get b 3)))))
(defun po-index? ((v node)) bool
  (and (integer? (tag v)) (>= (pos v) -6) (< (pos v) 26)))
(defun po-slot ((i i64)) i64 (if (< i 0) 2 3))
(defun po-shift ((i i64)) i64 (* 2 (if (< i 0) (logxor i -1) i)))
(defun po-present? ((p node) (i i64)) bool
  (/= (logand (pos (at p 1)) (shl 1 (logand i 31))) 0))
(defun po-alter ((p node) (i i64) (v i64) (present bool)) node
  (let* ((slot (po-slot i)) (shift (po-shift i)) (bits (pos (at p slot))) (mask (shl 1 (logand i 31))))
    (set-at! p slot (iv-num (logior (logand bits (logxor -1 (shl 3 shift))) (shl v shift))))
    (set-at! p 1 (iv-num (if present (logior (pos (at p 1)) mask) (logand (pos (at p 1)) (logxor -1 mask)))))
    p))
(defun po-bits ((p node) (i i64)) i64
  (logand 3 (shr (pos (at p (po-slot i))) (po-shift i))))
(defun po-raw ((p node) (i i64)) i64
  (if (or (< i 0) (po-present? p i)) (po-bits p i) 1))
(defun po-quality ((p node) (i i64) (lo node) (hi node)) i64
  (dt-min (if (ci-null hi) 3 (po-bits hi i))
          (dt-max (if (ci-null lo) 0 (po-bits lo i)) (po-raw p i))))
; src/compiler/policies.lisp for the pinned Darwin ARM64 feature set.
; The value 1 delegates to the dependent expression.
(defun po-derived ((i i64) (speed i64) (space i64) (debug i64) (safety i64) (compile-speed i64)) i64
  (cond ((= i 0) safety)
        ((or (= i 1) (= i 4) (= i 13)) (if (= safety 0) 0 3))
        ((= i 2) (if (<= debug speed) 3 0))
        ((= i 3) (if (<= speed debug) 3 0))
        ((= i 5) (cond ((and (= debug 3) (> debug speed)) 3)
                      ((and (> debug 0) (>= debug speed)) 1) (else 0)))
        ((= i 6) (if (> (dt-max speed space) debug) 3 0))
        ((= i 7) 3)
        ((= i 8) (if (> debug (dt-max compile-speed (dt-max speed space))) debug 0))
        ((or (= i 9) (= i 10)) debug)
        ((= i 11) (if (and (>= debug 2) (< speed 3)) 3 0))
        ((= i 14) (if (= safety 3) 3 0))
        ((= i 15) (if (= space 3) 0 3))
        ((or (= i 17) (= i 19)) 1)
        (else 0)))
(defun po-effective ((p node) (i i64) (lo node) (hi node)) i64
  (let ((v (po-quality p i lo hi)))
    (if (or (< i 0) (/= v 1)) v
      (po-derived i (po-quality p -5 lo hi) (po-quality p -4 lo hi) (po-quality p -2 lo hi)
                     (po-quality p -3 lo hi) (po-quality p -1 lo hi)))))
