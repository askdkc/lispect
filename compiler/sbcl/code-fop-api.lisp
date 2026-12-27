; SBCL src/{code/load,compiler/dump,compiler/generic/genesis}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The Lispect boundary returns a single FOP and its separate input
; stack. These are not a complete FASL stream or executable mapping.
(defun fc-install ((s node)) unit
  (xm-private s "sb-vm" "sanctify" "sanctify-for-execution")
  (xm-private s "lispect-sb" "code-fop" "dump-code-record load-cold-code-record"))
(defun fc-operand ((s node) (item node)) node
  (cond ((ir-kind? item "sb-kernel::constant") (at item 8))
        ((ci-null item) (ci-error s "error" "unbound code header constant"))
        ((ci-has " fdefinition known-fun load-time-value entry " (ci-kw (ci-car item))) item)
        (else (ci-unsupported s "code header operand"))))
(defun fc-output ((s node) (c node) (assembly node) (debug node)) node
  (let* ((ic (at c 13)) (v (at ic 11)) (boxed (pos (sh-count v)))
         (count (size (ci-pack s (at ic 12)))) (entries (ci-pack s (at assembly 4)))
         (fix (fc-fixups s (at assembly 6) (at assembly 8)))
         (stack (node "stack")) (bytes0 (ca-view-sequence s (at assembly 2))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((/= count (size entries)) (ci-bad s "function count mismatch"))
          (else
           (fold (i 4 boxed) (k 0)
             (when (ci-ok s) (push! stack (fc-operand s (at (at v 1) i)))) k)
           (push! stack debug)
           (each fix (lambda ((x node)) unit (push! stack x)))
           (let ((data (fc-dump s bytes0 boxed (= (ci-kw (at c 1)) "immobile") (size fix) count)))
             (if (ci-ok s) (two "values" (ca-convert s "(unsigned-byte 8)" data) (dl-vector stack)) (ci-nil)))))))
(defun fc-target ((s node) (value node)) node
  ; Only fully specified cold words are accepted here. Negative signed
  ; words and the unsigned 64-bit range both have an exact encoding.
  (if (and (dl-number? value) (>= (dl-cmp value (node "-9223372036854775808")) 0)
           (<= (dl-cmp value (node "18446744073709551615")) 0)) value
    (ci-type-error s "target descriptor word")))
(defun fc-input ((s node) (bytes0 node) (stack node) (base node) (serial node)) node
  (let* ((data (cf-sequence s bytes0)) (p (iv-num 0)) (items (cf-sequence s stack))
         (record (if (ci-ok s) (fc-load s data p) (ci-nil))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (/= (pos p) (size data)) (/= (fc-operand-count record) (size items)))
           (ci-bad s "expected one complete code record and its operand stack"))
          (else
           (fold (i 0 (- (shr (pos (at record 0)) 1) 3)) (k 0) (fc-target s (at items i)) k)
           (let ((code (if (ci-ok s) (ge-load s record items (iv-num (size items)) (pos base) (pos serial)) (ci-nil))))
             (if (ci-ok s) (two "values" (ca-convert s "(unsigned-byte 8)" (at code 0)) (dl-vector (at code 1)))
               (ci-nil)))))))
(defun fc-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "dump-code-record") (= n 3) (ir-component? x) (ir-kind? (at x 13) "sb-c::ir2-component")
              (ir-kind? y "sb-c::assembly")) (fc-output s x y z))
        ((and (= op "load-cold-code-record") (= n 4) (sx-fixnum? z) (bn-count? (at args 3) 4294967295))
         (fc-input s x y z (at args 3)))
        (else (ci-type-error s op))))
