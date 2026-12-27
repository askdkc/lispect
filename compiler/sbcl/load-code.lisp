; SBCL src/code/load.lisp FOP-STRUCT, FOP-LOAD-CODE, FOP-FUN-ENTRY
; and FOP-FUNCALL-FOR-EFFECT. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. Resolve references first,
; before linking or calling any component.
(defun fl-header? ((data node)) bool
  (and (>= (size data) 6) (= (get data 0) "35")
       (or (= (get data 1) "33")
           (fold (i 1 6) (ok true) (and ok (= (pos (at data i)) (byte-at "# FASL" i)))))))
(defun fl-debug ((s node) (input node)) node
  (let* ((size0 (fg-var s input)) (layout (fg-pop s input)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (and (= (tag layout) "compiled-debug-layout") (>= (pos size0) 7)
                     (= (rem (- (pos size0) 7) 4) 0)))
           (ci-unsupported s "unsupported FOP-STRUCT layout"))
          (else
            (let* ((n (- (pos size0) 1)) (a (fg-take s input n)) (stack (at input 2)))
              (if (< a 0) (ci-nil)
                (let ((v (tn-record "sb-c::compiled-debug-info" 7)))
                  (fold (i 0 6) (k 0) (set-at! v (+ i 1) (at stack (+ a i))) k)
                  (set-at! v 7 (dl-vector (fold (i 6 n) (headers (node "args")) (add headers (at stack (+ a i))))))
                  v)))))))
(defun fl-load-code ((s node) (input node)) node
  (let* ((cursor (at input 1)) (p (iv-num (- (pos cursor) 1))) (record (fc-load s (at input 0) p)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (/= (get record 0) "8") (/= (get record 1) "2") (/= (get record 2) "1"))
           (ci-unsupported s "LOAD-CODE requires a closed single-entry component"))
          (else
           (let* ((parts (fc-pop s record (at input 2) (at input 3))))
             (if (not (ci-ok s)) (ci-nil)
               (let ((debug (at parts 1)) (fix (at parts 2)) (value (ab-decode (at record 3))))
                 (cond ((not (and (ir-kind? debug "sb-c::compiled-debug-info") (= (size (at debug 7)) 4)))
                        (ci-error s "invalid-fasl" "inconsistent SIMPLE-FUN metadata"))
                       ((not (and (= (get fix 0) "0") (ci-null (at fix 1))))
                        (ci-unsupported s "unresolved LOAD-CODE fixups"))
                       ((not (found value)) (ci-unsupported s "unrecognized ARM64 entry"))
                       (else (move cursor (pos p))
                             (add (two "native-component" value (at record 3)) debug))))))))))
(defun fl-entry ((s node) (input node)) node
  (let* ((index (fg-var s input)) (code (fg-pop s input)))
    (if (and (= (tag index) "0") (= (tag code) "native-component"))
      (one "native-entry" code) (ci-error s "invalid-fasl" "invalid FOP-FUN-ENTRY index"))))
(defun fl-operation ((s node) (input node) (op i64) (pending node) (extra (fn (node i64) unit))) unit
  (cond ((= op 109) (fg-push input (node "compiled-debug-layout")))
        ((= op 48) (fg-push input (fl-debug s input)))
        ((= op 17) (fg-push input (fl-load-code s input)))
        ((= op 21) (fg-push input (fl-entry s input)))
        ((= op 56)
         (let* ((argc0 (fg-var s input)) (fn (fg-pop s input)))
           (if (and (= (tag argc0) "0") (= (tag fn) "native-entry"))
             (push! pending (at fn 0)) (progn (ci-unsupported s "FASL effect call") (progn0)))))
        (else (funcall extra input op))))
(defun fl-read ((s node) (data node) (version str) (flags str) (extra (fn (node i64) unit))) node
  (let ((p (iv-num 0)) (pending (node "components")))
    (while (and (< (pos p) (size data)) (ci-budget s))
      (fh-read s data p version flags)
      (when (ci-ok s)
        (fg-read s (fg-input data p) (lambda ((input node) (op i64)) unit
          (fl-operation s input op pending extra))) (progn0)))
    (if (ci-ok s) pending (ci-nil))))
