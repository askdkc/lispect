; Compile a small bounded window of jobs. Argument construction runs in
; the parent so every child inherits its own environment at fork time.
(defun eb-pool ((jobs i64) (items node) (start (fn (node) node)) (finish (fn (node) unit))) unit
  (eb-pool-ready jobs items (lambda ((task node)) bool true) start finish))
(defun eb-promote-ready ((items node) (cursor i64) (ready (fn (node) bool))) bool
  (let ((i (iv-num cursor)))
    (while (and (< (pos i) (size items)) (not (funcall ready (at items (pos i))))) (tick i))
    (if (= (pos i) (size items)) false
      (progn
        (when (/= (pos i) cursor)
          (let ((old (at items cursor)))
            (set-at! items cursor (at items (pos i))) (set-at! items (pos i) old)))
        true))))
(defun eb-pool-ready ((jobs i64) (items node) (ready (fn (node) bool))
                      (start (fn (node) node)) (finish (fn (node) unit))) unit
  (let ((live (name-table 256)) (count (iv-num 0)) (failed (node "")) (cursor (iv-num 0)))
    (while (or (and (not (found failed)) (< (pos cursor) (size items))) (> (pos count) 0))
      (while (and (not (found failed)) (< (pos cursor) (size items)) (< (pos count) jobs)
                  (eb-promote-ready items (pos cursor) ready))
        (let* ((item (at items (pos cursor))) (cmd (funcall start item)) (log (tag item))
               (pid (eb-launch cmd log)))
          (tick cursor) (tick count)
          (name-insert live (one pid item))))
      (require (> (pos count) 0) "Cyclic build dependencies")
      (when (> (pos count) 0)
        (let* ((info (integer (console "wait-any-job" ""))) (pid (decimal (shr info 8)))
               (row (named-lookup live pid)) (status (logand info 255)))
          (require (and (found row) (= (size row) 1)) "Unexpected build child")
          (let ((item (at row 0)))
            (move count (- (pos count) 1)) (put row "collected")
            (if (= status 0) (funcall finish item)
              (progn
                (eb-log (cat4 "Job failed with status " (decimal status) ", see " (tag item)))
                (eb-detail (tag item))
                (set-tag! failed (tag item))))))))
    (require (not (found failed)) (cat "Build stopped. See " (tag failed)))))
(defun eb-inside ((file str) (dir str)) bool
  (or (= file dir) (begins file (cat dir "/"))))
(defun eb-apart ((a str) (b str)) unit
  (require (not (or (eb-inside a b) (eb-inside b a)))
           (cat4 "Overlapping source, build or output directories: " a " and " b)))
(defun eb-output ((env node) (key str) (fallback str)) str
  (if (eb-flag env key) (eb-dest (eb-absolute (eb-val env "pwd") (eb-val env key))) fallback))
(defun eb-usage () unit
  (print "Usage: lispect compile SOURCE [-o APP] [--emit-lispect PROJECT] [--work DIR] [-j N] [--plan]")
  (print "Build Emacs 31.1.90 or a Lispect project on Apple silicon. Existing apps are preserved."))
(defun eb-parse ((env node) (start i64)) unit
  (let ((p (iv-num start)))
    (while (< (pos p) (argc))
      (let ((arg0 (arg (pos p))))
        (tick p)
        (cond
          ((or (= arg0 "--plan") (= arg0 "--in-tree") (= arg0 "--emacs")) (eb-set env arg0 "yes"))
          ((or (= arg0 "-j") (= arg0 "--jobs") (= arg0 "-o") (= arg0 "--output")
               (= arg0 "--work") (= arg0 "--emit-lispect"))
           (require (< (pos p) (argc)) (cat "Missing value for " arg0))
           (let ((key (cond ((or (= arg0 "-j") (= arg0 "--jobs")) "jobs")
                            ((or (= arg0 "-o") (= arg0 "--output")) "out")
                            ((= arg0 "--work") "work") (else "emit"))))
             (require (/= (arg (pos p)) "") (cat "Empty argument: " arg0))
             (eb-set env key (arg (pos p))) (tick p)))
          ((begins arg0 "-j") (eb-set env "jobs" (eb-tail arg0 2)))
          ((begins arg0 "-") (error (cat "Unknown option: " arg0)))
          (else (require (not (eb-flag env "source")) "Expected one source directory")
                (eb-set env "source" arg0)))))))
