;;; closure-call.el --- Measure a captured call with a fixed caller -*- lexical-binding: t; -*-
(require 'bytecomp)
(let* ((iterations 100000)
       (fn (apply-partially #'+ 40))
       ;; Keep the caller identical across builds. Time only calls to
       ;; the already-created closure, not macro expansion or ELN loading.
       (caller (byte-compile
                '(lambda (f n)
                   (let ((i 0) result)
                     (while (< i n) (setq result (funcall f 2) i (1+ i)))
                     result))))
       (gc-cons-threshold 100000000))
  (funcall caller fn 1000)
  (dotimes (_ 7)
    (garbage-collect)
    (let* ((start (current-time)) (gc gcs-done)
           (before (car (memory-use-counts)))
           (result (funcall caller fn iterations))
           (count (- (car (memory-use-counts)) before))
           (elapsed (float-time (time-since start))))
      (unless (= result 42) (error "Incorrect closure result"))
      (princ (format "%d\t%.9f\t%d\t%d\n" iterations elapsed count (- gcs-done gc))))))
