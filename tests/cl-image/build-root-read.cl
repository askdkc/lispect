;;; This file must be loaded in a different process from build-root.cl.
(assert (equal "actual SBCL host output"
               (with-open-file (s "root/nested/renamed.txt") (read-line s))))
(assert (equal '(0 10 255 128 65)
               (with-open-file (s "root/nested/data.bin" :element-type '(unsigned-byte 8))
                 (loop for b = (read-byte s nil :eof) until (eq b :eof) collect b))))
t
