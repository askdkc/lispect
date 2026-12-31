; Install from an isolated sibling of the destination so that the
; exclusive rename is atomic even when --work lives on another volume.
(defun er-clean-env () unit
  (each (eb-words "EMACSLOADPATH EMACSPATH EMACSDATA EMACSDOC LISPECT_TREE LISPECT_SOURCE_TREE
                   LISPECT_SITES LISPECT_REPLAY LISPECT_INITIALIZERS LISPECT_PRELOAD_RANGES
                   LISPECT_INIT_AUDIT LISPECT_EDITOR_ELN")
        (lambda ((n node)) unit (eb-op "unset-environment" (tag n)))))
(defun er-dump ((env node) (contents str)) unit
  (let* ((dir (eb-path contents "MacOS")) (frameworks (eb-path contents "Frameworks"))
         (exe (eb-in env "bin" "emacs")) (dump (cat exe ".pdmp")) (temacs (eb-in env "bin" "temacs")))
    (let ((key (eb-hash (cat3 contents (eb-sha temacs) (eb-sha (eb-in env "work" "captured"))))))
      (unless (eb-hit dump key)
        (eb-log "Dumping the native startup image")
        (eb-editor-env env)
        (unless (eb-check exe (eb-sha temacs)) (eb-unlink exe) (eb-binary temacs exe))
        (eb-unlink dump)
        (ec-loadup env (read-file (eb-in env "work" "site-load.el")) (eb-in env "logs" "dump") dir frameworks)
        (eb-commit dump key)))
    (eb-sync dump (eb-path dir "libexec/Emacs.pdmp"))))
(defun er-editor ((env node) (contents str)) unit
  (let* ((site (eb-path contents "Resources/site-lisp")) (program (eb-in env "work" "commands.lisp"))
         (out (eb-in env "work" "commands.eln"))
         (extract (two (eb-tool env "emacs") (node "extract-editor-ir") (node (eb-val env "work"))))
         (cmd (two (eb-tool env "emacs") (node "eln-strict") (node program))))
    (let ((key (eb-hash (cat3 (eb-val env "tool-emacs") (eb-val env "input-key") (eb-val env "version")))))
      (unless (eb-hit out key)
        (eb-save program (eb-run extract ""))
        (put cmd out) (put cmd (cat "--emacs=" (eb-val env "boot")))
        (eb-unlink out) (eb-exec cmd) (eb-commit out key)))
    (eb-sync out (eb-path site "lispect-commands.eln"))
    (eb-sync (eb-in env "hooks" "site-start.el") (eb-path site "site-start.el"))))
; Every executable and ELN has its own CodeDirectory. Sign only the
; enclosing bundle, then verify nested code and all resources strictly.
(defun er-sign-command ((app str) (sign bool)) node
  (let ((cmd (eb-cmd "/usr/bin/codesign" (if sign (eb-words "--force --sign - --timestamp=none")
                                               (eb-words "--verify --deep --strict")))))
    (put cmd app) cmd))
(defun er-test ((env node) (contents str) (mode str) (script str)) node
  (let ((cmd (two (eb-path contents "MacOS/Emacs") (node mode) (node "--batch"))))
    (put cmd "-l") (put cmd (eb-in env "root" (cat3 "tests/emacs-" script ".el"))) cmd))
(defun er-startup ((env node) (app str)) unit
  (er-clean-env)
  (eb-exec (er-sign-command app false))
  (let* ((contents (eb-path app "Contents")) (site (eb-path contents "Resources/site-lisp")))
    (each (eb-words "-q -Q") (lambda ((mode node)) unit
      (let ((cmd (er-test env contents (tag mode) "installed")))
        (put cmd (eb-path site "lispect-commands.eln"))
        (put cmd (if (= (tag mode) "-q") "enabled" "disabled")) (put cmd "project")
        (eb-exec cmd))))))
(defun er-audit-rows ((env node) (report str) (init str)) unit
  (let ((counts (name-table 131072)) (expected (node "")) (initial (node "")))
    (each (eb-rows (eb-in env "work" "libraries.tsv")) (lambda ((line0 node)) unit
      (let* ((f (ec-fields (tag line0) 6 9))
             (kind (if (dialect-suffix (get f 6) " macro)") "library-macro" "library")))
        (put expected (cat3 kind "\t" (ep-columns f 0))))))
    (each (eb-rows report) (lambda ((line0 node)) unit
      (let ((kind (slice (tag line0) 0 (eb-start (tag line0) 9 0))))
        (require (not (or (= kind "bytecode") (= kind "macro"))) (cat "Untranslated library: " (tag line0)))
        (when (or (= kind "library") (= kind "library-macro")) (ec-increment counts (tag line0))))))
    (each expected (lambda ((key node)) unit
      (let ((entry (named-lookup counts (tag key))))
        (require (and (found entry) (> (pos (at entry 0)) 0)) (cat "Missing installed definition " (tag key)))
        (move (at entry 0) (- (pos (at entry 0)) 1)))))
    (each (eb-rows (eb-in env "work" "initializers.tsv")) (lambda ((line0 node)) unit
      (let ((f (ec-fields (tag line0) 6 9)))
        (put initial (cat4 (get f 0) "\t" (ep-columns f 2) "\t1")))))
    (require (= (eb-text (eb-sorted initial)) (eb-text (eb-sorted (eb-rows init))))
             "Installed initializer coverage mismatch")))
(defun er-audit ((env node) (app str)) unit
  (er-startup env app)
  (let* ((contents (eb-path app "Contents")) (lib (eb-path contents "Resources/lisp"))
         (exe (eb-path contents "MacOS/Emacs")) (site (eb-path contents "Resources/site-lisp"))
         (pre (eb-path contents (cat3 "Frameworks/native-lisp/" (eb-val env "version") "/preloaded")))
         (selection (eb-in env "work" "selected.sexp")) (libraries (eb-in env "work" "libraries.tsv"))
         (report (eb-in env "work" "definitions.tsv")) (init (eb-in env "work" "installed-init.tsv"))
         (jobs (node "")) (inventory (two exe (node "-Q") (node "--batch"))))
    (eb-log "Verifying native preload, library, closure, editor and GC behavior")
    (eb-cd (eb-in env "work" "home"))
    ; Each audit has its own process and log. Only the inventory writes
    ; the coverage tables. Never publish until every job has succeeded.
    (eb-eval inventory "(setq gc-cons-threshold 64000000)")
    (put inventory "-l") (put inventory (eb-in env "root" "tools/emacs-inventory.el"))
    (put inventory lib) (put inventory selection) (put inventory report)
    (eb-enqueue env jobs "audit" inventory)
    (eb-enqueue env jobs "audit-library" (add (er-test env contents "-Q" "library") (node libraries)))
    (eb-enqueue env jobs "audit-preload" (add (add (er-test env contents "-Q" "preload") (node pre)) (node selection)))
    (each (eb-words "closure-dispatch loop-memory editor") (lambda ((test node)) unit
      (eb-enqueue env jobs (cat "audit-" (tag test)) (er-test env contents "-Q" (tag test)))))
    (eb-pool (eb-level env) jobs
      (lambda ((job node)) node
        (eb-op "unset-environment" "LISPECT_EDITOR_ELN")
        (eb-op "unset-environment" "LISPECT_INIT_AUDIT")
        (when (= (eb-base (tag job)) "audit-editor")
          (eb-env "LISPECT_EDITOR_ELN" (eb-path site "lispect-commands.eln")))
        (when (= (eb-base (tag job)) "audit") (eb-env "LISPECT_INIT_AUDIT" init))
        (at job 0))
      (lambda ((job node)) unit (progn0)))
    (eb-op "unset-environment" "LISPECT_EDITOR_ELN")
    (eb-op "unset-environment" "LISPECT_INIT_AUDIT")
    (each jobs (lambda ((job node)) unit
      (unless (= (eb-base (tag job)) "audit") (eb-log (read-file (tag job))))))
    (er-audit-rows env report init)
    (eb-cd (eb-val env "root"))))
(defun er-build-app ((env node) (app str)) unit
  (let* ((contents (eb-path app "Contents")) (res (eb-path contents "Resources")))
    (eb-mkdir contents)
    (er-resources env contents) (er-binaries env contents)
    (ed-copy env contents)
    (er-sources env res) (er-native env contents)
    (er-editor env contents)
    (er-dump env contents)
    (er-clean-env)))
