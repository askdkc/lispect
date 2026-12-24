;; Run the same read-only consumers on a displaced adjustable string.
(let* ((storage (copy-seq "_HELLO_"))
       (view (make-array 5 :element-type 'character :displaced-to storage
                         :displaced-index-offset 1 :adjustable t))
       (pkg (make-package "VIEW-CHECK" :use nil)))
  (unwind-protect
      (let ((sym (intern view pkg)))
        (assert (eq sym (find-symbol "HELLO" pkg)))
        (assert (eq sym (find-symbol view pkg)))
        (assert (equal (file-namestring view) "HELLO"))
        (assert (equal (namestring (pathname view)) "HELLO"))
        (assert (eq (read-from-string view) 'hello))
        (assert (equal (read-line (make-string-input-stream view 1 4)) "ELL"))
        (assert (equal storage "_HELLO_"))
        (prin1 (list (symbol-name sym) (namestring view))))
    (delete-package pkg)))
(terpri)
t

;; Read distinct empty, terminated and unterminated lines. Preserve the
;; second value at EOF and isolate the file from mutations to a line.
(with-input-from-string (input (format nil "~%雨~%tail"))
  (dotimes (i 4)
    (prin1 (multiple-value-list (read-line input nil :end)))
    (terpri)))
(with-open-file (a *load-truename* :direction :input)
  (with-open-file (b *load-truename* :direction :input)
    (let ((first (read-line a)))
      (setf (char first 0) #\X)
      (assert (char= #\; (char (read-line b) 0)))
      (assert (string= (read-line a) (read-line b))))))
t
