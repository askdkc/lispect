;;; -*- lexical-binding: t; -*-
(require 'ert)
;; Only test local pipes. Skip the upstream test file’s optional DNS probe.
(defvar internet-is-working nil)
(let ((test-dir (expand-file-name "test/src" (getenv "EMACS_SOURCE"))))
  (dolist (f '("alloc-tests.el" "keyboard-tests.el" "xdisp-tests.el" "process-tests.el"
               "syntax-tests.el" "floatfns-tests.el" "cmds-tests.el" "buffer-tests.el" "fns-tests.el" "search-tests.el"))
    (load (expand-file-name f test-dir) nil t t)))
(ert-run-tests-batch-and-exit
 '(or (member fns-tests-weak-key-removal fns-tests-weak-value-removal fns-tests-weak-and-removal fns-tests-weak-or-removal
              fns-tests-puthash-weak fns-tests-hash-table-weakness finalizer-object-type record-1 record-2 record-3
              fns-tests-sort fns-tests-sort-kw fns-tests-sort-gc
              parse-partial-sexp-continue-over-comment-marker syntax-class-character-test
              parse-partial-sexp-paren-comments test-from-to-parse-partial-sexp syntax-char-syntax
              floatfns-tests-ceiling floatfns-tests-floor floatfns-tests-round floatfns-tests-truncate
              divide-extreme-sign
              test-buffer-line-stats-nogap test-buffer-line-stats-gap test-line-number-at-position
              forward-line-with-bignum test-buffer-base-buffer-indirect test-make-indirect-buffer-1
              test-overlay-insert-before-markers-at-start test-overlay-insert-before-markers-at-end
              test-overlay-insert-before-markers-empty search-test--replace-match-update-data
              keyboard-unread-command-events keyboard-lossage-size keyboard-inhibit-interaction
              process-test-sentinel-accept-process-output process-test-sentinel-sit-for
              process-test-stderr-buffer process-test-stderr-filter
              make-process/connection-type/pipe make-process/connection-type/pipe-2)
      "^keyboard-tests-rks-" "^xdisp-tests--find-directional-overrides-" "^test-get-display-property$"))
