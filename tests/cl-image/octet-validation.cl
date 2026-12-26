(with-open-file (s "test.bin" :direction :output :if-exists :supersede :element-type '(unsigned-byte 8))
  (dolist (v (list 0 255 -1 256 1/2 3.5 #\A))
    (let ((before (file-position s)))
      (format t "~S: ~S ~S~%" v
              (handler-case (progn (write-byte v s) :ok) (type-error () :type-error))
              (- (file-position s) before)))))
(with-open-file (s "test.bin" :element-type '(unsigned-byte 8))
  (format t "~S ~S ~S~%" (read-byte s) (read-byte s) (read-byte s nil :end)))
