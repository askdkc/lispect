;;; -*- lexical-binding: t; -*-
(require 'ert)
;; Only test local pipes. Skip the upstream test file’s optional DNS probe.
(defvar internet-is-working nil)
(let ((test-dir (expand-file-name "test/src" (getenv "EMACS_SOURCE"))))
  (dolist (f '("alloc-tests.el" "keyboard-tests.el" "xdisp-tests.el" "process-tests.el"))
    (load (expand-file-name f test-dir) nil t t)))
(ert-run-tests-batch-and-exit
 '(or (member finalizer-object-type record-1 record-2 record-3
              keyboard-unread-command-events keyboard-lossage-size keyboard-inhibit-interaction
              process-test-sentinel-accept-process-output process-test-sentinel-sit-for
              process-test-stderr-buffer process-test-stderr-filter
              make-process/connection-type/pipe make-process/connection-type/pipe-2)
      "^keyboard-tests-rks-" "^xdisp-tests--find-directional-overrides-" "^test-get-display-property$"))
