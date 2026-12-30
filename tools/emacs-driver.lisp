; Publication is all-or-nothing. Verify the complete signed candidate,
; use RENAME_EXCL and run both startup modes once more after relocation.
(defun es-application-id ((app str)) str
  (es-file-key app (eb-words "Contents/Info.plist Contents/MacOS/Emacs
                              Contents/MacOS/libexec/Emacs.pdmp Contents/_CodeSignature/CodeResources")))
(defun es-ticket ((env node) (dest str)) str
  (eb-in env "work" (cat "installs/" (eb-hash dest))))
(defun es-receipt ((env node) (name str) (dest str)) str
  (let ((local (es-ticket env dest)))
    (if (and (= name "installed") (eb-file local)) local (eb-in env "work" name))))
(defun es-claim ((env node) (name str) (dest str)) bool
  (let ((receipt (es-receipt env name dest)))
    (and (eb-dir dest) (eb-file receipt) (begins (read-file receipt) (eb-pair dest "")))))
(defun es-build-key ((env node)) str
  (cat3 (eb-val env "source-key") (eb-val env "program-key") (eb-val env "compiler-key")))
(defun es-delivery-id ((env node) (app str)) str
  (eb-hash (cat (es-build-key env) (es-application-id app))))
(defun es-installed ((env node) (dest str)) bool
  (and (es-claim env "installed" dest)
       (= (read-file (es-receipt env "installed" dest)) (eb-pair dest (es-delivery-id env dest)))))
(defun es-previous ((env node)) str
  (let ((receipt (eb-in env "work" "installed")))
    (if (not (eb-file receipt)) ""
      (let ((path (get (eb-split (read-file receipt) 10) 0)))
        (if (and (begins path "/") (dialect-suffix path ".app") (es-installed env path)) path "")))))
(defun es-note-install ((env node) (dest str) (staged str)) unit
  (let ((receipt (eb-in env "work" "installed")) (id (eb-pair dest (es-delivery-id env staged))))
    (eb-mkdir (eb-in env "work" "installs"))
    (when (eb-file receipt)
      (let* ((s (read-file receipt)) (old (get (eb-split s 10) 0)) (slot (es-ticket env old)))
        (when (and (/= old dest) (eb-missing slot)) (eb-write slot s))))
    (eb-save (es-ticket env dest) id) (eb-save receipt id)))
(defun es-exported ((env node) (dest str)) bool
  (and (es-claim env "exported" dest)
       (= (read-file (eb-in env "work" "exported"))
          (eb-pair dest (es-tree-key dest)))))
(defun es-start-project ((env node)) unit
  (when (eb-flag env "emit")
    (let ((dest (eb-val env "emit")))
      (eb-set env "project-out" dest)
      (if (eb-dir dest)
        (progn
          (require (es-exported env dest) "Existing project changed. Compile the edited project directly.")
          (eb-set env "emit" ""))
        (progn
          (eb-mkdir (eb-parent dest))
          (eb-set env "emit" (es-assembly env dest (eb-hash (cat "project" (eb-val env "source-key"))))))))))
(defun es-finalize-project ((env node) (units node)) unit
  (when (eb-flag env "emit")
    (let ((temp (eb-val env "emit")) (dest (eb-val env "project-out")))
      (ex-export env units)
      (eb-save (eb-in env "work" "exported") (eb-pair dest (es-tree-key temp)))
      (eb-op "rename-new" (eb-pair temp dest))
      (eb-unlink (es-stage-record env dest))
      (eb-log (cat "Exported editable sources: " dest)))))
; Record a complete tree digest only on a signing failure. A successful
; signature provides the resource seal, so the ordinary path doesn't hash
; the entire staged app an extra time.
(defun es-signing-key ((env node) (app str)) str
  (cat "sign " (eb-hash (cat (es-build-key env) (es-tree-key app)))))
; These non-Mach-O files live in nested code directories. Their
; signatures are extended attributes, so restore them on data-only copies.
(defun es-sign-data ((env node) (app str)) unit
  (let* ((parts (eb-words "MacOS/libexec/rcs2log MacOS/libexec/Emacs.pdmp"))
         (version (es-abi (get (eb-split (read-file (eb-in env "work" "captured")) 10) 1))))
    (put parts (cat3 "Frameworks/native-lisp/" version "/lispect/inline.dat"))
    (each parts (lambda ((part node)) unit
      (let ((path (eb-path (eb-path app "Contents") (tag part))))
        (require (eb-file path) (cat "Missing nested file: " path))
        (eb-exec (er-sign-command path true)))))))
(defun es-sign ((env node) (app str) (pending str) (header str)) unit
  (es-sign-data env app)
  (let ((reply (run-process (er-sign-command app true) "")))
    (unless (= (tag reply) "0")
      (eb-save pending (eb-pair header (es-signing-key env app)))
      (eb-log (get reply 1)) (error "Signing failed. The complete staged application was retained."))
    (eb-save pending (eb-pair header (es-delivery-id env app)))))
; Register the private staging directory before copying the first
; resource. A retry checks files individually and continues in place.
(defun es-stage-record ((env node) (dest str)) str
  (eb-in env "work" (cat "assembling-" (eb-hash dest))))
(defun es-stage-path ((dest str) (stage str)) bool
  (and (= (eb-parent stage) (eb-parent dest)) (begins (eb-base stage) ".lispect-install.")))
(defun es-app-token ((env node)) str
  (eb-hash (cat (es-build-key env) (eb-sha (eb-in env "work" "captured")))))
(defun es-assembly ((env node) (dest str) (token str)) str
  (let* ((path (es-stage-record env dest))
         (record (if (eb-file path) (eb-split (read-file path) 10) (node ""))))
    (unless (eb-missing path)
      (require (and (= (size record) 2) (es-stage-path dest (get record 1))
                    (or (eb-dir (get record 1)) (eb-missing (get record 1))))
               "Changed or redirected installation staging directory"))
    (if (and (= (size record) 2) (= (get record 0) token) (eb-dir (get record 1))) (get record 1)
      (let ((dir (console "make-temp-directory" (eb-path (eb-parent dest) ".lispect-install"))))
        (if (eb-missing path) (eb-write path (eb-pair token dir)) (eb-save path (eb-pair token dir)))
        dir))))
(defun es-close-stage ((env node) (dest str) (stage str)) unit
  (eb-unlink (es-stage-record env dest))
  (eb-op "remove-directory" stage))
(defun es-publish ((env node)) unit
  (let* ((dest (eb-val env "out")) (parent (eb-parent dest)) (pending (eb-in env "work" "pending-app"))
         (stored (if (eb-file pending) (eb-split (read-file pending) 10) (node ""))))
    (eb-mkdir parent)
    (let* ((reuse (and (= (size stored) 3) (= (get stored 0) dest)))
           (stage (if reuse (get stored 1)
                    (es-assembly env dest (es-app-token env))))
           (app (eb-path stage (eb-base dest))))
      (require (and (es-stage-path dest stage) (eb-dir stage)) "Unexpected installation staging directory")
      (cond
        ((not reuse)
         (er-build-app env app)
         (es-sign env app pending (eb-pair dest stage)))
        ((begins (get stored 2) "sign ")
         (require (and (eb-dir app) (= (get stored 2) (es-signing-key env app))) "Changed unsigned application")
         (es-sign env app pending (eb-pair dest stage)))
        (else
         (require (and (eb-dir app) (= (get stored 2) (es-delivery-id env app))) "Changed staged app")))
      (er-audit env app)
      (require (and (= (eb-val env "source-key") (es-source-key env))
                    (= (eb-val env "program-key") (es-program-key env))
                    (= (eb-val env "compiler-key") (eb-compiler-key env))) "Input files changed during compilation")
      (es-note-install env dest app)
      (eb-op "rename-new" (eb-pair app dest))
      (er-startup env dest)
      (eb-unlink pending)
      (es-close-stage env dest stage)
      (eb-log (cat "Installed and verified " dest)))))
; A new location does not change any program input. Preserve the
; signature and the dump of the completed application. Verify the copy
; before executing any of its code and repeat startup after relocation.
(defun es-copy-install ((env node) (previous str) (dest str)) unit
  (let ((parent (eb-parent dest)))
    (eb-mkdir parent)
    (let* ((stage (es-assembly env dest (es-delivery-id env previous)))
           (temp (eb-path stage (eb-base dest))) (bin (eb-path temp "Contents/MacOS")))
      (eb-log (cat "Reusing signed application " previous))
      (er-copy-tree previous temp)
      (each (eb-words "Emacs bin/emacsclient bin/ebrowse bin/etags libexec/hexl libexec/movemail libexec/rcs2log")
        (lambda ((n node)) unit (eb-op "make-executable" (eb-path bin (tag n)))))
      (require (= (es-application-id temp) (es-application-id previous)) "Changed application copy")
      (es-sign-data env temp)
      (er-startup env temp)
      (es-note-install env dest temp)
      (eb-op "rename-new" (eb-pair temp dest))
      (er-startup env dest)
      (es-close-stage env dest stage)
      (eb-log (cat "Installed and verified " dest)))))
(defun es-pending ((env node) (dest str)) bool
  (let ((path (eb-in env "work" "pending-app")))
    (if (or (= dest "") (not (eb-file path)) (not (begins (read-file path) (eb-pair dest "")))) false
      (let* ((stored (eb-split (read-file path) 10)) (stage (get stored 1))
             (record (es-stage-record env dest)))
        (require (and (= (size stored) 3) (es-stage-path dest stage)
                      (or (eb-dir stage) (eb-missing stage))) "Invalid pending application")
        (let ((assembly (if (eb-file record) (eb-split (read-file record) 10) (node "")))
              (app (eb-path stage (eb-base dest))))
          (require (and (= (size assembly) 2) (= (get assembly 1) stage))
                   "Inconsistent installation staging records")
          (require (or (eb-dir app) (eb-missing app)) "Invalid staged application")
          (if (and (eb-dir app) (= (get assembly 0) (es-app-token env))) true
            (progn
              (eb-log (if (eb-missing app) "Staged application missing. Reassembling from the build cache."
                        "Staged application uses different build inputs. Starting a new assembly."))
              ; Preserve the old stage and any files it still contains.
              (eb-unlink path) (eb-unlink record) false)))))))
(defun es-resume-audit ((env node)) unit
  (let* ((data (eb-split (read-file (eb-in env "work" "captured")) 10)) (version (get data 1)))
    (eb-set env "version" (es-abi version))
    (eb-log "Resuming final signature and application checks")
    (es-publish env)))
(defun es-route ((env node) (dest str)) str
  (cond
    ((and (= dest "") (not (eb-flag env "emit"))) "exported")
    ((and (/= dest "") (es-installed env dest)) "verify")
    ((and (/= dest "") (es-claim env "installed" dest))
     (error "Existing app changed or uses different build inputs. Choose a new .app output.") "")
    ((or (eb-flag env "verify-install") (and (/= dest "") (not (eb-missing dest))))
     (error "Choose a new .app output. Existing apps are preserved.") "")
    ((es-pending env dest) "audit")
    ((and (/= dest "") (not (eb-flag env "emit"))
          (let ((old (es-previous env)))
            (if (= old "") false (progn (eb-set env "copy-from" old) true)))) "copy")
    (else "compile")))
(defun es-compile ((env node) (units node)) unit
  (eb-open env)
  (es-source env)
  (eb-set env "compiler-key" (eb-compiler-key env))
  (es-start-project env)
  (when (and (eb-flag env "emit") (es-ready env "inputs"))
    (eb-prepare-tools env "emacs")
    (es-tables env)
    (es-finalize-project env units)
    (eb-set env "emit" ""))
  (let* ((dest (eb-val env "out")) (route (es-route env dest)))
    (cond
      ((= route "exported") (eb-log (cat "Verified editable project: " (eb-val env "project-out"))))
      ((= route "verify") (er-startup env dest) (eb-log (cat "Already installed and verified " dest)))
      ((= route "audit") (es-resume-audit env))
      ((= route "copy") (es-copy-install env (eb-val env "copy-from") dest))
      (else
       (eb-prepare env)
       (eb-native env units)
       (es-tables env)
       (es-finalize-project env units)
       (when (/= dest "") (es-code env) (es-publish env))))))
(defun es-main () unit
  (if (or (< (argc) 3) (= (arg 2) "--help") (= (arg 2) "-h"))
    (progn (eb-usage) (require (>= (argc) 3) "Missing source directory"))
    (let* ((env (eb-options)) (units (eb-units env)))
      (when (and (not (eb-flag env "--plan")) (not (eb-flag env "emit"))
                 (not (eb-flag env "project")) (eb-flag env "out")
                 (es-claim env "installed" (eb-val env "out")))
        (eb-set env "verify-install" "yes"))
      (eb-probe env units)
      (when (eb-flag env "project") (ex-validate env units))
      (when (and (eb-flag env "emit") (not (eb-missing (eb-val env "emit"))))
        (require (es-claim env "exported" (eb-val env "emit")) "Choose a new Lispect project directory"))
      (when (and (eb-flag env "out") (not (eb-missing (eb-val env "out"))))
        (require (es-claim env "installed" (eb-val env "out")) "Choose a new .app output. Existing apps are preserved."))
      (if (eb-flag env "--plan")
        (print "Plan only. No project files, compiler tools, or applications were written.")
        (es-compile env units)))))
(es-main)