(defun eb-options () node
  (let ((env (node "build")))
    (eb-set env "root" (eb-root ".")) (eb-set env "pwd" (eb-root (arg 1)))
    (eb-set env "compiler" (eb-root (arg 0))) (eb-set env "jobs" "6")
    (eb-parse env 2)
    (require (and (integer? (eb-val env "jobs")) (> (eb-level env) 0) (<= (eb-level env) 64))
             "Jobs must be between 1 and 64")
    (let* ((src (eb-root (eb-absolute (eb-val env "pwd") (eb-val env "source"))))
           (project (or (eb-file (eb-path src "lispect.emacs")) (eb-file (eb-path src "kit.json"))))
           (emit (eb-output env "emit" "")) (anchor (if (= emit "") src emit))
           (work (eb-output env "work" (cat anchor "-lispect-build")))
           (in-tree (and (eb-flag env "--in-tree") (not project) (not (eb-flag env "out")) (= emit "")))
           (app (eb-output env "out" (cond (in-tree (eb-path src "nextstep/Emacs.app"))
                                     ((/= emit "") "") (else (eb-path (eb-parent src) "Lispect Emacs.app"))))))
      (require (eb-dir src) "Source must be a directory")
      (eb-apart work src)
      (require (or (eb-dir work) (eb-missing work)) "Invalid or symlinked workspace")
      (when (/= emit "")
        (require (not project) "Input is already a Lispect project")
        (eb-apart emit src) (eb-apart emit work)
        (require (or (eb-dir emit) (eb-missing emit)) "Invalid or symlinked project path"))
      (when (/= app "")
        (unless in-tree (eb-apart app src))
        (when in-tree (require (eb-dir (eb-path src "nextstep")) "Invalid nextstep directory"))
        (eb-apart app work)
        (when (/= emit "") (eb-apart app emit))
        (require (and (dialect-suffix app ".app") (or (eb-missing app) (eb-dir app)))
                 "Choose a new .app output. Existing apps are preserved."))
      (when project (eb-set env "project" "yes"))
      (eb-set env "source" src) (eb-set env "emit" emit) (eb-set env "work" work)
      (eb-set env "out" app) (eb-set env "tools" (eb-path work "compiler"))
      (eb-set env "objects" (eb-path work "objects"))
      (eb-set env "logs" (eb-path work "logs"))
      (eb-set env "ports" (eb-in env "root" "ports/emacs-31.1.90"))
      (eb-set env "native" (if project src (eb-val env "ports")))
      (eb-set env "runtime" (if (and project (eb-dir (eb-path src "runtime")))
                              (eb-path src "runtime") (eb-in env "root" "emacs")))
      env)))
