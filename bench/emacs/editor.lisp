; Preserve the definitions and their original file order for the editor ELN.
(defun editor-source ((dir str) (name str) (functions str) (out node)) unit
  (let ((names (read-all functions)) (seen (node "")))
    (each (em-forms (read-file (cat4 dir "/lisp/" name ".el")))
      (lambda ((entry node)) unit
        (let ((x (at entry 0)))
          (when (and (= (head x) "defun") (found (lookup names (get x 1))))
            (require (not (found (lookup seen (get x 1)))) "duplicate editor command")
            (put seen (get x 1)) (put out (tag entry))))))
    (each names (lambda ((n node)) unit (require (found (lookup seen (tag n))) (tag n))))))

(defun em-editor-program ((dir str)) str
  (let ((out (node "")))
    (put out ";;; -*- lexical-binding: t; -*-")
    (editor-source dir "simple" "move-beginning-of-line move-end-of-line back-to-indentation delete-horizontal-space delete-space--internal count-words count-lines" out)
    (editor-source dir "replace" "how-many" out)
    (editor-source dir "subr" "replace-string-in-region" out)
    (cat (join out "\n") "\n")))
