;;; daily-live.el --- Local command and stream callback timings -*- lexical-binding: t; -*-
;; No input, prompt, response, buffer name or file path is retained.
(require 'cl-lib)
(defvar lp-live--rows nil)
(defvar lp-live--start nil)
(defvar lp-live--callback nil)
(defvar lp-live--count 0)
(defvar lp-live-mode)
(defvar lp-live-redraw nil
  "Request synchronous redisplay in the post-command hook during replay.")
(defun lp-live--record (mode kind start gc)
  (when (< lp-live--count 50000)
    (let ((ms (* 1000.0 (float-time (time-subtract (current-time) start)))))
      (push (list mode kind ms (- gcs-done gc)) lp-live--rows)
      (cl-incf lp-live--count))))
(defun lp-live--pre ()
  (setq lp-live--start
        (list major-mode
              (cond ((eq this-command 'self-insert-command) 'typing)
                    ((memq this-command '(indent-for-tab-command lisp-indent-line
                                         newline-and-indent)) 'indent)
                    ((memq this-command '(next-line previous-line scroll-up-command
                                         scroll-down-command)) 'motion)
                    (t 'other))
              (current-time) gcs-done)))
(defun lp-live--post ()
  (when lp-live--start
    (let ((sample lp-live--start))
      (setq lp-live--start nil)
      (when lp-live-redraw (redisplay t))
      (apply #'lp-live--record sample))))
(defun lp-live--around (original &rest args)
  (let ((mode major-mode) (start (current-time)) (gc gcs-done))
    (unwind-protect (apply original args)
      (lp-live--record mode 'callback start gc))))
(defun lp-live-watch (function)
  "Time one verified synchronous insertion callback in the installed gptel."
  (interactive "aInsertion callback: ")
  (unless lp-live-mode (user-error "Enable lp-live-mode first"))
  (when lp-live--callback (advice-remove lp-live--callback #'lp-live--around))
  (advice-add function :around #'lp-live--around)
  (setq lp-live--callback function))
(define-minor-mode lp-live-mode
  "Collect up to 50000 local command samples. Re-enabling clears old samples."
  :global t
  (if lp-live-mode
      (progn
        (setq lp-live--rows nil lp-live--count 0)
        (add-hook 'pre-command-hook #'lp-live--pre -90)
        (add-hook 'post-command-hook #'lp-live--post 90))
    (remove-hook 'pre-command-hook #'lp-live--pre)
    (remove-hook 'post-command-hook #'lp-live--post)
    (when lp-live--callback (advice-remove lp-live--callback #'lp-live--around))
    (setq lp-live--start nil lp-live--callback nil)))
(defun lp-live-report ()
  "Show per-mode nearest-rank percentiles and GC counts in memory."
  (interactive)
  (with-output-to-temp-buffer "*Daily timings*"
    (princ "mode\tkind\tn\tp50_ms\tp95_ms\tp99_ms\tGCs\n")
    (dolist (group (seq-group-by (lambda (row) (list (car row) (cadr row))) lp-live--rows))
      (let* ((rows (cdr group)) (n (length rows))
             (ms (sort (mapcar #'caddr rows) #'<)))
        (princ (format "%s\t%s\t%d" (caar group) (cadar group) n))
        (dolist (p '(50 95 99))
          (princ (format "\t%.3f" (nth (1- (ceiling (* p n) 100)) ms))))
        (princ (format "\t%d\n" (apply #'+ (mapcar #'cadddr rows))))))))
(provide 'daily-live)
