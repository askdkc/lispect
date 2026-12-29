; Join the bootstrap reader's expanded definitions to the bytecode
; census in site-load order. Preserve each parsed form verbatim.
(let ((defs (node "")) (seen (node "")))
  (each (em-forms (read-file (cat (arg 0) "/functions.el")))
    (lambda ((entry node)) unit
      (let ((x (at entry 0)))
        (require (and (= (head x) "defun") (>= (size x) 4)) "expected expanded defun")
        (push! defs (one (get x 1) (node (tag entry)))))))
  (let ((index (name-index defs)))
    (each (em-forms (read-file (cat (arg 0) "/selected.sexp")))
      (lambda ((entry node)) unit
        (let* ((row (at entry 0)) (name (head row)) (def (named-lookup index name)))
          (require (and (= (size row) 3) (found def)) "missing preload definition")
          (require (not (found (lookup seen name))) "duplicate preload definition")
          (put seen name)
          (print (get def 0))))))
  (require (> (size seen) 0) "no preloaded functions selected"))
