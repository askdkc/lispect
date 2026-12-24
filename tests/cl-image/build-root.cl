;;; Text and octet artifacts, closed-stream promotion, no implicit host write.
(ensure-directories-exist "root/nested/text.txt")
(with-open-file (s "root/nested/text.txt" :direction :output :if-exists :supersede)
  (write-string "actual SBCL host output" s))
(with-open-file (s "root/nested/data.bin" :direction :output
                     :element-type '(unsigned-byte 8) :if-exists :supersede)
  (dolist (b '(0 10 255 128 65)) (write-byte b s)))
(rename-file "root/nested/text.txt" "renamed.txt")
(assert (probe-file "root/nested/renamed.txt"))
(assert (not (probe-file "root/nested/text.txt")))
t
