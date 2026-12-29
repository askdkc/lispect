;;; emacs-preload-compare.el --- Reference transcript for a matching GNU build -*- lexical-binding: t; -*-

;; Compare metadata for every selected binding.  Generated struct accessors
;; may wrap the same text at a different column in the two bootstraps.
(let ((selection (pop command-line-args-left))
      (print-escape-newlines t) (print-escape-control-characters t)
      (print-level nil) (print-length nil))
  (with-temp-buffer
    (insert-file-contents selection)
    (while (not (eobp))
      (let* ((name (car (read (current-buffer))))
             (doc (documentation name t)))
        (prin1 (list name (func-arity name) (and (commandp name) t)
                     (let ((spec (interactive-form name)))
                       (if (consp (cadr spec)) '(interactive :computed) spec))
                     (command-modes name)
                     (and doc (replace-regexp-in-string "[ \n]+" " " doc))))
        (terpri))
      (forward-line 1)))
  (garbage-collect)
  (let ((values (list "" "a" "A" "aB" "ab" "  a\n" "日本" "é" "é" "😀" "a\0b"
                      (make-string 200 ?x) (unibyte-string 255 128 0))))
    (dolist (x values)
      (prin1 (list (string-trim x) (string-to-vector x) (string-to-list x)
                   (string-empty-p x) (string-or-null-p x))) (terpri)
      (dolist (y values)
        (prin1 (list (string-prefix-p x y) (string-suffix-p x y)
                     (string-prefix-p x y t) (string-suffix-p x y t)
                     (string-greaterp x y) (string-equal-ignore-case x y)
                     (string-match-p (regexp-quote x) y))) (terpri))))
  (dolist (doc '(nil "" "abc" "a\n\n(fn A)" "test\n\n(fn X &optional Y)"))
    (dolist (part '(nil t usage doc))
      (prin1 (help-split-fundoc doc 'sample part)) (terpri))))

;; Run computed interactive specifications in their actual call context.
;; Record both the result and the command history entry for replay.
(with-temp-buffer
  (insert "one two\n  three\n   four")
  (goto-char 4)
  (set-mark 15)
  (dolist (prefix '(nil (4) 0))
    (let ((current-prefix-arg prefix))
      (prin1 (eval (cadr (interactive-form 'count-words-region)))) (terpri)))
  (let ((command-history nil)
        (inhibit-message t)
        (indent-tabs-mode nil))
    (dolist (current-prefix-arg '(nil 0 1))
      (call-interactively 'indent-tabs-mode t)
      (prin1 (list indent-tabs-mode (car command-history))) (terpri)))
  (goto-char 12)
  (let ((buffer-read-only t))
    (prin1 (condition-case err (call-interactively 'delete-indentation) (error (car err)))) (terpri))
  (let ((command-history nil))
    (call-interactively 'delete-indentation t)
    (prin1 (list (buffer-string) (point) command-history)) (terpri)))

;; Exercise the cconv versions of window walkers in a restored dump.
;; Compare layout and visitation order without printing object addresses.
(save-window-excursion
  (delete-other-windows)
  (let* ((top (selected-window))
         (bottom (split-window-below))
         (layout (window-state-get (frame-root-window) t))
         seen)
    (walk-windows (lambda (w)
                    (garbage-collect)
                    (push (list (eq w top) (eq w bottom) (window-edges w)) seen))
                  'no-minibuffer)
    (delete-window bottom)
    (window-state-put layout (frame-root-window))
    (prin1 (list seen (mapcar #'window-edges (get-buffer-window-list (current-buffer)))))
    (terpri)))
