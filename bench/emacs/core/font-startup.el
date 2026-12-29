;;; font-startup.el --- Exercise graphical startup font queries -*- lexical-binding: t; -*-

;; Run in a fresh GUI process, before the first startup redisplay.
(condition-case err
    (progn
      (unless (display-graphic-p) (error "Graphical frame required"))
      (require 'org-agenda)
      (let (results)
        (dotimes (i 4)
          (when (> i 0)
            (set-face-attribute 'default nil :height (+ 120 i))
            (clear-face-cache t))
          (let ((use-default-font-for-symbols (zerop (% i 2))))
            (dolist (char '(?A #x2504 #x2190 #x2500 #x2026 #x2026 ?日 #x1f600 #x10ffff))
              (let ((displayable (char-displayable-p char))
                    (glyph (internal-char-font nil char)))
                ;; Without a glyph, char-displayable-p may fall back to
                ;; the terminal coding system even on a graphical frame.
                (unless (if glyph displayable (/= char ?A))
                  (error "Inconsistent displayability for U+%04X" char))
                (push (list char (and displayable t)
                            (and glyph (font-get (car glyph) :family))
                            (cdr glyph)) results))))
          ;; Position queries still need the face of the displayed text.
          (with-temp-buffer
            (save-window-excursion
              (set-window-buffer (selected-window) (current-buffer))
              (insert (propertize "A日" 'face 'bold))
              (dolist (pos '(1 2))
                (let ((glyph (internal-char-font pos)))
                  (push (list pos (and glyph (font-get (car glyph) :family))
                              (cdr glyph)) results)))))
          (garbage-collect))
        (with-temp-file (getenv "LP_CORE_RESULT")
          (prin1 (nreverse results) (current-buffer))))
      (kill-emacs 0))
  (error (princ (format "Font startup check failed: %S\n" err)
                #'external-debugging-output)
         (kill-emacs 1)))
