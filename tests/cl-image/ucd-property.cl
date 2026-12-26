(defparameter **proplist-properties** nil)
(defun parse-property (stream &optional name)
  (let ((result (lispect:ucd-property-values stream)))
    (when name (push name **proplist-properties**) (push result **proplist-properties**))))
(setf **proplist-properties** nil)
(with-input-from-string (s "# one = sign
0041..0042 ; Foo # x
0044 ; Foo=Bar
# =====
0050 ; Bar
# =====
")
  (parse-property s :foo)
  (parse-property s :bar)
  (assert (equalp (first **proplist-properties**) #(80 80)))
  (assert (equalp (third **proplist-properties**) #(65 66 68 68))))
(with-input-from-string (s "# =====
")
  (parse-property s :empty)
  (assert (equalp (first **proplist-properties**) #())))
(dolist (bad '("xyz ; Foo" "0001..0002..0003 ; Foo"))
  (assert (handler-case (with-input-from-string (s bad) (parse-property s :bad) nil)
            (error () t))))
t
