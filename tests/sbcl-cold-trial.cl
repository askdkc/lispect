; Use only inside an isolated --work-session request. Trial object files
; share the saved compiler but must never replace the committed prefix.
; make-genesis-2 order via the saved upstream DOLIST.
(in-package "SB-COLD")
(defun lispect-trial-suffix (prefix first last)
  (destructuring-bind (original previous next names bindings)
      *lispect-cold-continuation*
    (declare (ignore original))
    (assert (= first (1+ (length previous))))
    (let* ((*target-obj-prefix* prefix)
           (entries (remove-if (lambda (x) (member :not-target (cdr x)))
                               (get-stems-and-flags 2)))
           (group (subseq entries (1- first) last)))
      (dolist (entry group)
        (let ((path (stem-object-path (car entry) (cdr entry) :target-compile)))
          (lispect-check-target-source (car entry) path)))
      (progv names bindings
        (dolist (entry group)
          (let* ((path (stem-object-path (car entry) (cdr entry) :target-compile))
                 (start (get-internal-real-time)))
            (funcall next (list path) t nil)
            (format t "~&TRIAL-COLD-LOAD ~S ~D ~D~%" (car entry)
                    (length sb-fasl::*funaddr-range-table*) (- (get-internal-real-time) start))
            (finish-output)))
        (format t "~&TRIAL-ENTRIES ~S~%" (sb-fasl::lispect-check-entry-table))
        (finish-output))))
  ;; A successful request would promote the mutated heap. Trigger the
  ;; same transaction rollback as on a real fault, after printing checks.
  (error "Discard trial heap after checks"))
