; SBCL src/cold/defun-load-or-cload-xcompiler.lisp, serial host path.
; See COPYING and CREDITS. Use an isolated checkpoint copy. The existing
; math journal can be updated by the upstream WITH-MATH-JOURNAL macro.
(let* ((entries (remove-if (lambda (row) (member :not-host (cdr row)))
                           (get-stems-and-flags 1)))
       (start (get-internal-real-time)))
  (assert (<= 0 *direct-prefix* (1- *direct-end*) (length entries)))
  (assert (<= 0 *direct-recheck* *direct-prefix*))
  (assert (member *direct-mode* '(:load :compile)))
  (with-math-journal
    (let ((i 0))
      (dolist (entry (subseq entries 0 *direct-prefix*))
        (if (= (incf i) *direct-recheck*)
            (let ((file (stem-source-path (car entry))))
              (in-host-compilation-mode (lambda () (load file)))
              (format t "~&RECHECK-OK ~D ~A~%" i file))
            (host-load-stem (car entry) (cdr entry)))))
    (format t "~&PREFIX-TIME ~D ~D~%" (- (get-internal-real-time) start)
            internal-time-units-per-second)
    (let ((*direct-group* (subseq entries *direct-prefix* *direct-end*)))
      (declare (special *direct-group*))
      (load "obj/lispect/arm64-direct.cl"))))
