; Stage the four mutually dependent compiler libraries once, then
; replay just those four with capture enabled. For all other files the
; original compilation also captures their fully expanded definitions.
(defun eb-label ((n i64)) str
  (let ((s (decimal n))) (cat (slice "0000" 0 (dt-max 0 (- 4 (bytes s)))) s)))
(defun eb-join-hashes ((paths node)) str
  (let ((hashes (node "")))
    (each paths (lambda ((p node)) unit (put hashes (eb-sha (tag p)))))
    (eb-hash (join hashes ""))))
(defun eb-hook-files () node
  (eb-words "library-forms library-packets library-capture library-loader preload preload-check site-start"))
(defun eb-hooks ((env node)) unit
  (let* ((src (eb-in env "runtime" "hooks")) (project (eb-dir src))
         (jobs (node "")) (paths (node "")) (hashes (node "")) (collectors (node ""))
         (names (eb-collector-names)))
    ; Packaged hooks are read-only inputs. Only a projected source tree
    ; needs a private directory in which to decode its Lispect modules.
    (eb-set env "hooks" (if project (eb-in env "work" "runtime") (eb-in env "root" "emacs")))
    (when project (eb-mkdir (eb-val env "hooks")))
    (each (eb-hook-files) (lambda ((entry node)) unit
      (let* ((s (tag entry)) (dest (eb-in env "hooks" (cat s ".el"))))
        (when project (eb-file-job jobs (eb-path src (cat s ".lisp")) dest ""))
        (put paths dest))))
    (when project (eb-file-batches env jobs "runtime" false))
    (each paths (lambda ((p node)) unit
      (let ((digest (eb-sha (tag p))))
        (put hashes digest)
        (when (found (lookup names (eb-base (tag p)))) (put collectors digest)))))
    (require (= (size collectors) (size names)) "Incomplete byte compiler hooks")
    (eb-set env "hook-key" (eb-hash (join hashes "")))
    ; A custom collector can load any sibling. Only narrow the key for
    ; the known collectors. Downstream selection still checks every hook.
    (let ((standard (or (not project) (eb-default-collectors env names))))
      (eb-set env "standard-collectors" (if standard "yes" ""))
      (eb-set env "collector-key"
        (if standard (eb-hash (join collectors "")) (eb-val env "hook-key"))))))
(defun eb-bytes-env ((env node)) unit
  (eb-env "EMACSLOADPATH" (eb-val env "lisp"))
  (eb-env "LISPECT_TREE" (eb-val env "lisp"))
  (eb-env "LISPECT_INITIALIZERS" "1") (eb-env "LISPECT_PRELOAD_RANGES" "1"))
(defun eb-capture-end () unit
  (each (eb-words "LISPECT_TREE LISPECT_INITIALIZERS LISPECT_PRELOAD_RANGES LISPECT_SITES LISPECT_REPLAY")
        (lambda ((s node)) unit (eb-op "unset-environment" (tag s)))))
; Batch: index, list of inputs, files this batch owns, sites table,
; replay target, bootstrap flag, receipt key.
; Compile the collection hooks once after the compiler has bootstrapped.
; Keep both the source and bytecode outside the installed library tree.
; A project with custom hooks still controls its own expansion policy.
(defun eb-capture-path ((env node)) str
  (if (eb-flag env "capture-hook") (eb-val env "capture-hook")
    (eb-in env "hooks" "library-capture.el")))
(defun eb-default-collectors ((env node) (names node)) bool
  (fold (i 0 (size names)) (ok true)
    (let ((name (get names i)))
      (and ok (eb-check (eb-in env "hooks" name) (eb-sha (eb-in env "root" (cat "emacs/" name))))))))
(defun eb-collector-names () node
  (eb-words "library-forms.el library-packets.el library-capture.el"))
(defun eb-fast-collectors ((env node)) unit
  (let* ((names (eb-collector-names))
         (dir (eb-in env "work" "collectors"))
         (key (eb-hash (cat "byte-collectors-1" (eb-val env "byte-key")))))
    (when (eb-flag env "standard-collectors")
      (eb-mkdir dir)
      (unless (fold (i 0 (size names)) (ok true)
                (and ok (eb-hit (eb-path dir (cat (get names i) "c")) key)))
        (eb-capture-end)
        (let ((cmd (eb-loader env)))
          (eb-cd dir)
          (each names (lambda ((name node)) unit
            (let* ((s (read-file (eb-in env "hooks" (tag name)))) (dst (eb-path dir (tag name))))
              (eb-save dst (if (/= (tag name) "library-capture.el") s
                (er-replace (er-replace s "\"library-packets.el\"" "\"library-packets.elc\"")
                            "\"library-forms.el\"" "\"library-forms.elc\"")))
              (eb-unlink (cat dst "c")))))
          (eb-all cmd (eb-words "-l bytecomp -l ./library-forms.el -f batch-byte-compile"))
          (eb-all cmd names)
          (eb-logged cmd (eb-in env "logs" "compile-collectors"))
          (each names (lambda ((name node)) unit
            (eb-commit (eb-path dir (cat (tag name) "c")) key)))
          (eb-cd (eb-val env "lisp")))
        (eb-bytes-env env))
      (eb-set env "capture-hook" (eb-path dir "library-capture.elc")))))
