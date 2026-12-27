; SBCL src/compiler/arm64/insts.lisp DEF-EMITTER argument checks.
; The shared kernel takes an implicit segment followed by register,
; displacement and immediate fields in the original positional order.
(defun s64-encode-layout ((s node) (layout node) (args node)) node
  (if (/= (size args) (- (size layout) 1)) (ci-bad s (get layout 0))
    (let ((word (fold (i 2 (size layout)) (bits (pos (at layout 1)))
                  (let* ((spec (at layout i)) (width (pos (at spec 1))) (shift (pos (at spec 2)))
                         (x (at args (- i 1))) (high (shl 1 width)))
                    (if (and (integer? (tag x)) (>= (pos x) (- (shr high 1))) (< (pos x) high))
                      (logior bits (shl (logand (pos x) (- high 1)) shift))
                      (progn (ci-type-error s (cat3 (get layout 0) " " (get spec 0))) bits))))))
      (if (ci-ok s) (iv-num word) (ci-nil)))))
(defun s64-emit-layout ((s node) (layout node) (args node) (segment node)) node
  (if (not (as-segment? segment)) (ci-type-error s "assembly segment")
    (let ((word (s64-encode-layout s layout args)))
      (when (ci-ok s) (as-bytes s segment 4 (pos word) false) (progn0))
      (ci-nil))))
