; Read slot order for the isolated Genesis probe, before stage 4 has
; produced output/defstructs.lisp-expr. No target file is replaced.
(let* ((src (read-file (arg 0))) (start (cc-find src "(sb-xc:defstruct (package" 0))
       (p (one (decimal start) (node "common-lisp"))) (form (read-one src p 0))
       (names (node "slots")))
  (require (= (head (at form 1)) "package") "missing package structure")
  (fold (i 2 (size form)) (k 0)
    (let ((slot (at form i)))
      (when (group? slot) (put names (head slot)))) k)
  (print (cat3 "(" (join names " ") ")")))