; These two compile-time importers need a provider's bytecode. Existing
; batches keep their stable numbers, contents and receipts. Already
; completed providers impose no constraint on an incremental pass.
(defun eb-prerequisite ((idx node) (consumer str) (provider str)) unit
  (let ((a (named-lookup idx consumer)) (b (named-lookup idx provider)))
    (when (and (found a) (found b) (not (same-node? (at a 0) (at b 0))))
      (push! (at a 0) (at b 0)))))
(defun eb-dependencies ((tasks node)) unit
  (let ((idx (name-table 2048)))
    (each tasks (lambda ((job node)) unit
      (let ((status (node "queued")))
        (each (at job 1) (lambda ((name node)) unit
          (name-insert idx (one (tag name) (share status)))))
        (push! job status))))
    (eb-prerequisite idx "calendar/diary-icalendar.el" "calendar/icalendar.el")
    (eb-prerequisite idx "progmodes/cc-mode.el" "progmodes/cc-langs.el")))
(defun eb-byte-ready ((job node)) bool
  (let ((deps (at job 7)))
    (fold (i 0 (size deps)) (ok true) (and ok (= (get deps i) "done")))))
(defun eb-source-digest ((env node) (name str)) str
  (let ((index (lookup env "source-digests")))
    (if (not (found index)) (eb-sha (eb-in env "lisp" name))
      (let ((digest (named-lookup (at index 0) (cat "lisp/" name))))
        (require (found digest) (cat "Unlisted bytecode input: " name))
        (get digest 0)))))
(defun eb-byte-job ((env node) (n i64) (files node) (first bool)) node
  (let* ((label (eb-label n)) (log (eb-in env "byte-logs" (cat label (if first ".bootstrap.log" ".log"))))
         (job (two log (iv-num n) files)) (out (node "")) (replay (and (not first) (< n 4)))
         (sites (eb-in env "work" (cat3 "sites/" label ".tsv")))
         (copy0 (if replay (eb-in env "byte-logs" (cat label ".elc")) ""))
         (inputs (node "")))
    (each files (lambda ((file node)) unit
      (let ((name (tag file)))
        (eb-relative name)
        (require (dialect-suffix name ".el") (cat "Expected Elisp input: " name))
        (put inputs name) (put inputs (eb-source-digest env name))
        (unless replay (put out (eb-in env "lisp" (cat name "c")))))))
    (when replay (put out copy0))
    (unless first (put out sites) (put out (cat sites ".init")))
    (push! job out) (put job sites) (put job copy0)
    (put job (if first "boot" "capture"))
    (push! job (one (eb-hash (cat3 (eb-val env "byte-key") (get job 5) (eb-text inputs))) (node ""))) job))
(defun eb-byte-valid ((task node)) bool
  (let ((stamp (cat (tag task) ".ok")) (outputs (at task 2)))
    (and (eb-file stamp)
         (let ((record (read-file stamp)))
           (and (= (bytes record) 129) (= (slice record 0 64) (get task 6))
                (fold (i 0 (size outputs)) (ok true) (and ok (eb-file (get outputs i))))
                (= record (eb-pair (get task 6) (eb-join-hashes outputs)))
                (progn (set-tag! (at (at task 6) 0) record) true))))))
(defun eb-byte-cmd ((env node) (job node)) node
  (let* ((cmd (eb-loader env)) (early (= (get job 5) "boot")) (replay (get job 4)))
    (eb-env "LISPECT_REPLAY" replay) (eb-env "LISPECT_SITES" (get job 3))
    ; Check the image in the worker itself. A full cache hit launches no editor.
    (eb-eval cmd "(unless (and (featurep 'charprop) (char-table-p unicode-category-table)) (error \"Incomplete character tables in bootstrap\"))")
    ; The dump contains interpreted macro expansion and closure
    ; conversion. Never load the file being bootstrapped or a stale
    ; successor. All capture workers start after both receipts passed.
    (when (eb-flag env "standard-collectors")
      (let ((ready (if early (pos (at job 0)) 2)))
        (when (> ready 0)
          (put cmd "-l") (put cmd (eb-in env "lisp" "emacs-lisp/macroexp.elc")))
        (when (> ready 1)
          (put cmd "-l") (put cmd (eb-in env "lisp" "emacs-lisp/cconv.elc")))))
    (put cmd "-l")
    (put cmd (if early (eb-in env "hooks" "library-packets.el") (eb-capture-path env)))
    (unless (= replay "")
      (eb-eval cmd "(setq byte-compile-dest-file-function (lambda (_) (getenv \"LISPECT_REPLAY\")))"))
    (put cmd "-f") (put cmd "batch-byte-compile")
    (each (at job 1) (lambda ((p node)) unit (put cmd (eb-in env "lisp" (tag p)))))
    cmd))
