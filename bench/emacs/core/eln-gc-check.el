;;; -*- lexical-binding: t; -*-
(require 'cl-lib)
(let* ((file (expand-file-name (pop command-line-args-left)))
       (fn (intern (pop command-line-args-left)))
       (n (string-to-number (pop command-line-args-left))))
  (load file nil t t)
  (cl-assert (file-equal-p file (native-comp-unit-file
                                 (subr-native-comp-unit (symbol-function fn)))))
  (funcall fn 10)
  ;; Settle loader allocations before taking either counter.
  (garbage-collect)
  (let* ((start (car (memory-use-counts)))
         (before gcs-done)
         (result (funcall fn n))
         (during (- gcs-done before))
         (allocated (- (car (memory-use-counts)) start)))
    (if (eq fn 'lp-gc-list)
        (progn
          (cl-assert (>= allocated n))
          (cl-assert (= n (length result)))
          (cl-assert (= 1 (car result)))
          (cl-assert (= n (car (last result)))))
      (cl-assert (= result n))
      ;; Include fixed probe overhead, reject per-iteration consing.
      (cl-assert (< allocated 128)))
    (princ (format "%s\t%d\t%d\t%d\t%d\t%s\n" fn n allocated during
                   gc-cons-threshold gc-cons-percentage))))
