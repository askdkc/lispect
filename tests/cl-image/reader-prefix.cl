(let ((*readtable* (copy-readtable nil)))
  (set-macro-character #\! (lambda (stream marker)
    (declare (ignore marker))
    (let ((ch (read-char stream)))
      (funcall (get-macro-character ch) stream ch))))
  (assert (get-macro-character #\`))
  (assert (equal (eval (read-from-string "!`(!,(+ 1 1) !,@(list 3 4) !,.(list 5))")) '(2 3 4 5)))
  (format t "PREFIX-OK~%"))
t
