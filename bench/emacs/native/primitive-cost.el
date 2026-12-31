;;; -*- lexical-binding: t; -*-
;; Run with Emacs -Q --batch -l primitive-cost.el.  This is a diagnostic,
;; separate from the end-to-end timing in compare-arm64.py.  Each primitive
;; traverses the same buffer in one call, without counting in an Elisp loop.
(let ((gc-cons-threshold most-positive-fixnum)
      (inhibit-field-text-motion t)
      (case-fold-search nil))
  (with-temp-buffer
    (dotimes (_ 25000) (insert "TODO 123 alpha beta\n"))
    (let ((search (lambda ()
                    (goto-char (point-min))
                    (unless (= (re-search-forward "TODO [0-9]+" nil t 25000)
                               (- (point-max) 12))
                      (error "Unexpected final match"))))
          (words (lambda ()
                   (goto-char (point-min))
                   (unless (and (forward-word-strictly 100000)
                                (= (point) (1- (point-max))))
                     (error "Unexpected final word")))))
      (funcall search)
      (funcall words)
      (garbage-collect)
      (dotimes (round 12)
        (dolist (fn (if (zerop (% round 2)) (list search words) (list words search)))
          (let ((start (current-time)))
            (dotimes (_ 4) (funcall fn))
            (let ((elapsed (time-subtract (current-time) start)))
              (princ (format "%s %.6f\n" (if (eq fn search) "search_ms" "count_ms")
                             (* 250 (float-time elapsed)))))))))))
