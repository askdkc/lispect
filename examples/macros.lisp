; Only one copy of the argument runs, even when it has an effect.
(defmacro twice (value)
  `(let ((#:tmp ,value))
     (+ #:tmp #:tmp)))

(let ((tmp 21))
  (print (twice (progn (print "once") tmp))))
