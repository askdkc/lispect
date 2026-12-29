; Join expanded bootstrap definitions to the bytecode census in site-load
; order. Preserve each parsed form verbatim and reject duplicate selections.
(defun em-select-preloads ((source str) (selection str)) str
  (let* ((forms (em-forms source)) (index (name-table (size forms)))
         (seen (name-table (size forms))) (out (node "")))
    (each forms (lambda ((entry node)) unit
      (let ((x (at entry 0)))
        (require (and (= (head x) "defun") (>= (size x) 4)) "expected expanded defun")
        (let ((name (get x 1)))
          (require (not (found (named-lookup index name))) "duplicate expanded definition")
          (name-insert index (one name (node (tag entry))))))))
    (each (em-forms selection) (lambda ((entry node)) unit
      (let* ((row (at entry 0)) (name (head row)) (def (named-lookup index name)))
        (require (and (= (size row) 3) (found def)) "missing preload definition")
        (require (not (found (named-lookup seen name))) "duplicate preload definition")
        (name-insert seen (node name))
        (put out (get def 0)))))
    (require (> (size out) 0) "no preloaded functions selected")
    (join out "\n")))
