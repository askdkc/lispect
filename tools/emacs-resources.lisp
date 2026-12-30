; Bundle resources for the same release as the checked native port.
; The installed module API is expanded from the supplied header fragments.
(defun er-replace ((s str) (pattern str) (replacement str)) str
  (let ((p (iv-num 0)) (out (node "")))
    (while (< (pos p) (bytes s))
      (let ((at0 (eb-find s pattern (pos p))))
        (if (< at0 0) (progn (put out (eb-tail s (pos p))) (move p (bytes s)))
          (progn (put out (slice s (pos p) at0)) (put out replacement)
                 (move p (+ at0 (bytes pattern)))))))
    (join out "")))
(defun er-template ((env node) (name str)) str
  (let ((s (read-file (eb-in env "source" (cat3 "nextstep/templates/" name ".in")))))
    (er-replace (er-replace s "@version@" "31.1.90")
                "@copyright@" "Copyright (C) 2026 Free Software Foundation, Inc.")))
(defun er-header ((env node)) str
  (let ((template (read-file (eb-in env "source" "src/emacs-module.in.h"))))
    (fold (i 25 32) (s (er-replace template "@emacs_major_version@" "31"))
      (let ((path (eb-in env "source" (cat3 "src/module-env-" (decimal i) ".h"))))
        (er-replace s (cat3 "@module_env_snippet_" (decimal i) "@\n") (read-file path))))))
(defun er-info ((env node) (res str)) unit
  (let ((dir (eb-path res "info")) (source0 (eb-val env "source")))
    (eb-mkdir dir)
    (each (eb-rows (eb-in env "ports" "info.sources")) (lambda ((row node)) unit
      (let* ((parts (eb-split (tag row) 32)) (name (get parts 0)))
        (eb-relative name)
        (require (eb-check (eb-path source0 name) (get parts 1)) (cat "Changed Info manual source: " name)))))
    (each (eb-rows (eb-in env "ports" "info.index")) (lambda ((row node)) unit
      (let* ((f (eb-split (tag row) 32)) (name (get f 0)) (rel (get f 1))
             (path (if (= rel "-") (eb-in env "ports" (cat "info/" name)) (eb-path source0 rel))))
        (eb-relative name) (eb-relative rel)
        (require (and (= (eb-base name) name) (eb-check path (get f 2))) (cat "Invalid Info resource " name))
        (eb-sync path (eb-path dir name)))))))
(defun er-man ((env node) (res str)) unit
  (let ((man (eb-path res "man/man1")))
    (eb-mkdir man)
    (each (eb-words "ebrowse emacsclient etags") (lambda ((p node)) unit
      (let ((name (cat (tag p) ".1")))
        (eb-sync (eb-in env "source" (cat "doc/man/" name)) (eb-path man name)))))
    (eb-put-file (eb-path man "emacs.1")
      (er-replace (er-replace (read-file (eb-in env "source" "doc/man/emacs.1.in")) "@version@" "31.1.90")
                  "@PACKAGE_BUGREPORT@" "bug-gnu-emacs@gnu.org"))))
(defun er-program ((from str) (to str)) unit
  (eb-sync from to) (eb-op "make-executable" to))
(defun er-copy-tree ((source0 str) (target str)) unit
  (eb-mkdir target)
  (each (eb-files source0 "") (lambda ((p node)) unit
    (let ((dst (eb-path target (tag p))))
      (eb-mkdir (eb-parent dst)) (eb-sync (eb-path source0 (tag p)) dst)))))
