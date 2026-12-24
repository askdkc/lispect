;;; Requires the native image; the portable source diagnostic does not
;;; execute ARM64 compiled components.
(with-open-file (s "rename-source.cl" :direction :output :if-exists :supersede)
  (write-line "(defun rename-compiled-test-value () 42)" s))
(let ((temporary (compile-file "rename-source.cl" :output-file "rename-temporary.lpc")))
  (assert (probe-file temporary))
  (with-open-file (s "rename-permanent.lpc" :direction :output :if-exists :supersede)
    (close s))
  (delete-file "rename-permanent.lpc")
  (rename-file temporary "rename-permanent.lpc")
  (assert (not (probe-file temporary)))
  (assert (probe-file "rename-permanent.lpc"))
  (load "rename-permanent.lpc")
  (assert (= 42 (rename-compiled-test-value))))
t
