; SBCL 2.6.11 src/code/cross-io.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; WITH-FAST-READ-BYTE captures all three arguments once. FAST-READ-BYTE
; is lexical, so nesting two input streams does not replace either one.
(defun xi-read-form ((cl (fn (str) node)) (fast node) (spec node) (body node)
                     (stream node) (errorp node) (eof node)) node
  (let* ((fail (if (> (size spec) 2) (at spec 2) (node "t")))
         (value (if (> (size spec) 3) (at spec 3) (ci-nil)))
         (init (dl-pair (ci-two stream (at spec 1)) (ci-two (ci-two errorp fail) (ci-two eof value))))
         (read-call (dl-pair (funcall cl "read-byte") (dl-pair stream (ci-two errorp eof))))
         (typed (dl-pair (funcall cl "the") (ci-two (at spec 0) read-call)))
         (local (dl-pair fast (ci-two (ci-nil) typed)))
         (scope (dl-pair (funcall cl "flet") (dl-pair (ci-one local) body))))
    (dl-pair (funcall cl "let") (ci-two init scope))))
; BUFFER-OUTPUT uses byte offsets. The target storage width belongs to
; the caller and can be different from the host vector element width.
(defun xi-output ((s node) (count i64) (end i64) (width i64)
                  (read (fn (i64) node)) (write (fn (node) unit))) node
  (cond ((= end 0) (ci-nil))
        ((or (< end 0) (< width 8) (> width 64) (/= (rem width 8) 0)
             (/= (rem end (/ width 8)) 0) (> (/ end (/ width 8)) count))
         (ci-error s "error" "invalid cross buffer size"))
        (else (let* ((step (/ width 8)) (n (/ end step)) (i (iv-num 0)))
                (while (and (ci-ok s) (< (pos i) n))
                  (let ((x (funcall read (pos i))))
                    (if (not (dl-number? x)) (progn (ci-type-error s "buffer-output element") (progn0))
                      (let ((word (cn-low-word x)))
                        (fold (j 0 step) (k 0)
                          (when (ci-ok s) (funcall write (iv-num (logand (shr word (* 8 j)) 255)))) 0)
                        (progn0))))
                  (move i (+ 1 (pos i))))
                (ci-nil)))))
