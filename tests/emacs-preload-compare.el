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
                     (interactive-form name) (command-modes name)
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
