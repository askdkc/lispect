;;; Differential oracle: SBCL's actual 32-bit varint routines.
(defun codec-case (n)
  (let ((buf (make-array 0 :element-type '(unsigned-byte 8) :adjustable t :fill-pointer 0)))
    (sb-c::write-var-integer n buf)
    (multiple-value-bind (value end) (sb-c::read-var-integer buf 0)
      (assert (= value n)) (assert (= end (length buf))))
    (format t "~d:~{~d~^,~}~%" n (coerce buf 'list))))
(dolist (n '(0 1 127 128 255 256 16383 16384 2097151 2097152 268435455 268435456 4294967295))
  (codec-case n))
(loop repeat 10000 for seed = 42 then n
      for n = (mod (+ (* seed 1664525) 1013904223) 4294967296)
      do (codec-case n))