(defun er-resources ((env node) (contents str)) unit
  (let* ((res (eb-path contents "Resources")) (libexec (eb-path contents "MacOS/libexec"))
         (app-base (eb-in env "source" "nextstep/Cocoa/Emacs.base/Contents")))
    (if (eb-flag env "project")
      (progn
        (er-copy-tree (eb-in env "source" "Contents") contents)
        (eb-op "make-executable" (eb-path libexec "rcs2log")))
      (progn
        (eb-mkdir libexec)
        (eb-mkdir (eb-path res "English.lproj"))
        (er-program (eb-in env "source" "lib-src/rcs2log") (eb-path libexec "rcs2log"))
        (eb-sync (eb-path app-base "PkgInfo") (eb-path contents "PkgInfo"))
        (each (eb-words "Credits.html Emacs.icns document.icns") (lambda ((file node)) unit
          (eb-sync (eb-path app-base (cat "Resources/" (tag file))) (eb-path res (tag file)))))
        (eb-put-file (eb-path contents "Info.plist") (er-template env "Info.plist"))
        (eb-put-file (eb-path res "English.lproj/InfoPlist.strings") (er-template env "InfoPlist.strings"))
        (eb-put-file (eb-path res "include/emacs-module.h") (er-header env))
        (er-info env res) (er-man env res)
        (each (eb-words "etc lisp") (lambda ((directory node)) unit
          (each (eb-files (eb-val env "work") (tag directory)) (lambda ((rel node)) unit
            (let ((name (tag rel)))
              (when (or (eb-data-file name) (= name "etc/DOC"))
                (eb-sync (eb-in env "work" name) (eb-path res name))))))))
        (eb-put-file (eb-path res "etc/refcards/emacsver.tex")
          (er-replace (read-file (eb-in env "source" "etc/refcards/emacsver.tex.in"))
                      "@majorversion@" "31"))))
    (eb-mkdir (eb-path res "site-lisp"))))
(defun er-binaries ((env node) (contents str)) unit
  (let ((bin (eb-path contents "MacOS")))
    (eb-mkdir (eb-path bin "bin"))
    (each (eb-words "emacsclient etags ebrowse") (lambda ((name node)) unit
      (er-program (eb-in env "bin" (tag name)) (eb-path bin (cat "bin/" (tag name))))))
    (each (eb-words "hexl movemail") (lambda ((name node)) unit
      (er-program (eb-in env "bin" (tag name)) (eb-path bin (cat "libexec/" (tag name))))))
    (er-program (eb-in env "bin" "temacs") (eb-path bin "Emacs"))))
(defun er-sources ((env node) (res str)) unit
  (each (eb-unique-paths (eb-val env "work") "elisp.txt") (lambda ((row node)) unit
    (let* ((name (tag row)) (src (eb-in env "work" name)) (dest (eb-path res name)))
      (eb-mkdir (eb-parent dest)) (eb-sync src dest))))
  (each (eb-unique-paths (eb-val env "work") "bytecode.txt") (lambda ((row node)) unit
    (let* ((name (cat (tag row) "c")) (patch (eb-in env "work" (cat "library-patches/" name))))
      (eb-sync (if (eb-file patch) patch (eb-in env "lisp" name)) (eb-path res (cat "lisp/" name)))))))
(defun er-native ((env node) (contents str)) unit
  (let* ((from (ec-native-root env)) (to (eb-path contents (cat "Frameworks/native-lisp/" (eb-val env "version"))))
         (n (/ (+ 99 (size (eb-rows (eb-in env "work" "selected.sexp")))) 100))
         (count (size (el-unit-counts env))))
    (eb-mkdir (eb-path to "preloaded")) (eb-mkdir (eb-path to "lispect"))
    (each (eb-words "preloaded/lispect-runtime.eln lispect/inline.dat") (lambda ((name node)) unit
      (eb-sync (eb-path from (tag name)) (eb-path to (tag name)))))
    (fold (i 0 (+ n count)) (k 0)
      (let ((name (if (< i n) (cat3 "preloaded/" (ec-pre-name i) ".eln")
                    (cat3 "lispect/lib-" (decimal (- i n)) ".eln"))))
        (eb-sync (eb-path from name) (eb-path to name)) 0)) (progn0)))
