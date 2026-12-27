; Compatibility entry for a live cold build, including --retry-load.
; A cached method may have been compiled with the macro still undefined.
(in-package "SB-COLD")
(unless (get-dispatch-macro-character #\# #\| *xc-readtable*)
  (load "obj/lispect/reader.cl"))
(unless (macro-function 'cl:print-unreadable-object)
  (load "obj/lispect/print.cl")
  (when (find-class 'sb-kernel::ctype nil)
    (in-host-compilation-mode (lambda () (load "obj/lispect/print-users.cl")))))
