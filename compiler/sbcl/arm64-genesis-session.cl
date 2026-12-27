; Retain real Genesis gspaces between successful --work-session requests.
; Source: SBCL 2.6.11 src/compiler/generic/genesis.lisp, SB-COLD:GENESIS.
; See COPYING and CREDITS. Use only in a dedicated partial-load host.
(in-package "SB-FASL")

(defun lispect-genesis-section (body operator)
  (let ((forms (remove-if-not
                (lambda (x) (and (consp x) (eq (car x) operator))) body)))
    (assert (= (length forms) 1))
    (car forms)))

(defun lispect-genesis-loop ()
  ;; Recompile the original DOLIST, including :BEGIN-FILE and its ordering.
  (let* ((source (cl-user::lispect-function-source 'sb-cold:genesis))
         (outer (lispect-genesis-section (cddr source) 'let))
         (inner (lispect-genesis-section (cddr outer) 'let))
         (loop-form (lispect-genesis-section (cddr inner) 'dolist))
         (spaces (mapcar (lambda (x) (if (consp x) (car x) x)) (second inner))))
    (assert (equal (second loop-form) '(file-name object-file-names)))
    (assert (eq (first (car (last loop-form))) 'cold-load))
    (assert (and (member '*dynamic* spaces) (member '*cold-symbols* spaces)))
    (let ((fn (compile nil `(lambda (object-file-names verbose foptrace-file-names)
                              ,loop-form))))
      (assert (compiled-function-p fn))
      (values fn (append '(core-file-name *cold-foreign-symbol-table*
                          *genesis-tls-counter* *package-id-count*
                          *uninterned-symbol-table* *dsd-index-cache*
                          *funaddr-range-table* *vacuous-slot-table*)
                        spaces)))))

(in-package "SB-COLD")
(defvar *lispect-cold-continuation* nil)

(defun lispect-start-cold-group (prefix descriptions tls-init)
  ;; Master needs post-load runtime initialization. Stop only after SHOW.
  (assert (null *lispect-cold-continuation*))
  (multiple-value-bind (next names) (sb-fasl::lispect-genesis-loop)
    (lispect-cold-load-prefix
     prefix 2 descriptions tls-init
     (lambda (objects)
       (setf *lispect-cold-continuation*
             (list prefix objects next names (mapcar #'symbol-value names)))))))

(defun lispect-advance-cold-group (count)
  ;; Consume the checkpoint before mutating it. On a condition the session
  ;; rolls back the whole request, including changes to the shared gspaces.
  (destructuring-bind (prefix previous next names bindings)
      *lispect-cold-continuation*
    (let* ((objects (lispect-genesis-inputs prefix count))
           (start (length previous)))
      (assert (> count start))
      (assert (equal previous (subseq objects 0 start)))
      (setf *lispect-cold-continuation* nil)
      (progv names bindings
        (funcall next (nthcdr start objects) t nil)
        (setf *lispect-cold-continuation*
              (list prefix objects next names (mapcar #'symbol-value names))))
      (list count (car (last objects))))))
