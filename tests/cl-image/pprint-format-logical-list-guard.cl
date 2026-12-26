(let ((*print-circle* nil) (*print-length* nil) (*print-pretty* t))
  (let ((x (list 'a 'b)))
    (setf (cdr (last x)) x)
    (format nil "~:<~@{~W~^ ~_~}~:>" x)))
