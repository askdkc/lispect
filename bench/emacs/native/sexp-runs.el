;;; sexp-runs.el --- Repeated and distinct forms after syntax setup -*- lexical-binding: t; -*-
;; Compare this separately from whole-runtime.el's first scan, which
;; includes mode setup and incremental syntax propertization.
(require 'cl-lib)
(setq native-comp-jit-compilation nil)
(defun lp-sexp-time (name text)
  (with-temp-buffer
    (insert text)
    (goto-char 1)
    (buffer-enable-undo)
    (emacs-lisp-mode)
    (forward-sexp 4000)
    (let ((end (point)) (reps 16))
      (unless (= end (- (point-max) 7)) (error "Unexpected endpoint %d" end))
      (garbage-collect)
      (let ((t0 (current-time)))
        (dotimes (_ reps)
          (goto-char 1)
          (forward-sexp 4000)
          (unless (= (point) end) (error "Inconsistent endpoint")))
        (let ((ms (/ (* 1000.0 (float-time (time-subtract (current-time) t0))) reps)))
          (princ (format "%s\t%.9f\t%d:%s\n" name ms end
                         (secure-hash 'sha256 (current-buffer)))))))))
(lp-sexp-time "repeated" (apply #'concat (make-list 4000 "  (defun price (x) (+ x 75)) ; 日本語\n")))
(lp-sexp-time "distinct" (mapconcat (lambda (i) (format "  (defun price%d (x) (+ x %d)) ; 日本語\n" i i))
                                    (number-sequence 1 4000) ""))
