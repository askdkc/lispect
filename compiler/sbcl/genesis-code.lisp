; SBCL src/compiler/generic/{genesis,objdef}.lisp, ARM64 little endian.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Cold addresses are explicit target values. No host pointer is written.
(defun ge-put ((bytes0 node) (offset i64) (word i64)) unit
  (fold (i 0 8) (k 0) (set-at! bytes0 (+ offset i) (iv-num (logand (shr word (* 8 i)) 255))) k)
  (progn0))
(defun ge-header ((bytes0 node) (boxed i64) (unboxed i64)) unit
  (let ((words (logand (+ (+ boxed (/ (+ unboxed 7) 8)) 1) -2)))
    (ge-put bytes0 0 (logior (shl words 32) 53))
    (ge-put bytes0 8 (* boxed 8))))
(defun ge-entry ((base i64) (header i64) (offset i64)) i64
  (logior (+ base header offset) 11))
(defun ge-code ((s node) (record node) (base i64) (serial i64) (constants node) (debug i64)) node
  (let* ((boxed (shr (pos (at record 0)) 1)) (header (ig-header-bytes boxed))
         (n (pos (at record 2))) (data (at record 3)) (slots (- boxed 4)))
    (cond ((or (/= (size constants) slots) (< base 0) (/= (logand base 15) 0)
               (> base (- 4611686018427387903 (+ header (size data))))
               (< serial 0) (> serial 4294967295) (not (fc-layout? data n boxed)))
           (ci-error s "error" "invalid cold code object"))
          (else
           (let ((bytes0 (fold (i 0 header) (v (node "octets")) (add v (iv-num 0))))
                 (entries (node "entries")))
             (ge-header bytes0 (/ header 8) (size data))
             (ge-put bytes0 24 debug)
             (fold (i 0 slots) (k 0)
               (ge-put bytes0 (* 8 (+ i 4)) (cn-low-word (at constants i))) k)
             (each data (lambda ((octet node)) unit (push! bytes0 octet)))
             (gc-code-adjust s bytes0 (/ (size bytes0) 8) serial)
             (fold (i 0 n) (k 0)
               (let* ((off (gc-code-offset bytes0 i)) (addr (+ base header off)))
                 (push! entries (iv-num (ge-entry base header off)))
                 (ge-put bytes0 (+ header off 8) (+ addr 16))) k)
             (two "cold-code" bytes0 entries))))))
