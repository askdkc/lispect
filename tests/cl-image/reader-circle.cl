(let ((x (read-from-string "#1=(a . #1#)"))) (assert (eq x (cdr x))))
(let ((x (read-from-string "#1=(#1#)"))) (assert (eq x (car x))))
(let ((x (read-from-string "#1=#(#1#)"))) (assert (eq x (aref x 0))))
(let ((x (read-from-string "#1=(a . #2=(b . #1#))")))
  (assert (eq x (cddr x))) (assert (eq 'b (cadr x))))
(let ((x (read-from-string "(#01=(a b) #1#)"))) (assert (eq (car x) (cadr x))))
(dolist (text '("#1#" "(#1=(a) #1=(b))" "#1=#1#" "#1=#2=#1#" "#=(a)" "##"))
  (assert (handler-case (progn (read-from-string text) nil) (reader-error () t))))
(let ((*read-suppress* t)) (assert (null (read-from-string "#1=#1#"))))
t
(with-input-from-string (s "#1=(a) #1#")
  (read s)
  (assert (handler-case (progn (read s) nil) (reader-error () t))))
t
