(with-input-from-string (s "outer #| inner |# end |# 42")
  (assert (null (multiple-value-list
                 (funcall (get-dispatch-macro-character #\# #\|) s #\| nil))))
  (assert (char= (peek-char nil s) #\Space))
  (assert (= (read s) 42)))
(let ((*readtable* (copy-readtable nil)))
  (set-dispatch-macro-character #\# #\| (lambda (s c n) (declare (ignore s c n)) :seen))
  (assert (eq :seen (read-from-string "#|"))))
t
