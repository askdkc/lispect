; SBCL 2.6.11 src/compiler/generic/layout-ids.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; ARM64 uses signed IDs. Zero denotes no ID and 1..5 are wired.
(defun li-popular-id ((i i64)) i64 (if (< i 128) (- i 128) (+ 6 (- i 128))))
(defun li-index ((names node) (wired bool)) node
  (let ((map (ci-table 255)))
    (fold (i 0 (size names)) (k 0)
      (let ((name (get names i)))
        (unless (found (ci-get map name))
          (ci-put map name (iv-num (if wired (+ 1 i) (li-popular-id i)))) (progn0))) k)
    map))
(defun li-new () node
  (let ((state (two "layout-ids" (li-index (li-wired) true) (li-index (li-popular) false))))
    (push! state (iv-num 127)) (push! state (iv-num -128)) state))
(defun li-static ((state node) (key str)) node
  (let ((wired (ci-get (at state 0) key)))
    (cond ((= key "t") (ci-nil)) ((found wired) wired)
          (else (ci-get (at state 1) key)))))
(defun li-choose ((state node) (key str) (condition bool)) node
  (let ((fixed (li-static state key)))
    (if (found fixed) fixed
      (let* ((slot (if condition 3 2)) (id (+ (pos (at state slot)) (if condition -1 1))))
        (if (or (< id -536870912) (> id 536870911)) (missing)
          (progn (set-at! state slot (iv-num id)) (at state slot)))))))
; src/code/early-classoid.lisp. 16-bit length and 15-bit depthoid
; are packed with the fixnum tag for direct access by the target.
(defun li-flags ((depth i64) (length i64) (flags i64)) i64
  (logior (shl depth 33) (logior (shl length 16) flags)))
(defun li-extra ((depth i64)) i64 (if (<= depth 7) 0 (/ (- depth 6) 2)))
(defun li-id? ((v node)) bool
  (and (integer? (tag v)) (>= (pos v) -536870912) (< (pos v) 536870912) (/= (pos v) 0)))
; src/compiler/generic/genesis.lisp MAKE-COLD-LAYOUT and
; src/code/target-defstruct.lisp LAYOUT-ID. Only structure types copy
; inherited IDs. The first two ancestors have no slots in the ID vector.
(defun li-pack-ids ((depth i64) (structure bool) (id node) (parents node)) node
  (let* ((n (if (or (< depth -1) (> depth 32767)) 0 (+ 6 (* 2 (li-extra depth))))) (index (dt-max 0 (- depth 2)))
         (slots (fold (i 0 n) (v (node "ids")) (add v (iv-num 0)))))
    (if (or (< depth -1) (> depth 32767) (not (or (ci-null id) (li-id? id)))
            (and structure (/= (size parents) depth))) (missing)
      (progn
        (unless (ci-null id) (set-at! slots index id))
        (when structure
          (fold (i 2 (size parents)) (k 0)
            (if (li-id? (at parents i)) (set-at! slots (- i 2) (at parents i)) (set-tag! slots "")) k)
          (progn0))
        slots))))
(defun li-id-words ((ids node)) node
  (fold (i 0 (/ (size ids) 2)) (out (node "words"))
    (let ((lo (pos (at ids (* i 2)))) (hi (pos (at ids (+ 1 (* i 2))))))
      (add out (iv-num (logior (logand lo 4294967295) (shl hi 32)))))))
(defun li-read-id ((words node) (depth i64)) node
  (let* ((index (dt-max 0 (- depth 2))) (i (/ index 2)))
    (if (>= i (size words)) (missing)
      (let* ((part (shr (pos (at words i)) (* 32 (rem index 2))))
             (value (sa-signed-lane (logand part 4294967295) 2147483648)))
        (if (= value 0) (ci-nil) (iv-num value))))))
