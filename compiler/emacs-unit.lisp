; Match the pinned Emacs 31 closure layout at the typed block level.
; Do not splice through the byte-code, module, or ordinary lambda paths.
(defun eu-field-read ((b node) (offset str) (slot str)) bool
  (let ((addr (at (at b 3) 2)) (load (at (at b 4) 2)))
    (and (= (head addr) "offset") (= (size addr) 6) (= (get addr 4) "18")
         (= (eu-text (at addr 2)) "i8") (= (eu-text (at (at addr 5) 1)) offset)
         (= (head load) "read") (= (get load 2) (get (at b 3) 1))
         (= (get (at b 4) 1) slot))))
(defun eu-closure-edge ((f node) (patch node)) unit
  (require (and (= (size f) 62) (= (size (at f 4)) 174) (= (get f 3) "3"))
           "unit: incompatible Emacs closure frame")
  (let* ((slots (at f 4)) (block (at f 14)) (test (at (at f 10) 7)))
    (require (and (= (size block) 6) (= (head test) "case")
                  (= (eu-text (at (at test 4) 0)) "4611686018947481600")
                  (= (iv-text (at (at test 4) 1)) "(6)")
                  (= (iv-text (at (at f 11) 8)) "(branch 25 (7) (8))")
                  (= (get (at (at f 13) 8) 1) "32")
                  (= (head (at (at (at f 13) 8) 2)) "9")
                  (= (eu-text (at (at slots 1) 1)) "%nargs")
                  (= (eu-text (at (at slots 2) 1)) "%arg_vector")
                  (= (eu-text (at block 1)) "cond.true")
                  (eu-field-read (at f 11) "8" "22")
                  (eu-field-read (at f 13) "16" "29")
                  (eu-field-read block "24" "34")
                  (= (iv-text (at block 5)) "(jump (14 34 22))")
                  (= (size patch) 3) (= (head (at patch 0)) "slots"))
             "unit: incompatible Emacs closure dispatch edge")
    (set-at! block 5 (at (read-all "(jump (57))") 0))
    (fold (i 1 (size (at patch 0))) (k 0) (push! slots (at (at patch 0) i)) 0)
    (push! f (at patch 1)) (push! f (at patch 2))))

(defun eu-module ((forms node) (records node)) unit
  (let ((patched (node "")))
    (when (> (argc) 1)
      (require (= (argc) 2) "unit: expected source and optional closure dispatch")
      (each forms (lambda ((f node)) unit
        (when (and (= (head f) "native") (= (eu-text (at (at f 1) 0)) "@funcall_lambda"))
          (require (not (found patched)) "unit: duplicate closure entry")
          (eu-closure-edge f (read-all (read-file (arg 1))))
          (set-tag! patched "yes"))))
      (require (found patched) "unit: missing closure entry"))
    (ir-module forms records true)
    (when (found patched) (print "\ndeclare { ptr, i64 } @lp_try_closure(i64, i64, i64, i64, ptr)"))))

(defun eu-input ((source str) (layouts bool)) unit
  (let* ((forms (read-all source)) (records (ir-prepare forms)))
    (if layouts (eu-report-layouts records) (eu-module forms records))))

; Re-read the exact serialized source before returning the checked module.
; Length framing preserves multiline metadata and quoted foreign names.
(defun eu-import ((s str) (checked bool)) unit
  (let* ((rows (node "")) (program (li-module s rows)) (effects (join rows "\n")))
    (unless checked (ir-check (read-all program)) (progn0))
    (when checked (print (decimal (bytes program))) (print (decimal (bytes effects))))
    (write program)
    (when checked (write effects) (eu-input program false))))

(defun eu-merge-stream ((s str) (host-size str) (mark-size str)) str
  (let ((n (integer (li-natural host-size))) (m (integer (li-natural mark-size))))
    (require (and (> n 0) (> m 0) (< n (bytes s)) (< m (- (bytes s) n))) "heap: invalid input sizes")
    (li-merge (slice s 0 n) (slice s n (+ n m)) (slice s (+ n m) (bytes s)))))
(defun eu-main () unit
 (cond
  ((and (= (argc) 3) (= (arg 0) "--merge-heap-stream"))
   (write (eu-merge-stream (read-file "-") (arg 1) (arg 2))))
  ((and (= (argc) 4) (= (arg 0) "--merge-heap"))
   (write (li-merge (read-file (arg 1)) (read-file (arg 2)) (read-file (arg 3)))))
  ((and (= (argc) 1) (or (= (arg 0) "--import") (= (arg 0) "--import-checked")))
   (eu-import (read-file "-") (= (arg 0) "--import-checked")))
  (else (eu-input (read-file (arg 0)) (and (= (argc) 2) (= (arg 1) "--layouts"))))))
