;;; -*- lexical-binding: t; -*-
;; Run only in a dedicated Emacs -Q process. All edits stay in a new buffer.
(require 'cl-lib)
(require 'replace)
(defconst lp-commands
  '(move-beginning-of-line move-end-of-line back-to-indentation
    delete-horizontal-space delete-space--internal count-words count-lines
    how-many replace-string-in-region))
(defconst lp-work (or (getenv "LISPECT_EDITOR_DIR")
                      (expand-file-name "../../target/emacs/editor/" (file-name-directory load-file-name))))
(defconst lp-artifact (expand-file-name "commands.eln" lp-work))
(defconst lp-seed
  (with-temp-buffer
    (dotimes (i 5000)
      (insert (format "    TODO %04d  日本語と English: review this entry.\n" i)))
    (buffer-string)))
(defvar lp-delays nil)

(defun lp-snapshot (direct)
  (mapcar
   (lambda (s)
     (let ((f (symbol-function s)))
       (unless (and (native-comp-function-p f)
                    (eq direct (file-equal-p lp-artifact
                                  (native-comp-unit-file (subr-native-comp-unit f)))))
         (error "Unexpected implementation for %S" s))
       (cons s f)))
   lp-commands))
(defun lp-install (bindings)
  (dolist (pair bindings) (fset (car pair) (cdr pair))))
(defun lp-elapsed (start)
  (/ (float (car (time-convert (time-subtract (current-time) start) 1000000000))) 1000000))
(defun lp-median (values)
  (nth (/ (length values) 2) (sort (copy-sequence values) #'<)))
(defun lp-pass (task)
  (buffer-disable-undo)
  (erase-buffer)
  (dotimes (_ (if (memq task '(search-100k words-100k)) 20 1)) (insert lp-seed))
  (goto-char (point-min))
  (buffer-enable-undo)
  (set-buffer-modified-p nil)
  (set-window-start (selected-window) (point-min))
  (when (display-graphic-p) (redisplay t))
  (garbage-collect)
  (let* ((start (current-time))
         (value
          (pcase task
            ('navigate
             (dotimes (_ 5000)
               (move-beginning-of-line 1)
               (back-to-indentation)
               (move-end-of-line 1)
               (forward-line 1)))
            ('edit
             (dotimes (_ 5000)
               (back-to-indentation)
               (delete-horizontal-space)
               (forward-line 1)))
            ((or 'search 'search-100k) (how-many "TODO [0-9]+" (point-min) (point-max)))
            ('replace (replace-string-in-region "TODO" "DONE" (point-min) (point-max)))
            ((or 'words 'words-100k) (count-words (point-min) (point-max)))
            ('redisplay
             (dotimes (_ 100)
               (let ((t0 (current-time)))
                 (call-interactively #'back-to-indentation)
                 (call-interactively #'move-end-of-line)
                 (let ((last-command-event ?x)) (self-insert-command 1))
                 (undo-boundary)
                 (redisplay t)
                 (push (lp-elapsed t0) lp-delays))
               (forward-line 1)))))
         (elapsed (lp-elapsed start)))
    (list elapsed value (point) (point-min) (point-max) (buffer-string))))
(defun lp-benchmark ()
  (let* ((standard (lp-snapshot nil))
         (direct (progn (load lp-artifact nil t t) (lp-snapshot t)))
         (rows nil) (normal-delays nil) (direct-delays nil)
         (test-buffer (generate-new-buffer "*Lispect editor benchmark*")))
    (unwind-protect
        (progn
          (switch-to-buffer test-buffer)
          (fundamental-mode)
          (setq-local truncate-lines t)
          (dolist (task (append '(navigate edit search replace words search-100k words-100k)
                                (and (display-graphic-p) '(redisplay))))
            (let (expected normal optimized)
              (dotimes (round 11)
                (dolist (fast (if (zerop (% round 2)) '(nil t) '(t nil)))
                  (lp-install (if fast direct standard))
                  (let* ((lp-delays nil) (run (lp-pass task)))
                    (when (and expected (not (equal (cdr run) expected)))
                      (error "Different buffer, position or return value: %S" task))
                    (setq expected (cdr run))
                    (when (>= round 2)
                      (if fast
                          (progn (push (car run) optimized)
                                 (setq direct-delays (append lp-delays direct-delays)))
                        (push (car run) normal)
                        (setq normal-delays (append lp-delays normal-delays)))))))
              (push (format "%s\t%s\t%.6f\t%.6f\t%S\t%S\n"
                            (or window-system 'batch) task (lp-median normal)
                            (lp-median optimized) (nreverse normal) (nreverse optimized)) rows))))
      (lp-install standard)
      (kill-buffer test-buffer))
    (when normal-delays
      (with-temp-file (expand-file-name "latency.tsv" lp-work)
        (insert "engine\tcount\tp50-ms\tp95-ms\tp99-ms\tmax-ms\n")
        (dolist (row (list (cons 'standard normal-delays) (cons 'lispect direct-delays)))
          (let* ((v (sort (cdr row) #'<)) (n (length v)))
            (insert (format "%s\t%d\t%.6f\t%.6f\t%.6f\t%.6f\n" (car row) n
                            (nth (1- (/ n 2)) v) (nth (1- (/ (* n 95) 100)) v)
                            (nth (1- (/ (* n 99) 100)) v) (car (last v))))))))
    (with-temp-file (expand-file-name (if (display-graphic-p) "gui.tsv" "batch.tsv") lp-work)
      (insert "display\ttask\tstandard-ms\tlispect-ms\tstandard-samples\tlispect-samples\n")
      (dolist (row (nreverse rows)) (insert row)))))
(if noninteractive
    (lp-benchmark)
  (add-hook 'emacs-startup-hook
            (lambda ()
              (condition-case err
                  (progn (lp-benchmark) (kill-emacs 0))
                (error (with-temp-file (expand-file-name "gui-error.log" lp-work)
                         (insert (format "%S" err)))
                       (kill-emacs 1))))))
