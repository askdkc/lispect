;;; Check compiled word counting against single strict motions. -*- lexical-binding: t; -*-
(require 'cl-lib)

;; Keep this reference interpreted, including when the preload itself
;; already uses the native counter.
(defun lispect-test-strict-count (lo hi)
  (let ((inhibit-field-text-motion t) (n 0))
    (save-excursion
      (save-restriction
        (narrow-to-region lo hi)
        (goto-char (point-min))
        (while (forward-word-strictly 1) (setq n (1+ n)))))
    n))

(let ((path (getenv "LISPECT_EDITOR_ELN")))
  (when path
    (load path nil t t)
    (cl-assert (file-equal-p path (native-comp-unit-file
                                 (subr-native-comp-unit (symbol-function 'count-words)))))))

(let ((cases 0))
  (cl-labels
      ((check (label &optional start end)
         (let* ((lo (or start (point-min))) (hi (or end (point-max)))
                (state (lambda () (list (point) (point-min) (point-max)
                                        (buffer-modified-tick) (match-data t))))
                (expected (lispect-test-strict-count lo hi))
                (before (funcall state))
                (actual (count-words lo hi)))
           (unless (and (= expected actual) (equal before (funcall state)))
             (error "Word count mismatch %S: expected %S, got %S" label expected actual))
           (cl-incf cases)))
       (fill (text n)
         (dotimes (_ n) (insert text))
         (goto-char (point-min))))
    ;; The prefix ends just after the 32nd word. Include both size
    ;; limits, words at either edge, a narrowed region and a real gap.
    (dolist (n '(4095 4096 4097 1048575 1048576 1048577))
      (with-temp-buffer
        (fill " a" 32)
        (goto-char (point-max))
        (insert " " (make-string (- n 3) ?x) " 7")
        (goto-char (+ 100 (/ n 2)))
        (insert "a") (delete-char -1)
        (check n)))
    (with-temp-buffer
      (fill "x-7_foo +hello!\t 42\n" 600)
      (let ((table (copy-syntax-table)))
        (set-syntax-table table)
        (modify-syntax-entry ?- "w")
        (modify-syntax-entry ?+ "w")
        (modify-syntax-entry ?x ".")
        (modify-syntax-entry ?_ "w")
        (check 'changes)
        (let ((char-script-table (copy-sequence char-script-table)))
          (aset char-script-table ?e 'test-script)
          (check 'scripts))
        (let ((word-separating-categories '((nil . nil)))) (check 'categories))
        (let ((word-separating-categories nil)) (check 'no-categories))
        (let ((word-move-empty-char-table (make-char-table nil)))
          (aset word-move-empty-char-table ?h (lambda (p end) (min end (+ 10 p))))
          (check 'boundary-callback))
        (let ((words-include-escapes t))
          (modify-syntax-entry ?+ "\\\\")
          (check 'escapes))
        (let ((parse-sexp-lookup-properties t))
          (put-text-property 701 2200 'syntax-table (string-to-syntax "."))
          (check 'properties))
        (narrow-to-region 17 (- (point-max) 9))
        (goto-char 21)
        (check 'markers (copy-marker 29) (copy-marker (- (point-max) 3)))))
    ;; Move the gap before, inside and after a narrowed scan, including
    ;; the boundary between the 32nd word and the counted suffix.
    (with-temp-buffer
      (insert "日本語" (apply #'concat (make-list 2400 " ab0_cd5 ")) "後")
      (dolist (p '(2 100 163 164 165 4000 4001 4002 4003 4004 20000))
        (goto-char p)
        (insert "x") (delete-char -1)
        (check (list 'gap p) 4 18000))
      (let ((other (clone-indirect-buffer nil nil)))
        (unwind-protect
            (with-current-buffer other (check 'indirect 4 18000))
          (kill-buffer other))))
    ;; Include the edge bits of each 64-bit mask and embedded NUL.
    (with-temp-buffer
      (let ((table (copy-syntax-table)))
        (set-syntax-table table)
        (dolist (c '(0 31 63 64 95 126 127))
          (modify-syntax-entry c "w"))
        (let ((char-script-table (make-char-table nil 'latin)))
          (fill (concat "ab cd " (string 0 31 63 64 95 126 127) " ") 600)
          (check 'masks))))
    (dolist (s '("a b\0c 1\n" "aaaaaa " "猫。two かな alpha\n" "a😀b 9 " "!!\n"))
      (with-temp-buffer (fill s 1800) (check s)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (fill "one 234 @five! zero\n" 650)
      (check 'ascii)
      (goto-char (- (point-max) 130))
      (dotimes (i 128) (insert (unibyte-string (+ 128 i))))
      (check 'high-byte))
    (with-temp-buffer
      (fill "one two three four " 500)
      (let ((gc-cons-threshold 10000)) (garbage-collect) (check 'gc))
      (cl-letf (((symbol-function 'forward-word-strictly)
                 (lambda (n) (cl-assert (= n 1)) (forward-word 2))))
        (check 'redefinition))))
  (princ (format "%d strict word-count cases passed\n" cases)))
