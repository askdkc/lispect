;;; Load after upstream INIT.LSP and its DOIT.LSP exclusions, inside a
;;; private copy of the suite. Run (lispect-ansi-entries 21951) there.
;;; RT:DO-TESTS wraps every entry in one evaluation budget. Instead LOAD
;;; one ordinary top-level call per registered entry. Keep RT's checker,
;;; order, package, sandbox and shared image. No step-limit overrides.
(in-package :cl-user)

(defun lispect-ansi-entries (expected-count)
  (let ((entries (cdr rt::*entries*))
        (driver "lispect-rt-entries.lsp"))
    (assert (= expected-count (length entries)))
    (with-open-file (out driver :direction :output :if-exists :supersede)
      (dotimes (i expected-count)
        (write-line "(cl-user::lispect-ansi-next)" out)))
    (let ((*package* (find-package :cl-test))
          (*lispect-rt-left* entries)
          (*lispect-rt-index* 0)
          (*lispect-rt-failures* 0))
      (declare (special *lispect-rt-left* *lispect-rt-index* *lispect-rt-failures*))
      (load driver)
      (assert (null *lispect-rt-left*))
      (assert (= expected-count *lispect-rt-index*))
      (format t "~&ANSI-RESULT ~D ~D ~D~%" *lispect-rt-index*
              (- *lispect-rt-index* *lispect-rt-failures*) *lispect-rt-failures*)
      (zerop *lispect-rt-failures*))))

(defun lispect-ansi-next ()
  (declare (special *lispect-rt-left* *lispect-rt-index* *lispect-rt-failures*))
  (let* ((entry (first *lispect-rt-left*))
         (*default-pathname-defaults* rt::*sandbox-path*)
         (name (rt::name entry))
         (result (rt::do-entry entry)))
    (incf *lispect-rt-index*)
    (unless (eq result name) (incf *lispect-rt-failures*))
    (format t "~&ANSI-ENTRY ~D ~A ~S~%" *lispect-rt-index*
            (if (eq result name) "PASS" "FAIL") name)
    (setq *lispect-rt-left* (rest *lispect-rt-left*))
    (finish-output)
    t))
