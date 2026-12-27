; SBCL src/compiler/assem.lisp ASSEMBLE-SECTIONS. CMUCL public domain.
; See COPYING and CREDITS. Function headers appear in descending address
; order in the byte vector and ascending order in ASSEMBLY-FUN-TABLE.
(defun at-length ((n i64)) i64 (* 4 (+ n 1)))
(defun at-write ((data node) (start i64) (n i64) (value i64)) unit
  (fold (i 0 n) (k 0)
    (sb-lane-set-raw data (+ start i) (logand 255 (shr value (* i 8)))) 0)
  (progn0))
(defun at-valid-offsets? ((entries node) (length0 i64)) bool
  (fold (i 0 (size entries)) (ok true)
    (let ((offset (at entries i)))
      (and ok (integer? (tag offset)) (>= (pos offset) 0) (< (pos offset) length0)
           (or (= i 0) (> (pos (at entries (- i 1))) (pos offset)))))))
(defun at-finish ((s node) (seg node) (end node) (entries node)) node
  (let* ((v (at seg 1)) (bytes0 (sa-raw-data v)) (size0 (size bytes0))
         (n (size entries)) (len (at-length n)) (start (- size0 len)))
    (cond ((or (not (integer? (tag end))) (< (pos end) 0) (> n 2047)
               (/= (rem (+ size0 (pos (at seg 10))) 16) 0)
               (< start (pos end)) (> (- start (pos end)) 15)
               (not (at-valid-offsets? entries (pos end))))
           (ci-error s "error" "invalid code component trailer"))
          (else
            (at-write bytes0 (- size0 2) 2 len)
            (at-write bytes0 (- size0 4) 2 (logior (shl n 5) (- start (pos end))))
            (fold (i 0 n) (offsets (ci-nil))
              (let ((offset (at entries i)))
                (at-write bytes0 (+ start (* 4 i)) 4 (pos offset))
                (dl-pair offset offsets)))))))
(defun at-component ((segment node) (end node) (table node) (elsewhere node) (eh node) (sites node)) node
  (let ((assembly (two "struct" (node "sb-c::assembly") segment)))
    (push! assembly (at segment 1)) (push! assembly end) (push! assembly table)
    (push! assembly elsewhere) (push! assembly (at segment 24))
    (push! assembly eh) (push! assembly sites) assembly))
