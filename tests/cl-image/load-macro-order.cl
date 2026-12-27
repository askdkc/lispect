(defvar *slot-trace* nil)
(defmacro slot-first () '(eval-when (:compile-toplevel :load-toplevel :execute) (push :first *slot-trace*)))
(defmacro slot-next () (unless (eq (car *slot-trace*) :first) (error "previous expansion has not run")) '(push :second *slot-trace*))
(defmacro define-two-slots () '(progn (slot-first) (slot-next)))
(define-two-slots)
(assert (equal *slot-trace* '(:second :first)))
t