(defun eb-byte-reset ((task node)) unit
  (eb-unlink (cat (tag task) ".ok"))
  (each (at task 2) (lambda ((p node)) unit (eb-unlink (tag p)))))
(defun eb-byte-save ((env node) (task node)) unit
  (unless (= (get task 4) "")
    (let ((name (get (at task 1) 0)))
      (require (eb-check (get task 4) (eb-sha (eb-in env "lisp" (cat name "c"))))
               (cat "Bootstrap replay differs: " name))))
  (let ((record (eb-pair (get task 6) (eb-join-hashes (at task 2)))))
    (set-tag! (at (at task 6) 0) record)
    (eb-save (cat (tag task) ".ok") record)))
(defun eb-input-key ((env node)) str
  (let ((files (eb-unique-paths (eb-val env "work") "elisp.txt")) (out (node "")) (idx (name-table 4096)))
    (each files (lambda ((file node)) unit
      (let ((hash (eb-sha (eb-in env "work" (tag file)))))
        (put out (tag file)) (put out hash)
        (name-insert idx (one (tag file) (node hash))))))
    (push! env (one "source-digests" idx))
    (eb-hash (eb-text out))))
(defun eb-bytecode ((env node)) unit
  (eb-set env "byte-logs" (eb-in env "work" "byte-compile"))
  (eb-mkdir (eb-val env "byte-logs")) (eb-mkdir (eb-in env "work" "sites"))
  (unless (eb-flag env "input-key") (eb-set env "input-key" (eb-input-key env)))
  (eb-bytes-env env) (eb-cd (eb-val env "lisp"))
  (let ((files (eb-unique-paths (eb-val env "work") "bytecode.txt")) (rest (node ""))
        (first (eb-words "emacs-lisp/macroexp.el emacs-lisp/cconv.el emacs-lisp/byte-opt.el emacs-lisp/bytecomp.el"))
        (tasks (node "")) (done (iv-num 0)) (proofs (node "")))
    (require (= (bytes (eb-val env "boot-digest")) 64) "Missing verified bootstrap digest")
    (eb-set env "byte-key" (eb-hash (cat3 (eb-val env "collector-key") (eb-val env "boot-digest")
                                         (eb-val env "input-key"))))
    (each files (lambda ((name node)) unit
      (unless (found (lookup first (tag name))) (put rest (tag name)))))
    (require (= (size rest) (- (size files) 4)) "Missing byte compiler prerequisites")
    (fold (i 0 4) (k 0)
      (let ((job (eb-byte-job env i (one "" (at first i)) true)))
        (unless (eb-byte-valid job)
          (eb-log (cat "Bootstrapping " (get first i)))
          (eb-byte-reset job)
          (eb-logged (eb-byte-cmd env job) (tag job))
          (eb-byte-save env job))
        ; A repair that changes any compiler input invalidates its
        ; successors. A byte-identical repair preserves their receipts.
        (eb-set env "byte-key" (eb-hash (cat (eb-val env "byte-key") (get (at job 6) 0)))) 0))
    (let ((total (+ 4 (/ (+ 9 (size rest)) 10))))
      (fold (i 0 total) (k 0)
        (let* ((lo (* (- i 4) 10))
               (group (if (< i 4) (one "" (at first i)) (eb-sub rest lo (dt-min (+ lo 10) (size rest)))))
               (task (eb-byte-job env i group false)))
          (push! proofs (at (at task 6) 0))
          (unless (eb-byte-valid task)
            ; Clear every failed or stale output before starting workers.
            (eb-byte-reset task) (push! tasks task)) 0))
      (eb-log (cat4 "Capturing Elisp: " (decimal (size tasks)) " batches of " (decimal total)))
      (when (> (size tasks) 0) (eb-fast-collectors env) (eb-dependencies tasks))
      (eb-pool-ready (eb-level env) tasks
        (lambda ((task node)) bool (eb-byte-ready task))
        (lambda ((task node)) node (eb-byte-cmd env task))
        (lambda ((task node)) unit
          (eb-byte-save env task) (set-tag! (at task 7) "done") (tick done)
          (when (= (rem (pos done) 20) 0) (eb-log (cat "Completed batches: " (tag done)))))))
    ; An independently repaired batch can use different provider bytes.
    ; Include its output receipt, not just its original source key.
    (eb-set env "byte-result" (eb-hash (join proofs "")))
    (eb-log (cat "Bytecode outputs: " (decimal (size files)))))
  (eb-capture-end) (eb-cd (eb-val env "root")))
