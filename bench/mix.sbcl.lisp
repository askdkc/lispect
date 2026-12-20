; The largest sum is below 2^61. Keep the loop in 64-bit SBCL fixnums.
#-64-bit (error "Benchmark requires a 64-bit SBCL")

(defun checksum (n)
  (declare (type (unsigned-byte 29) n)
           (optimize (speed 3) (safety 0) (debug 0)))
  (let ((total 0))
    (declare (type fixnum total))
    (dotimes (i n total)
      (let ((x (logand (+ (* i 1664525) 1013904223) #xffffffff)))
        (incf total (logxor x (ash x -16)))))))

(let ((n (parse-integer (second sb-ext:*posix-argv*))))
  (check-type n (unsigned-byte 29))
  (format t "~d~%" (checksum n)))
