; SBCL 2.6.11 src/compiler/represent.lisp SORT-BOXED-CONSTANTS.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Slot zero is reserved while constructing IR2. The final ARM64 code
; object starts with four descriptor slots. Multiple TNs can share one
; old offset, so keep the renumbering until all chains are updated.
(defun rp-group ((item node)) i64
  (cond ((and (= (tag item) "struct") (= (get item 0) "sb-kernel::constant")) 2)
        ((= (ci-kw (ci-car item)) "fdefinition") 1) (else 3)))
(defun rp-sort-constants ((s node) (ic node)) node
  (let* ((v (at ic 11)) (n (pos (at v 0))) (storage (at v 1))
         (old (fold (i 0 n) (out (node "items")) (add out (at storage i))))
         (renumber (fold (i 0 n) (out (node "offsets")) (add out (ci-nil))))
         (p (dl-box (at ic 5))))
    (set-at! v 0 (iv-num 0))
    (fold (i 0 4) (k 0) (sh-vector-op s "vector-push-extend" (ci-nil) v) k)
    (fold (pass 1 4) (k 0)
      (fold (i 1 n) (j 0)
        (when (= (rp-group (at old i)) pass)
          (set-at! renumber i (sh-vector-op s "vector-push-extend" (at old i) v))) j) k)
    (while (and (tn-valid? (at p 0)) (ci-budget s))
      (let* ((tn (at p 0)) (offset (at tn 17)))
        (unless (ci-null offset)
          (if (and (ca-subscript? offset (iv-num n)) (> (pos offset) 0))
            (set-at! tn 17 (at renumber (pos offset)))
            (progn (ci-type-error s "constant offset") (progn0))))
        (set-at! p 0 (at tn 6))))
    v))
