; SBCL src/code/cross-io.lisp. The host version of the form-tracking
; predicate always returns NIL. Unavailable host observers signal ERROR.
(defun xi-install ((s node)) unit
  (let* ((pkg (ci-package s "sb-int")) (key (ci-key (ci-export-name pkg "with-fast-read-byte")))
         (hook (cat "%expand:" key)))
    (ci-export-name pkg "fast-read-byte")
    (ci-put (at s 2) key (one "macro-hook" (one "builtin" (node hook))))
    (ci-put (at s 18) hook (node "cross-io-expand"))
    (each (read-all "form-tracking-stream-p form-tracking-stream-form-start-char-pos
                     form-tracking-stream-form-start-byte-pos line/col-from-charpos form-tracking-stream-observer")
      (lambda ((name node)) unit (ci-export-name pkg (tag name)) (progn0)))
    (cf-register s "cross-io" "sb-impl::buffer-output sb-int::form-tracking-stream-p
       sb-c::make-form-tracking-stream-observer sb-int::form-tracking-stream-form-start-char-pos
       sb-int::form-tracking-stream-form-start-byte-pos sb-int::line/col-from-charpos")
    (each (read-all "form-tracking-stream-form-start-char-pos form-tracking-stream-observer")
      (lambda ((name node)) unit
        (let ((setter (cat "setf:sb-int::" (tag name))))
          (ci-put (at s 18) setter (node "cross-io"))
          (ci-put (at s 1) setter (one "builtin" (node setter))) (progn0))))))
(defun xi-expand ((s node) (form node)) node
  (let ((spec (ci-pack s (ci-first form 1))))
    (if (or (< (size spec) 2) (> (size spec) 4)) (ci-bad s "with-fast-read-byte")
      (xi-read-form (lambda ((key str)) node (ci-cl-symbol s key))
        (ci-intern (ci-package s "sb-int") "fast-read-byte") spec (ci-cdr (ci-cdr form))
        (ci-gen s "stream") (ci-gen s "eof-error-p") (ci-gen s "eof-value")))))
(defun xi-call ((s node) (op str) (args node) (stream node) (v node)) node
  (cond ((= op "sb-int::form-tracking-stream-p")
         (if (= (size args) 1) (ci-nil) (ci-bad s op)))
        ((/= op "sb-impl::buffer-output") (ci-error s "error" "form tracking unavailable on cross host"))
        ((/= (size args) 5) (ci-bad s op))
        ((or (not (cf-array? v)) (ca-view? v) (sh-pointer? v) (/= (size (cq-shape v)) 1))
         (ci-type-error s "buffer-output expects a simple vector"))
        ((/= (get args 2) "0") (ci-error s "error" "cross buffer start must be zero"))
        ((= (get args 3) "0") (ci-nil))
        ((not (and (integer? (get args 3)) (integer? (get args 4)))) (ci-type-error s op))
        (else (xi-output s (pos (at (cq-shape v) 0)) (pos (at args 3)) (pos (at args 4))
                (lambda ((i i64)) node (ca-linear-read s v (iv-num i)))
                (lambda ((x node)) unit (sf-write-binary-byte s x stream) (progn0))))))
