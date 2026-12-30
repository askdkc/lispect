; The editable project contains portable Lispect source and ordinary
; application data. It has no app, native object, bytecode, or dump.
(defun ex-project-format () str "lispect-emacs-arm64-2\n31.1.90\n")
(defun ex-program ((root str) (name str)) str
  (eb-path root (cat3 "elisp/" (eb-cut name 3) ".lisp")))
(defun ex-validate ((env node) (units node)) unit
  (let* ((src (eb-val env "source")) (marker (eb-path src "lispect.emacs"))
         (files (eb-unique-paths src "elisp.txt")) (idx (eb-indexed files))
         (bytecode (eb-unique-paths src "bytecode.txt")))
    (if (eb-file marker)
      (require (= (read-file marker) (ex-project-format)) "Unsupported Lispect project")
      (require (eb-has (read-file (eb-path src "kit.json")) "\"lispect-emacs-arm64-1\"")
               "Unsupported legacy Lispect project"))
    (require (and (found (named-lookup idx "lisp/loadup.el")) (> (size bytecode) 0))
             "Empty Lispect loader inventory")
    (each files (lambda ((file node)) unit
      (let ((name (tag file)))
        (require (and (dialect-suffix name ".el")
                      (or (begins name "lisp/") (begins name "etc/") (= name "site-lisp/subdirs.el"))
                      (eb-file (ex-program src name))) (cat "Missing Elisp module: " name)))))
    (each bytecode (lambda ((file node)) unit
      (require (found (named-lookup idx (cat "lisp/" (tag file)))) (cat "Invalid byte input: " (tag file)))))
    (each (eb-words "core gnu helpers") (lambda ((kind node)) unit
      (let ((objs (node "")))
        (each units (lambda ((row node)) unit
          (when (= (eb-parent (tag row)) (tag kind)) (put objs (eb-base (tag row))))))
        (require (= (eb-text objs) (read-file (eb-in env "source" (cat (tag kind) "/objects.txt"))))
                 (cat "Incompatible native inventory for " (tag kind))))))
    (each (eb-files src "") (lambda ((file node)) unit
      (let ((s (tag file)))
        (require (not (or (dialect-suffix s ".elc") (dialect-suffix s ".eln") (dialect-suffix s ".el")
                          (dialect-suffix s ".el.gz") (dialect-suffix s ".pdmp") (dialect-suffix s ".dylib")
                          (dialect-suffix s ".o") (dialect-suffix s ".a") (dialect-suffix s ".ll")
                          (dialect-suffix s ".c") (dialect-suffix s ".m")))
                 (cat "Not a source-only project: " s))
        (when (begins s "elisp/")
          (require (and (dialect-suffix s ".lisp")
                        (found (named-lookup idx (cat (eb-cut (eb-tail s 6) 5) ".el"))))
                   (cat "Unlisted Elisp module: " s))))))))
(defun ex-restore ((env node)) unit
  (let ((src (eb-val env "source")) (jobs (node "")))
    (each (eb-words "lisp etc") (lambda ((dir node)) unit
      (let ((from (eb-path src (cat "Contents/Resources/" (tag dir)))))
        (each (eb-files from "") (lambda ((f node)) unit
          (eb-sync (eb-path from (tag f)) (eb-in env "work" (eb-path (tag dir) (tag f)))))))))
    (each (eb-unique-paths src "elisp.txt") (lambda ((f node)) unit
      (eb-file-job jobs (ex-program src (tag f)) (eb-in env "work" (tag f)) "")))
    (eb-file-batches env jobs "project" false)
    (each (eb-words "elisp.txt bytecode.txt") (lambda ((f node)) unit
      (eb-sync (eb-path src (tag f)) (eb-in env "work" (tag f)))))))
(defun ex-native ((env node) (units node) (kit str)) unit
  (each (eb-words "core gnu helpers") (lambda ((kind node)) unit
    (let ((objects (node "")) (dest (eb-path kit (tag kind))))
      (eb-mkdir dest)
      (each units (lambda ((row node)) unit
        (when (= (eb-parent (tag row)) (tag kind))
          (eb-sync (eb-in env "ports" (get row 0)) (eb-path kit (get row 0)))
          (put objects (eb-base (tag row))))))
      (eb-put-file (eb-path dest "objects.txt") (eb-text objects)))))
  (each (eb-words "core.lisp posix.lisp primitives.lisp COPYING NOTICES")
        (lambda ((file node)) unit (eb-sync (eb-in env "ports" (tag file)) (eb-path kit (tag file)))))
  (each (eb-words "elisp.txt bytecode.txt") (lambda ((f node)) unit
    (eb-sync (eb-in env "work" (tag f)) (eb-path kit (tag f))))))
(defun ex-runtime ((env node) (kit str)) unit
  (let ((dir (eb-path kit "runtime")) (heap (node "")))
    (each (eb-words "timsort sort-abi primitives defun-abi closure closure-abi closure-dispatch")
      (lambda ((n node)) unit
        (let ((file (cat (tag n) ".lisp")))
          (eb-sync (eb-in env "runtime" file) (eb-path dir file)))))
    (each (eb-words "alloc sort region-cache registry mark-stack")
      (lambda ((n node)) unit (put heap (read-file (eb-in env "runtime" (cat (tag n) ".lisp"))))))
    (eb-put-file (eb-path dir "emacs.lisp") (join heap "\n"))
    (eb-sync (eb-in env "root" "compiler/emacs-memory.lisp") (eb-path dir "memory.lisp"))
    (each (eb-hook-files) (lambda ((n node)) unit
      (let ((cmd (two (eb-tool env "emacs") (node "emit-lispect")
                     (node (eb-in env "runtime" (cat (tag n) ".el"))))))
        (eb-put-file (eb-path dir (cat3 "hooks/" (tag n) ".lisp")) (eb-run cmd "")))))))
(defun ex-export ((env node) (units node)) unit
  (let* ((kit (eb-val env "emit")) (jobs (node "")))
    (ex-native env units kit) (ex-runtime env kit)
    (each (eb-rows (eb-in env "work" "elisp.txt")) (lambda ((file node)) unit
      (let ((path (eb-in env "work" (tag file))) (dest (ex-program kit (tag file))))
        (unless (eb-file dest) (eb-file-job jobs path path dest)))))
    (eb-file-batches env jobs "export" true)
    (er-resources env (eb-path kit "Contents"))
    (eb-put-file (eb-path kit "lispect.emacs") (ex-project-format))
    (let ((check (node "")))
      (eb-set check "source" kit) (ex-validate check units))))
