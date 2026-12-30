; Executed by the native ARM64 test runner. No compiler or shell
; subprocess is needed by this test program.
(let* ((root (arg 0)) (x (cat root "/binary")) (y (cat root "/text"))
       (data "0001ff00807f0a410056") (plain "test\nこんにちは\n"))
  (assert (= (console "write-hex-new" (cat x (cat "\n" data))) "10"))
  (assert (= (console "read-hex" x) data))
  (assert (= (console "write-text-new" (cat y (cat "\n" plain))) (decimal (bytes plain))))
  (assert (= (read-file y) plain))
  (assert (= (console "text-sha256" plain) (console "file-sha256" y)))
  (assert (= (console "encode-hex" plain) (console "read-hex" y)))
  (assert (= (console "page-digests" (console "read-hex" x)) (console "file-sha256" x)))
  (print "Native binary I/O and file digests verified"))
