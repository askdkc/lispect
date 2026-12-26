(defparameter *saved-cycle*
  '#.(let* ((v (make-saved-slot :item '(1 2))) (w (make-saved-slot :item (saved-slot-item v) :next v)))
       (setf (saved-slot-next v) w)
       v))
