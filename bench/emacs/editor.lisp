; Append to the hosted compiler definitions without their final CLI call.
; Copy verbatim defuns so the editor benchmark can replace only commands
; under test, leaving the rest of the preloaded Emacs image intact.
(defun editor-source ((name str) (functions str)) unit
  (let ((names (read-all functions)) (seen (node "")))
    (each (em-forms (read-file (cat4 (arg 0) "/lisp/" name ".el")))
      (lambda ((entry node)) unit
        (let ((x (at entry 0)))
          (when (and (= (head x) "defun") (found (lookup names (get x 1))))
            (put seen (get x 1)) (print (tag entry))))))
    (each names (lambda ((n node)) unit (require (found (lookup seen (tag n))) (tag n))))))
(print ";;; -*- lexical-binding: t; -*-")
(editor-source "simple" "move-beginning-of-line move-end-of-line back-to-indentation delete-horizontal-space delete-space--internal count-words count-lines")
(editor-source "replace" "how-many")
(editor-source "subr" "replace-string-in-region")
