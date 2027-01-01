;;; interpreted.el --- Ordinary source loops, no compilation -*- lexical-binding: t; -*-
(setq native-comp-jit-compilation nil)
(require 'cl-lib)

(defun lp-source-dotimes (n)
  (let ((sum 0))
    (dotimes (i n) (setq sum (+ sum (logand (* i 17) 1023))))
    sum))

(defun lp-source-while (n)
  (let ((i 0) (sum 0))
    (while (< i n)
      (setq sum (+ sum (logand (* i 17) 1023)))
      (setq i (1+ i)))
    sum))

(defun lp-source-collect (n)
  (cl-loop for i below n collect (mod (* i 7919) 40009)))

(defun lp-source-time (function n)
  (let ((fn (symbol-function function)))
    (when (or (byte-code-function-p fn) (subrp fn))
      (error "%S must remain interpreted" function)))
  (funcall function 4)
  (garbage-collect)
  ;; Record both GC counts and the elapsed time, including any automatic
  ;; collection in the call. Hashing the live output is outside the timer.
  (let* ((gcs gcs-done)
         (conses (car (memory-use-counts)))
         (start (current-time))
         (value (funcall function n))
         (us (round (* 1e6 (float-time (time-subtract (current-time) start)))))
         (delta (- gcs-done gcs))
         (cells (- (car (memory-use-counts)) conses))
         (print-length nil)
         (print-level nil)
         (digest (secure-hash 'sha256 (prin1-to-string value))))
    (princ (format "%s\t%d\t%d\t%d\t%d\t%s\n" function n us cells delta digest))))

(lp-source-time 'lp-source-dotimes 300000)
(lp-source-time 'lp-source-while 300000)
(lp-source-time 'lp-source-collect 40000)
