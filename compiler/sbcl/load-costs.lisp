; SBCL src/compiler/meta-vmdef.lisp COMPUTE-LOADING-COSTS.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; A direct load is marked T. An indirect load retains each permitted
; register class. An ordinary move contributes a cost but no load SC.
(defun vc-direct ((s node) (costs node) (loads node) (base node) (other node)
                  (load bool) (custom node)) unit
  (let* ((id (pos (at base 2))) (n (pos (at other 2))) (old (at costs n))
         (cost (if load (at (at base 11) n) (at (at other 11) id))) (allowed (at loads n)))
    (if (ci-null cost) (progn (ci-error s "error" "missing direct move function") (progn0))
      (progn
        (when (or (ci-null old) (< (dl-cmp cost old) 0))
          (set-at! costs n (if (= (tag cost) "0") custom cost)))
        (unless (or (= (tag allowed) "t") (vp-member? allowed (at base 2)))
          (set-at! loads n (dl-pair (at base 2) allowed)))))))
(defun vc-class ((s node) (numbers node) (costs node) (loads node) (base node)
                 (load bool) (custom node)) unit
  (let ((id (pos (at base 2))))
    (set-at! costs id custom) (set-at! loads id (node "t"))
    (when load
      (each (ci-pack s (at base 8)) (lambda ((sc node)) unit (vc-direct s costs loads base sc true custom))))
    (each (ci-pack s (at base 7)) (lambda ((sc node)) unit (vc-direct s costs loads base sc load custom)))
    (fold (i 0 (size numbers)) (k 0)
      (let ((sc (at numbers i)))
        (when (and (ci-null (at costs i)) (not (ci-null sc)))
          (let ((cost (if load (at (at base 13) i) (at (at sc 13) id))))
            (unless (ci-null cost) (set-at! costs i (if (= (tag cost) "0") custom cost))))) 0))
    (progn0)))
(defun vc-getf ((options node) (key node) (default node)) node
  (fold (i 0 (/ (size options) 2)) (out default)
    (let ((j (- (size options) (* 2 (+ i 1))))) (if (se-eq (at options j) key) (at options (+ j 1)) out))))
(defun vc-compatible? ((loads node) (allowed node)) bool
  (fold (i 0 (size allowed)) (ok false)
    (let ((id (at allowed i)))
      (or ok (and (ca-subscript? id (iv-num (size loads))) (dl-truth (at loads (pos id))))))))
(defun vc-nonconstant ((types node)) node
  (fold (i 0 (size types)) (out (node "types"))
    (let ((type (at types i))) (if (= (ci-kw (ci-car type)) "constant") out (add out type)))))
