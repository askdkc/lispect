; Bootstrap directly from the linked executable and ldefs-boot. All
; later generators and the Elisp capture use the complete table set.
; A generator dump has no Unicode data, so it must never be mistaken
; for the byte compiler's bootstrap after generation has finished.
(defun eb-editor-env ((env node)) unit
  (eb-env "EMACSDATA" (eb-in env "work" "etc"))
  (eb-env "EMACSDOC" (eb-in env "work" "etc"))
  (eb-env "EMACSPATH" (eb-val env "bin")))
; A replacement temacs must bootstrap from source. Otherwise loadup and
; the first compiler jobs can import stale bytecode that capture removes
; before replay (for example a subr-x.elc documentation reference).
(defun eb-clear-bootstrap-bytecode ((work str)) unit
  (when (eb-file (eb-path work "bytecode.txt"))
    (each (eb-unique-paths work "bytecode.txt") (lambda ((file node)) unit
      (let ((name (tag file)))
        (require (dialect-suffix name ".el") "Invalid bootstrap source")
        (eb-unlink (eb-path work (cat3 "lisp/" name "c"))))))))
; The first dump has already loaded the macro expander. Use it to
; compile the expander for the much larger Unicode-aware dump. Embed
; documentation so the dump cannot reference the temporary .elc files.
; The normal four-stage compiler build and replay still run afterwards.
(defun eb-seed-compiler ((env node) (files node)) unit
  (let ((cmd (eb-loader env)))
    (eb-all cmd (eb-words "-l bytecomp"))
    (eb-eval cmd "(setq byte-compile-dynamic-docstrings nil byte-compile-dynamic nil)")
    (eb-all cmd (eb-words "-f batch-byte-compile"))
    (each (eb-words "macroexp pcase cconv") (lambda ((name node)) unit
      (let ((src (eb-in env "lisp" (cat3 "emacs-lisp/" (tag name) ".el"))))
        (put cmd src) (put files (cat src "c")))))
    (eb-logged cmd (eb-in env "logs" "seed-compiler"))
    (each files (lambda ((file node)) unit
      (require (eb-file (tag file)) (cat "Missing bootstrap input " (tag file)))))))
(defun eb-bootstrap ((env node)) unit
  (let* ((program (eb-in env "bin" "temacs")) (boot (eb-in env "bin" "bootstrap-emacs"))
         (dump (cat boot ".pdmp")) (image (eb-sha program))
         (unicode (eb-in env "work" "lisp/international/charprop.el"))
         (loads (eb-in env "work" "lisp/loaddefs.el"))
         (complete (and (eb-file unicode) (eb-file loads))) (seed (node ""))
         (key (if complete
                (eb-hash (cat4 "compiler-bootstrap-2" image (eb-sha unicode) (eb-sha loads))) image)))
    (eb-editor-env env)
    ; Pass the digest verified here directly to the byte compiler.
    (eb-set env "boot-digest" (eb-verified-hash dump key))
    (unless (and (eb-flag env "boot-digest") (eb-check boot image))
      (eb-log "Bootstrapping the source-built editor")
      (eb-clear-bootstrap-bytecode (eb-val env "work"))
      (when (and complete (eb-flag env "generator-dump")
                 (eb-check dump (eb-val env "generator-dump")) (eb-check boot image))
        (eb-seed-compiler env seed))
      (eb-op "unset-environment" "EMACSLOADPATH")
      (eb-mkdir (eb-in env "work" "native-lisp"))
      (unless (eb-check boot image) (eb-unlink boot) (eb-binary program boot))
      (eb-unlink dump)
      (eb-cd (eb-val env "bin"))
      (let ((cmd (eb-cmd program (eb-words "-batch -l loadup --temacs=pbootstrap --bin-dest"))))
        (put cmd (cat (eb-val env "bin") "/")) (put cmd "--eln-dest")
        (put cmd (cat (eb-val env "work") "/"))
        (eb-logged cmd (eb-in env "logs" "bootstrap")))
      (each seed (lambda ((path node)) unit (eb-unlink (tag path))))
      (eb-set env "boot-digest" (eb-sha dump))
      (eb-save (cat dump ".id") (eb-pair key (eb-val env "boot-digest")))
      (eb-cd (eb-val env "root")))
    (unless complete (eb-set env "generator-dump" (eb-val env "boot-digest")))
    (eb-set env "boot" boot)
    (eb-set env "lisp" (eb-in env "work" "lisp"))
    (eb-env "EMACSLOADPATH" (eb-val env "lisp"))))
(defun eb-emacs ((env node)) node (two (eb-val env "boot") (node "-Q") (node "--batch")))
(defun eb-eval ((cmd node) (expr str)) unit (put cmd "--eval") (put cmd expr))
(defun eb-loader ((env node)) node
  (let ((cmd (eb-emacs env)))
    ; Limit GC churn in short-lived workers, with a shared budget even
    ; when --jobs is large. This never changes the user's startup image.
    (eb-eval cmd (cat3 "(setq native-comp-jit-compilation nil max-lisp-eval-depth 4200 org--inhibit-version-check t gc-cons-threshold "
                       (decimal (dt-min 48000000 (/ 288000000 (eb-level env)))) ")"))
    cmd))
