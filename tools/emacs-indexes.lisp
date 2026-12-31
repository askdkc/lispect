; Build loaddefs before the customization and package indexes. The latter
; two can run together once the autoload declarations are complete.
(defun eb-subtrees ((base str) (dir str) (out node)) unit
  (unless (or (= dir "./obsolete") (= dir "./term"))
    (put out dir)
    (each (eb-tree (eb-path base dir)) (lambda ((entry node)) unit
      (let ((name (eb-path dir (tag entry))))
        (when (and (not (eb-hidden (tag entry))) (eb-dir (eb-path base name)))
          (eb-subtrees base name out)))))))
(defun eb-indexes ((env node)) unit
  (eb-log "Generating autoloads and package indexes")
  (eb-env "LISPECT_SOURCE_TREE" (eb-val env "work"))
  (eb-cd (eb-val env "lisp"))
  (let* ((dirs (node "")) (jobs (node ""))
         (loads (eb-gen-load env "-l ../generators/loaddefs-gen.elc -f loaddefs-generate--emacs-batch"))
         (custom (eb-gen-load env "-L ../generators -l macroexp.elc -l cus-dep.elc")) (finder (eb-gen-load env "-L ../generators -l finder.elc")))
    (eb-subtrees (eb-val env "lisp") "." dirs)
    (eb-all loads (eb-sorted dirs))
    (eb-logged loads (eb-in env "logs" "autoloads"))
    (eb-eval custom "(setq generated-custom-dependencies-file \"./cus-load.el\")")
    (eb-all custom (eb-words "-f custom-make-dependencies"))
    (eb-eval finder "(setq generated-finder-keywords-file \"./finder-inf.el\")")
    (eb-all finder (eb-words "-f finder-compile-keywords-make-dist"))
    (each (eb-sorted dirs) (lambda ((dir node)) unit
      (put custom (tag dir))
      (unless (begins (tag dir) "./leim") (put finder (tag dir)))))
    (eb-enqueue env jobs "custom" custom) (eb-enqueue env jobs "finder" finder)
    (eb-batch env jobs))
  (eb-cd (eb-val env "root")))
(defun eb-input-flags ((env node) (all node)) node
  (let* ((prefix0 (cat (eb-val env "work") "/")) (flags (name-table 4096)))
    (each (eb-words "sources tables generated") (lambda ((group node)) unit
      (each (eb-rows (eb-in env "logs" (cat (tag group) ".inventory"))) (lambda ((line0 node)) unit
        (let* ((s (tag line0)) (to (eb-tail s 2)) (name (eb-tail to (bytes prefix0))))
          (require (and (or (begins s "S ") (begins s "B ")) (begins to prefix0)
                        (found (named-lookup all name)) (not (found (named-lookup flags name))))
                   (cat "Unexpected Elisp inventory record: " s))
          (name-insert flags (one name (node (slice s 0 1)))))))))
    flags))
(defun eb-finish-inputs ((env node)) unit
  (let* ((names (eb-rows (eb-in env "work" "elisp.txt"))) (all (eb-indexed names))
         (jobs (node "")) (compiled (node "")))
    (each (eb-rows (eb-in env "ports" "generated")) (lambda ((file node)) unit
      (let* ((name (tag file)) (path (eb-in env "work" name)) (keep (eb-project-file env name)))
        (require (eb-file path) (cat "Missing generated file: " path))
        (unless (eb-file (eb-in env "ports" (cat3 "tables/" (eb-cut (eb-base name) 3) ".lisp")))
          (eb-file-job jobs path path keep)))))
    (eb-file-batches env jobs "generated" true)
    (let ((flags (eb-input-flags env all)))
      (each names (lambda ((x node)) unit
        (let* ((name (tag x)) (row (named-lookup flags name)))
          (require (found row) (cat "Missing Elisp input " name))
          (when (and (begins name "lisp/") (= (get row 0) "B"))
            (put compiled (eb-tail name 5)))))))
    (require (and (found (named-lookup all "lisp/loadup.el")) (> (size compiled) 0))
             "Incomplete loader inputs")
    (eb-save (eb-in env "work" "bytecode.txt") (eb-text compiled))
    (eb-log (cat4 "Elisp modules: " (decimal (size names)) ", byte compiler inputs: " (decimal (size compiled))))))
