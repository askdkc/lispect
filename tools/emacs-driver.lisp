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
(defun es-assembly ((env node) (dest str) (kind str)) str
  (let* ((control (eb-val env "cleanup")) (record (eb-path control kind)))
    (require (and (begins control "/") (begins (eb-base control) "lispect-cleanup.")
                  (eb-dir control) (eb-missing record))
             "Missing private staging registration")
    (let* ((token (eb-tail (eb-base control) (bytes "lispect-cleanup.")))
           (prefix (eb-path (eb-parent dest) (cat ".lispect-install." token)))
           (stage (console "make-temp-directory" prefix)))
      (unless (= (console "symlink-new" (eb-pair stage record)) "0")
        (eb-op "remove-directory" stage)
        (error "Cannot register temporary staging directory"))
      (eb-log (cat "Temporary staging directory: " stage))
      (eb-log (cat "Final output: " dest))
      stage)))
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
          (eb-set env "emit" (es-assembly env dest "project")))))))
(defun es-finalize-project ((env node) (units node)) unit
  (when (eb-flag env "emit")
    (let ((temp (eb-val env "emit")) (dest (eb-val env "project-out")))
      (ex-export env units)
      (eb-save (eb-in env "work" "exported") (eb-pair dest (es-tree-key temp)))
      (eb-op "rename-new" (eb-pair temp dest))
      (eb-unlink (eb-in env "cleanup" "project"))
      (eb-log (cat "Exported editable sources: " dest)))))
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
(defun es-finish-install ((env node) (dest str) (app str)) unit
  (if (eb-flag env "replace-id")
    (progn
      ; The verified candidate and the installed app are on the same
      ; volume. After the swap the normal stage cleanup retires the old
      ; tree. Never unlink the live destination, even on a failed build.
      (er-startup env app)
      (require (and (es-claim env "installed" dest)
                    (= (es-application-id dest) (eb-val env "replace-id")))
               "Installed application changed during rebuild")
      (eb-exec (er-sign-command dest false))
      (eb-op "rename-swap" (eb-pair app dest))
      (es-note-install env dest dest))
    (progn
      (es-note-install env dest app)
      (eb-op "rename-new" (eb-pair app dest))
      (eb-op "remove-directory" (eb-parent app))
      (eb-unlink (eb-in env "cleanup" "app"))))
  (er-startup env dest)
  (eb-log (cat "Installed and verified: " dest)))
(defun es-publish ((env node)) unit
  (let ((dest (eb-val env "out")))
    (eb-mkdir (eb-parent dest))
    (let* ((stage (es-assembly env dest "app")) (app (eb-path stage (eb-base dest))))
      (er-build-app env app)
      (es-sign-data env app)
      (eb-exec (er-sign-command app true))
      (er-audit env app)
      (require (and (= (eb-val env "source-key") (es-source-key env))
                    (= (eb-val env "program-key") (es-program-key env))
                    (= (eb-val env "compiler-key") (eb-compiler-key env))) "Input files changed during compilation")
      (es-finish-install env dest app))))
; A new location does not change any program input. Preserve the
; signature and the dump of the completed application. Verify the copy
; before executing any of its code and repeat startup after relocation.
(defun es-copy-install ((env node) (previous str) (dest str)) unit
  (let ((parent (eb-parent dest)))
    (eb-mkdir parent)
    (let* ((stage (es-assembly env dest "app"))
           (temp (eb-path stage (eb-base dest))) (bin (eb-path temp "Contents/MacOS")))
      (eb-log (cat "Reusing signed application " previous))
      (er-copy-tree previous temp)
      (each (eb-words "Emacs bin/emacsclient bin/ebrowse bin/etags libexec/hexl libexec/movemail libexec/rcs2log")
        (lambda ((n node)) unit (eb-op "make-executable" (eb-path bin (tag n)))))
      (require (= (es-application-id temp) (es-application-id previous)) "Changed application copy")
      (es-sign-data env temp)
      (er-startup env temp)
      (es-finish-install env dest temp))))
(defun es-route ((env node) (dest str)) str
  (cond
    ((and (= dest "") (not (eb-flag env "emit"))) "exported")
    ((and (/= dest "") (es-installed env dest)) "verify")
    ((and (/= dest "") (eb-flag env "--replace") (es-claim env "installed" dest))
     (eb-exec (er-sign-command dest false))
     (eb-set env "replace-id" (es-application-id dest))
     "compile")
    ((and (/= dest "") (es-claim env "installed" dest))
     (error "Existing app changed or uses different build inputs. Choose a new .app output.") "")
    ((or (eb-flag env "verify-install") (and (/= dest "") (not (eb-missing dest))))
     (error "Choose a new .app output. Existing apps are preserved.") "")
    ((and (/= dest "") (not (eb-flag env "emit"))
          (let ((old (es-previous env)))
            (if (= old "") false (progn (eb-set env "copy-from" old) true)))) "copy")
    (else "compile")))
(defun es-compile ((env node) (units node)) unit
  (eb-set env "cleanup" (console "environment" "LISPECT_CLEANUP_DIR"))
  (eb-op "unset-environment" "LISPECT_CLEANUP_DIR")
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
      (when (and (not (eb-flag env "--plan")) (not (eb-flag env "--replace")) (not (eb-flag env "emit"))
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
