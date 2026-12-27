; SBCL src/compiler/dump.lisp DUMP-FIXUPS and generic/genesis.lisp
; APPLY-FIXUPS. CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. CL objects remain in the FOP stack until
; the caller supplies their cold descriptors.
(defun fc-fixups ((s node) (notes node) (alloc node)) node
  (let ((items (two "fixups" (fx-reapply s notes) alloc)) (p (dl-box notes)))
    (while (and (ci-more p) (ci-budget s))
      (let* ((note (ci-pop p)) (fix (at note 2)) (flavor (at fix 2)) (name (at fix 1))
             (numeric (ci-has " code-object card-table-index-mask " (ci-kw flavor))))
        (when (and numeric (not (ci-null name))) (ci-type-error s "unexpected named fixup") (progn0))
        (push! items (fx-pack s (at note 3) (at note 1) flavor (iv-num (if numeric 1 0))))
        (unless numeric (push! items name))))
    items))
(defun fc-operand-count ((record node)) i64
  (+ (- (shr (pos (at record 0)) 1) 4) 1 (pos (at record 1))))
(defun fc-pop ((s node) (record node) (stack node) (top node)) node
  (let* ((n (fc-operand-count record)) (before (pos top)) (start (- before n)))
    (if (or (< start 0) (> before (size stack))) (ci-error s "error" "LOAD-CODE stack underflow")
      (let* ((constants (- (shr (pos (at record 0)) 1) 4)) (debug (+ start constants))
             (slots (fold (i start debug) (out (node "constants")) (add out (at stack i))))
             (fix (fold (i (+ debug 1) before) (out (node "fixups")) (add out (at stack i)))))
        (move top start)
        (add (two "operands" slots (at stack debug)) fix)))))
(defun ge-code-fixups ((s node) (record node) (bytes0 node) (base i64) (fix node)) unit
  (let* ((header (nf-read bytes0 8 8)) (limit (fc-size (at record 3))) (i (iv-num 2)))
    (when (or (/= (get fix 0) "0") (not (ci-null (at fix 1))))
      (ci-unsupported s "retained GC fixups or allocation sites") (progn0))
    (while (and (< (pos i) (size fix)) (ci-budget s))
      (let* ((word (at fix (pos i))) (fields (if (dl-number? word) (fx-unpack s word) (ci-nil))))
        (cond ((/= (size fields) 4) (ci-type-error s "cold fixup word") (progn0))
              ((and (= (get fields 2) "5") (= (ci-kw (at fields 1)) "absolute") (= (get fields 3) "1"))
               (let ((offset (at fields 0)))
                 (if (and (ca-subscript? offset (iv-num (- limit 7))) (= (logand (pos offset) 7) 0)
                          (> (pos offset) 0))
                   (let ((p (+ header (pos offset))))
                     (ge-put bytes0 p (+ base 15 (nf-read bytes0 p 8))))
                   (progn (ci-type-error s "absolute code fixup offset") (progn0)))))
              (else (ci-unsupported s "unresolved cold target fixup") (progn0)))
        (move i (+ 1 (pos i)))))))
(defun ge-load ((s node) (record node) (stack node) (top node) (base i64) (serial i64)) node
  (let* ((saved (pos top)) (parts (fc-pop s record stack top)))
    (if (not (ci-ok s)) (ci-nil)
      (let* ((slots (at parts 0)) (debug (at parts 1))
             (code (if (and (dl-number? debug)
                            (fold (i 0 (size slots)) (ok true) (and ok (dl-number? (at slots i)))))
                     (ge-code s record base serial slots (cn-low-word debug))
                     (ci-type-error s "expected resolved target descriptors"))))
        (when (ci-ok s) (ge-code-fixups s record (at code 0) base (at parts 2)))
        (if (ci-ok s) code (progn (move top saved) (ci-nil)))))))
