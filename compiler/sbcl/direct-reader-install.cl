(in-package "SB-COLD")
(unless (get-dispatch-macro-character #\# #\| *xc-readtable*)
  (set-dispatch-macro-character #\# #\| #'lispect-xc-readers::sharp-vertical-bar *xc-readtable*))
