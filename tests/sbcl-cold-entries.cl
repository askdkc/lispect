; SBCL src/compiler/generic/genesis.lisp COLD-FSET and FOP-LOAD-CODE.
; Darwin ARM64 uses a raw entry address in both the FDEFN and SIMPLE-FUN.
; See compiler/sbcl/COPYING and CREDITS.
(in-package "SB-FASL")
(defun lispect-check-entry (name)
  (let* ((cell (gethash (warm-fun-name name) *cold-fdefn-objects*))
         (fun (cold-fdefn-fun cell))
         (start (cold-fun-entry-addr fun))
         (range (assoc fun *funaddr-range-table* :test #'descriptor=)))
    (assert (= (descriptor-widetag fun) sb-vm:simple-fun-widetag))
    (assert (and range (< start (cdr range)) (zerop (mod start 4))))
    (assert (= start (read-bits-wordindexed cell sb-vm:fdefn-raw-addr-slot)
                     (read-bits-wordindexed fun sb-vm:simple-fun-self-slot)))
    start))

(in-package "SB-COLD")
(defun lispect-check-early-entries ()
  (destructuring-bind (prefix objects next names bindings)
      *lispect-cold-continuation*
    (declare (ignore prefix next))
    (assert (>= (length objects) 3))
    (progv names bindings
      (let ((a (sb-fasl::lispect-check-entry 'sb-xc:constantp))
            (b (sb-fasl::lispect-check-entry
                (find-symbol "CONSTANT-FORM-VALUE" "SB-C"))))
        (assert (/= a b))
        (list a b)))))

(in-package "SB-FASL")
(defun lispect-check-entry-table ()
  (let ((ranges (make-hash-table :test 'eql)) (defined 0) (unresolved 0))
    ;; Local functions also have a raw self pointer but no FDEFN.
    (dolist (range *funaddr-range-table*)
      (let* ((fun (car range)) (address (cold-fun-entry-addr fun)))
        (assert (= sb-vm:simple-fun-widetag (descriptor-widetag fun)))
        (assert (and (zerop (mod address 4)) (< address (cdr range))))
        (assert (= address (read-bits-wordindexed fun sb-vm:simple-fun-self-slot)))
        (assert (not (gethash (descriptor-bits fun) ranges)))
        (setf (gethash (descriptor-bits fun) ranges) address)))
    (maphash
      (lambda (name cell)
        (declare (ignore name))
        (let ((fun (read-wordindexed cell sb-vm:fdefn-fun-slot)))
          (if (cold-null fun)
              (incf unresolved)
              (progn
                (assert (= (gethash (descriptor-bits fun) ranges)
                           (read-bits-wordindexed cell sb-vm:fdefn-raw-addr-slot)))
                (incf defined)))))
      *cold-fdefn-objects*)
    (assert (= (+ defined unresolved) (hash-table-count *cold-fdefn-objects*)))
    (list :functions (hash-table-count ranges) :defined defined :unresolved unresolved)))

(in-package "SB-COLD")
(defun lispect-check-loaded-code ()
  (let ((state *lispect-cold-continuation*))
    (assert state)
    (progv (fourth state) (fifth state)
      (cons (length (second state)) (sb-fasl::lispect-check-entry-table)))))
