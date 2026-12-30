; Application libraries are packaged on the release Mac. A source
; checkout may also use the original local paths for development.
(defun ed-runtime-root ((env node)) str (eb-in env "root" "emacs-libs"))
(defun ed-installed ((env node)) bool (eb-file (eb-path (ed-runtime-root env) "libraries")))
(defun ed-read-list ((env node)) node
  (let ((dir (ed-runtime-root env)) (names (node "")))
    (each (eb-rows (eb-path dir "libraries")) (lambda ((line0 node)) unit
      (let* ((fields (eb-split (tag line0) 32)) (name (get fields 0)) (hash (get fields 1)))
        (eb-relative name) (eb-relative (get fields 2))
        (require (and (= (size fields) 3) (= (eb-base name) name) (dialect-suffix name ".dylib")
                      (not (found (lookup names name))) (eb-check (eb-path dir name) hash))
                 (cat "Invalid packaged library: " name))
        (push! names (two name (node hash) (at fields 2)))))) names))
(defun ed-list ((env node)) node
  (let ((entry (lookup env "runtime-libraries")))
    (if (found entry) (at entry 0)
      (let ((libs (ed-read-list env)))
        (push! env (one "runtime-libraries" (share libs))) libs))))
(defun ed-libraries ((env node)) str
  (let* ((rows (eb-rows (eb-in env "ports" "libraries"))) (out (node ""))
         (embedded (ed-installed env)) (libs (if embedded (ed-list env) (node ""))))
    (each rows (lambda ((line0 node)) unit
      (let* ((s (tag line0)) (path (eb-tail s 4)) (name (eb-base path)))
        (require (begins s "lib ") "Invalid runtime manifest")
        (cond
          ((or (begins path "/System/Library/") (begins path "/usr/lib/")) (put out s))
          (embedded
           (require (found (lookup libs name)) (cat "Missing packaged library: " name))
           (put out (cat "lib @loader_path/../Frameworks/" name)))
          (else
           (require (and (begins path "/opt/homebrew/") (/= (console "realpath" path) ""))
                    (cat "Use the standalone macOS package. Missing runtime library: " path))
           (put out s))))))
    (eb-text out)))
(defun ed-stage ((env node)) unit
  (when (ed-installed env)
    (let ((dir (ed-runtime-root env)) (local (eb-in env "work" "Frameworks")))
      ; A package reinstall changes the release path. Only migrate a
      ; symlink whose previous manifest matches the validated package.
      (when (and (= (eb-kind local) "link") (/= (console "realpath" local) (eb-root dir))
                 (eb-check (eb-path local "libraries") (eb-sha (eb-path dir "libraries"))))
        (eb-unlink local))
      (when (eb-missing local) (eb-op "symlink-new" (eb-pair dir local)))
      (require (and (= (eb-kind local) "link") (= (eb-root dir) (eb-root local)))
               "Runtime path changed in build workspace"))))
(defun ed-copy ((env node) (contents str)) unit
  (when (ed-installed env)
    (let* ((src (ed-runtime-root env)) (dst (eb-path contents "Frameworks"))
           (notice (eb-path contents "Resources/licenses")))
      (eb-mkdir dst)
      (each (ed-list env) (lambda ((lib node)) unit
        (let ((file (eb-path dst (tag lib))))
          (er-program (eb-path src (tag lib)) file)
          (require (eb-check file (get lib 0)) (cat "Runtime copy failed: " (tag lib))))))
      (er-copy-tree (eb-path src "licenses") notice)
      (eb-sync (eb-path src "libraries") (eb-path notice "libraries")))))
