; Two lowercase hex digits per input byte.
(defun hex ((s str)) str
  (fold (i 0 (bytes s)) (out "")
    (let* ((digits "0123456789abcdef")
           (b (byte-at s i))
           (hi (shr b 4))
           (lo (logand b 15)))
      (cat out (cat (slice digits hi (+ hi 1)) (slice digits lo (+ lo 1)))))))
(write (hex (read-file (arg 0))))
