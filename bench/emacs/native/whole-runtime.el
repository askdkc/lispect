;;; whole-runtime.el --- In-process Emacs workloads -*- lexical-binding: t; -*-
;; Keep the compiler and fixture generation outside the timed regions.
;; One independent process per trial. Timed operations include normal GC.
(require 'cl-lib)
(require 'bytecomp)
(setq native-comp-jit-compilation nil)
(defvar lp-source (apply #'concat (make-list 4000 "  (defun price (x) (+ x 75)) ; 日本語\n")))
(defvar lp-data (apply #'concat (make-list 6000 "key=754  word=alpha  tag=sample\n")))
(defvar lp-input (vconcat (cl-loop for i below 40000 collect (mod (* i 7919) 40009))))
(defvar lp-json (concat "[" (mapconcat (lambda (_) "{\"name\":\"東京\",\"qty\":15}") (make-list 4000 1) ",") "]"))
(defun lp-run (key function)
  (garbage-collect)
  (let* ((start (current-time)) (value (funcall function))
         (ms (* 1000.0 (float-time (time-subtract (current-time) start)))))
    (princ (format "%s\t%.6f\t%S\n" key ms value))))
(defun lp-buffer-run (key text function)
  (with-temp-buffer
    (insert text)
    (goto-char 1)
    (buffer-enable-undo)
    (lp-run key function)
    (princ (format "check\t%s\t%s:%d\n" key (secure-hash 'sha256 (current-buffer)) (point)))))

(lp-buffer-run "navigate" lp-source
  (lambda ()
    (dotimes (_ 4000)
      (back-to-indentation) (end-of-line) (forward-line 1))
    (point)))
(lp-buffer-run "edit" lp-source
  (lambda ()
    (dotimes (_ 3000)
      (forward-char 2) (delete-char 1) (insert "[編集]") (undo-boundary)
      (forward-line 1))
    (buffer-size)))
(lp-buffer-run "regexp" lp-data
  (lambda ()
    (let ((n 0) (case-fold-search nil))
      (while (re-search-forward "key=\\([0-9]+\\) +word=\\([[:alpha:]]+\\)" nil t)
        (setq n (+ n (- (match-end 2) (match-beginning 2)))))
      n)))
(lp-buffer-run "replace" lp-data
  (lambda ()
    (while (search-forward "sample" nil t) (replace-match "changed" t t))
    (buffer-size)))
(lp-buffer-run "parse" lp-source
  (lambda ()
    (emacs-lisp-mode)
    (forward-sexp 4000)
    (point)))
(lp-buffer-run "read" lp-source
  (lambda ()
    (let ((total 0))
      (dotimes (_ 4000)
        (setq total (+ total (nth 2 (nth 3 (read (current-buffer)))))))
      total)))
(lp-run "utf8"
  (lambda ()
    (dotimes (_ 15)
      (unless (equal lp-source (decode-coding-string (encode-coding-string lp-source 'utf-8) 'utf-8))
        (error "UTF-8 round trip")))
    (length lp-source)))
(lp-run "bytecode"
  (byte-compile (lambda ()
                  (let ((sum 0))
                    (dotimes (i 300000) (setq sum (+ sum (logand (* i 17) 1023)))) sum))))
(lp-run "hash"
  (byte-compile (lambda ()
                  (let ((h (make-hash-table :test 'eql)) (sum 0))
                    (dotimes (i 40000) (puthash (aref lp-input i) i h))
                    (dotimes (i 40000) (setq sum (+ sum (gethash (aref lp-input i) h)))) sum))))
(lp-run "sort"
  (lambda () (let ((v (sort (copy-sequence lp-input) #'<)))
               (secure-hash 'sha256 (prin1-to-string v)))))
(lp-run "json"
  (lambda () (let ((data (json-parse-string lp-json)))
               (list (length data) (gethash "qty" (aref data 3999))))))
(lp-run "gc"
  (lambda () (let ((live (make-list 300000 'entry)))
               (garbage-collect) (length live))))
(lp-run "keyboard"
  (lambda ()
    (with-temp-buffer
      (switch-to-buffer (current-buffer))
      (buffer-disable-undo)
      (execute-kbd-macro "abcd" 750)
      (buffer-size))))
