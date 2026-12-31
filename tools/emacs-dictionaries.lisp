; Data producers are ordinary libraries from the checkout. Run them
; in the private editor. No Makefile, shell substitutions or source
; directory writes are involved.
(defun eb-enqueue ((env node) (tasks node) (name str) (cmd node)) unit
  (push! tasks (one (eb-in env "logs" name) cmd)))
(defun eb-batch ((env node) (tasks node)) unit
  (eb-pool (eb-level env) tasks (lambda ((t0 node)) node (at t0 0))
           (lambda ((t0 node)) unit (progn0))))
(defun eb-gen-load ((env node) (args str)) node
  (let ((c (eb-loader env)))
    (eb-eval c "(setq lisp-directory (expand-file-name \"lisp/\" (getenv \"LISPECT_SOURCE_TREE\")) source-directory (file-name-as-directory (getenv \"LISPECT_SOURCE_TREE\")) data-directory (expand-file-name \"etc/\" (getenv \"LISPECT_SOURCE_TREE\")) gc-cons-threshold 48000000)")
    (eb-all c (eb-words args)) c))
(defun eb-build-generators ((env node)) unit
  (let ((dir (eb-in env "work" "generators")) (cmd (eb-gen-load env "-f batch-byte-compile")))
    (eb-mkdir dir)
    (each (eb-words "international/titdic-cnv.el international/ja-dic-cnv.el emacs-lisp/loaddefs-gen.el
                     emacs-lisp/macroexp.el cus-dep.el finder.el")
      (lambda ((name node)) unit
        (let ((dest (eb-path dir (eb-base (tag name)))))
          (eb-sync (eb-in env "lisp" (tag name)) dest)
          (unless (eb-file (cat dest "c")) (put cmd dest)))))
    (when (> (size cmd) 8) (eb-logged cmd (eb-in env "logs" "generator-compile")))))
(defun eb-grammar ((env node) (jobs node) (kind str) (from str) (to str)) unit
  (let ((cmd (eb-gen-load env "")) (dest (eb-in env "lisp" (cat "cedet/" to))))
    (unless (eb-file dest)
      (eb-mkdir (eb-parent dest))
      (eb-eval cmd "(setq load-prefer-newer t)")
      (put cmd "-l") (put cmd (cat3 "semantic/" kind "/grammar"))
      (put cmd "-f") (put cmd (cat kind "-batch-make-parser"))
      (put cmd "-o") (put cmd dest)
      (put cmd (eb-in env "source" (cat "admin/grammars/" from)))
      (eb-enqueue env jobs (cat "grammar-" from) cmd))))
(defun eb-dictionary ((env node) (jobs node) (name str) (args str) (sources str)) unit
  (let ((cmd (eb-gen-load env "-L generators")))
    (eb-all cmd (eb-words args))
    (each (eb-words sources) (lambda ((f node)) unit (put cmd (eb-in env "source" (cat "leim/" (tag f))))))
    (eb-enqueue env jobs name cmd)))
(defun eb-leim-ext ((text str)) str
  (let ((out (node "")))
    (each (split-lines text) (lambda ((line0 node)) unit
      (let* ((s (tag line0)) (n (fold (i 0 (bytes s)) (k 0)
                               (if (and (= i k) (= (byte-at s i) 59)) (+ k 1) k))))
        (cond ((and (= n 0) (> (bytes s) 0)) (put out s))
              ((and (> n 0) (begins (eb-tail s n) "inc ")) (put out (cat (slice s 0 n) (eb-tail s (+ n 3)))))
              (else (progn0))))))
    (eb-text out)))
(defun eb-dictionaries ((env node)) unit
  (eb-log "Generating input methods and grammars")
  (eb-env "LISPECT_SOURCE_TREE" (eb-val env "work"))
  (eb-cd (eb-val env "work"))
  (eb-build-generators env)
  (eb-mkdir (eb-in env "lisp" "leim/ja-dic"))
  (eb-mkdir (eb-in env "lisp" "leim/quail"))
  (let ((jobs (node "")))
    (unless (eb-file (eb-in env "lisp" "leim/ja-dic/ja-dic.el"))
      (eb-dictionary env jobs "skk" "-l ja-dic-cnv -f batch-skkdic-convert -dir lisp/leim/ja-dic --no-reduction"
                     "SKK-DIC/SKK-JISYO.L"))
    (eb-dictionary env jobs "tit" "-l titdic-cnv -f batch-tit-dic-convert -dir lisp/leim/quail" "CXTERM-DIC")
    (eb-dictionary env jobs "misc" "-l titdic-cnv -f batch-tit-miscdic-convert -dir lisp/leim/quail"
                   "MISC-DIC/cangjie-table.b5 MISC-DIC/cangjie-table.cns MISC-DIC/pinyin.map
                    MISC-DIC/ziranma.cin MISC-DIC/CTLau.html MISC-DIC/CTLau-b5.html")
    (let ((cmd (eb-gen-load env "-L generators -l titdic-cnv -f tit-pinyin-convert")))
      (put cmd (eb-in env "source" "leim/MISC-DIC/pinyin.map"))
      (put cmd (eb-in env "lisp" "language/pinyin.el"))
      (eb-enqueue env jobs "pinyin" cmd))
    (eb-grammar env jobs "bovine" "c.by" "semantic/bovine/c-by.el")
    (eb-grammar env jobs "bovine" "make.by" "semantic/bovine/make-by.el")
    (eb-grammar env jobs "bovine" "scheme.by" "semantic/bovine/scm-by.el")
    (eb-grammar env jobs "wisent" "grammar.wy" "semantic/grammar-wy.el")
    (eb-grammar env jobs "wisent" "java-tags.wy" "semantic/wisent/javat-wy.el")
    (eb-grammar env jobs "wisent" "js.wy" "semantic/wisent/js-wy.el")
    (eb-grammar env jobs "wisent" "python.wy" "semantic/wisent/python-wy.el")
    (eb-grammar env jobs "wisent" "srecode-template.wy" "srecode/srt-wy.el")
    (eb-batch env jobs))
  (let ((path (eb-in env "lisp" "leim/leim-list.el")) (cmd (eb-gen-load env "-l international/quail")))
    (eb-unlink path)
    (eb-eval cmd "(update-leim-list-file (expand-file-name \"lisp/leim\"))")
    (eb-logged cmd (eb-in env "logs" "leim-list"))
    (eb-save path (cat (read-file path) (eb-leim-ext (read-file (eb-in env "source" "leim/leim-ext.el"))))))
  (eb-cd (eb-val env "root")))
