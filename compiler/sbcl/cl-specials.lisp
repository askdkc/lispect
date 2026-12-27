; SBCL src/code/cl-specials.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. All CL dynamic binding cells
; are created before any user or cross-host form is compiled.
(defun sv-cl-specials () str
  "* ** *** *break-on-signals* *compile-print* *compile-verbose*
   *debug-io* *debugger-hook* *default-pathname-defaults* *error-output*
   *features* *gensym-counter* *load-print* *load-verbose* *macroexpand-hook*
   *modules* *package* *print-array* *print-base* *print-case* *print-circle*
   *print-escape* *print-gensym* *print-length* *print-level* *print-lines*
   *print-miser-width* *print-pprint-dispatch* *print-pretty* *print-radix*
   *print-readably* *print-right-margin* *query-io* *random-state* *read-base*
   *read-default-float-format* *read-eval* *read-suppress* *readtable*
   *standard-input* *standard-output* *terminal-io* *trace-output* + ++ +++ - / // ///")
(defun sv-special ((s node) (symbol node) (value node)) unit
  (let ((key (ci-key symbol)))
    (ci-put (at s 12) key (ci-yes))
    (ci-global s key value)
    (progn0)))
(defun sv-bind-specials ((s node) (cl node)) unit
  (each (read-all (sv-cl-specials)) (lambda ((name node)) unit
    (sv-special s (ci-intern cl (tag name)) (ci-nil))))
  (each (read-all "*load-truename* *load-pathname* *compile-file-truename* *compile-file-pathname*")
    (lambda ((name node)) unit (sv-special s (ci-intern cl (tag name)) (ci-nil))))
  (ci-global s "*macroexpand-hook*" (ci-intern cl "funcall"))
  (ci-global s "*trace-output*" (one "stderr" (ci-nil))) (progn0))
(defun sv-print-specials ((s node)) unit
  (let ((pkg (ci-package s "sb-ext")))
    (each (read-all "*print-vector-length* *print-circle-not-shared*")
      (lambda ((name node)) unit (sv-special s (ci-export-name pkg (tag name)) (ci-nil))))))