(defun eb-clean-environment ((env node)) unit
  (each (eb-words "EMACS EMACSLOADPATH EMACSPATH EMACSDATA EMACSDOC EMACS_BOOTSTRAP
                  EMACSNATIVELOADPATH EMACS_HEAP_EXECUTABLE INSIDE_EMACS LISPECT_TREE
                  LISPECT_REPLAY LISPECT_INITIALIZERS LISPECT_PRELOAD_RANGES LISPECT_SITES
                  LISPECT_INIT_AUDIT LISPECT_EDITOR_ELN XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME
                  CDPATH DESTDIR MAKEFLAGS MFLAGS GCC_EXEC_PREFIX COMPILER_PATH")
        (lambda ((k node)) unit (eb-op "unset-environment" (tag k))))
  (let ((tmp (eb-in env "work" "tmp")) (home (eb-in env "work" "home")))
    (eb-mkdir tmp) (eb-mkdir home)
    (eb-env "TMPDIR" (cat tmp "/")) (eb-env "TMP" tmp) (eb-env "TEMP" tmp)
    (eb-env "LISPECT_STAGE_DIR" tmp) (eb-env "HOME" home) (eb-env "XDG_CACHE_HOME" home)
    (eb-env "LC_ALL" "C") (eb-env "TZ" "UTC")
    (eb-env "PATH" "/nonexistent")))
(defun eb-open ((env node)) unit
  (let* ((work (eb-val env "work")) (lock (eb-path work "lock")) (owner (eb-path work "owner"))
         (source (eb-pair "lispect-emacs-source-1" (eb-val env "source"))))
    (eb-mkdir work)
    (require (or (eb-file lock) (eb-missing lock)) "Invalid build lock")
    (require (= (console "hold-lock" lock) "locked") "This workspace is busy")
    (if (eb-missing owner)
      (progn
        (require (= (size (eb-tree work)) 1) "Choose a new --work directory for this compiler")
        (eb-write owner source))
      (unless (and (eb-file owner) (= (read-file owner) source))
        ; Split export and compile default to the same work directory.
        ; A project can claim the source workspace only after es-source
        ; checks the complete export against the recorded digest.
        (let ((record (eb-path work "exported")))
          (require (and (eb-file owner) (eb-flag env "project") (eb-file record)
                        (begins (read-file record) (eb-pair (eb-val env "source") "")))
                   "Workspace belongs to another project")
          (eb-set env "adopt-export" "yes"))))
    (eb-clean-environment env)
    (each (eb-words "tools objects logs") (lambda ((k node)) unit (eb-mkdir (eb-val env (tag k)))))))
; A cache hit requires both the exact input key and a hash of the
; resulting file. Leave complete entries alone after an interrupted run.
(defun eb-verified-hash ((file str) (key str)) str
  (let ((stamp (cat file ".id")))
    (if (and (eb-file stamp) (eb-file file))
      (let ((s (read-file stamp)))
        (if (and (= (bytes s) 129) (= (slice s 0 64) key) (= (eb-tail s 65) (eb-sha file)))
          (eb-tail s 65) ""))
      "")))
(defun eb-hit ((file str) (key str)) bool
  (/= (eb-verified-hash file key) ""))
(defun eb-commit ((file str) (key str)) unit
  (eb-save (cat file ".id") (eb-pair key (eb-sha file))))
(defun eb-tool ((env node) (name str)) str (eb-in env "tools" (cat "lispect-" name)))
(defun eb-prepare ((env node)) unit (eb-prepare-tools env "core unit object link emacs"))
(defun eb-prepare-tools ((env node) (names str)) unit
  (let* ((host (eb-val env "compiler")) (base (eb-sha host)))
    (each (eb-words names) (lambda ((n node)) unit
      (let* ((name (tag n)) (source0 (et-source name)) (out (eb-tool env name))
             (origin (cat out ".host")) (prior (if (eb-file origin) (read-file origin) base))
             (old-key (eb-hash (cat prior source0)))
             (reuse (and (= (bytes prior) 64) (eb-hit out old-key)))
             (key (if reuse old-key (eb-hash (cat base source0))))
             (cmd (two host (node "build") (node "--arm64"))))
        ; Generated translators embed their own runtime. A change to the
        ; launcher alone must not invalidate a verified native project.
        (unless (or reuse (eb-hit out key))
          (eb-log (cat "Building Lispect tool " name))
          (put cmd "-") (put cmd "-o") (put cmd out)
          (eb-run cmd source0) (eb-commit out key))
        (when (or (not reuse) (eb-missing origin)) (eb-save origin base))
        (eb-set env (cat "tool-" name) key))))))
