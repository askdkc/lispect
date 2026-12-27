; Pass these forms to --eval after loading the pinned loader.lisp.
; The observer does not handle or muffle the original condition.
(defvar *lispect-target-active* nil)
(handler-bind
    ((error (lambda (condition)
              (when *lispect-target-active*
                (format *error-output* "~&XC-ERROR ~S~%" (type-of condition))
                (when (typep condition 'cell-error)
                  (format *error-output* "XC-CELL ~A~%" (cell-error-name condition)))
                (when (typep condition 'simple-condition)
                  (format *error-output* "XC-CONTROL ~A~%" (simple-condition-format-control condition)))))))
  (load-sbcl-file "make-host-2.lisp"))
