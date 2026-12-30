; The checked-in native program is source, not a collection of objects.
; Select it only for the translation inputs it was ported from. In an
; explicit Lispect project the user's edited modules are authoritative.
(defun eb-units ((env node)) node
  (let ((out (node "")) (seen (name-table 256)))
    (each (eb-rows (eb-in env "ports" "units")) (lambda ((line0 node)) unit
      (let* ((fields (eb-split (tag line0) 32)) (lp (get fields 0)) (src (get fields 1))
             (object (cat (eb-cut lp 5) ".o")))
        (eb-relative lp) (eb-relative src)
        (require (and (= (size fields) 3) (dialect-suffix lp ".lisp")
                      (or (begins lp "core/") (begins lp "gnu/") (begins lp "helpers/"))
                      (not (found (named-lookup seen object)))) (cat "Invalid unit " lp))
        (name-insert seen (node object))
        (set-tag! fields object) (push! out fields))))
    (require (= (size out) 177) "Incomplete Emacs 31.1.90 native port")
    out))
(defun eb-probe ((env node) (units node)) unit
  (let ((project (eb-flag env "project")) (bad (node "")))
    (if project
      (each (eb-words "elisp.txt bytecode.txt core.lisp posix.lisp primitives.lisp")
        (lambda ((n node)) unit
          (unless (eb-file (eb-in env "native" (tag n))) (put bad (tag n)))))
      (progn
        (each (eb-rows (eb-in env "ports" "sources")) (lambda ((row node)) unit
          (let* ((parts (eb-split (tag row) 32)) (name (get parts 0)))
            (eb-relative name)
            (unless (eb-check (eb-in env "source" name) (get parts 1)) (put bad name)))))
        (each (eb-words "lisp/loadup.el lisp/ldefs-boot.el lisp/font-lock.el configure.ac
                         admin/unidata/UnicodeData.txt admin/unidata/unidata-gen.el
                         lisp/emacs-lisp/loaddefs-gen.el leim/SKK-DIC/SKK-JISYO.L
                         nextstep/Cocoa/Emacs.base/Contents/PkgInfo nextstep/templates/Info.plist.in")
          (lambda ((n node)) unit
            (unless (eb-file (eb-in env "source" (tag n))) (put bad (tag n)))))))
    (when (> (size bad) 0)
      (error (cat "Missing or changed source for the Emacs 31.1.90 port: " (join bad ", "))))
    ; On a verification-only visit the executable, its sealed libraries
    ; and the recorded inputs are the artifacts under test. The compiler
    ; will read the port and the packaging libraries only for a build.
    (if (eb-flag env "verify-install") (print "Checking the installed application")
      (progn
        (each units (lambda ((row node)) unit
          (let ((path (eb-in env "native" (get row 0))))
            (require (if project (eb-file path) (eb-check path (get row 2))) (cat "Invalid port: " path)))))
        (eb-set env "libraries" (ed-libraries env))
        (print (if (ed-installed env) "Runtime: packaged Darwin libraries" "Runtime: local development libraries"))))
    (print (cat "Source: " (eb-val env "source")))
    (print (cat "Build cache: " (eb-val env "work")))
    (when (eb-flag env "emit") (print (cat "Lispect project: " (eb-val env "emit"))))
    (when (eb-flag env "out") (print (cat "Final output: " (eb-val env "out"))))
    (print (cat3 "Native inputs: " (decimal (size units)) " Lispect modules and five port objects"))
    (print (cat "Elisp inputs: " (if project "Lispect modules" "source checkout")))
    (print "Bootstrap: Lispect ARM64, no installed Emacs")))
; Exported arrays precede functions in the native dialect. Scan only
; declaration lines. A consumer depends on its provider's element type,
; length and mutability, not the unrelated contents of its functions.
(defun eb-array ((line0 str) (offers node) (needs node)) unit
  (let* ((d (at (read-all line0) 0)) (ty (at d 3)))
    (when (= (tag ty) "\"")
      (let ((type0 (get ty 0)) (name (get (at d 1) 0)) (attr (get (at d 4) 0)))
        (when (or (begins type0 "[") (begins type0 "<"))
          (cond
            ((and (begins attr "external") (or (= type0 "[0 x i8]") (= type0 "[0 x ptr]")))
             (put needs name))
            ((or (= attr "") (= attr "unnamed_addr") (= attr "local_unnamed_addr"))
             (let ((old (named-lookup offers name)))
               (if (found old) (put old "ambiguous")
                 (name-insert offers (one name (node (cat4 "(provided-array " (get d 2) " "
                                                        (cat (dialect-literal type0) ")"))))))))
            (else (progn0))))))))
(defun eb-arrays ((env node) (units node)) node
  (let ((offers (name-table 512)) (deps (node "")) (out (node "")))
    (each units (lambda ((row node)) unit
      (when (begins (tag row) "core/")
        (let* ((path (eb-in env "native" (get row 0))) (s (read-file path))
               (needs (node (tag row))) (p (iv-num 0)))
          (while (< (pos p) (bytes s))
            (let* ((i (pos p)) (end (eb-start s 10 i)) (line0 (slice s i end)))
              (cond
                ((begins line0 "(native ") (move p (bytes s)))
                (else
                  (when (begins line0 "(global ") (eb-array line0 offers needs))
                  (move p (+ end 1))))))
          (when (> (size needs) 0) (push! deps needs))))))
    (each deps (lambda ((needs node)) unit
      (let ((types (node "")))
        (each needs (lambda ((name node)) unit
          (let ((entry (named-lookup offers (tag name))))
            (when (found entry)
              (require (= (size entry) 1) (cat "Ambiguous array provider: " (tag name)))
              (put types (cat4 "(" (dialect-literal (tag name)) " " (cat (get entry 0) ")")))))))
        (when (> (size types) 0) (eb-set out (tag needs) (join types " "))))))
    out))
(defun eb-build-units ((env node) (units node)) unit
  (let ((meta (eb-arrays env units)) (tasks (node "")) (obj (eb-tool env "object"))
        (dispatch (eb-in env "runtime" "closure-dispatch.lisp")))
    (each (eb-words "core helpers gnu") (lambda ((d node)) unit
      (eb-mkdir (eb-in env "objects" (tag d)))
      (eb-mkdir (eb-in env "logs" (tag d)))))
    (each units (lambda ((row node)) unit
      (let* ((name (tag row)) (source0 (eb-in env "native" (get row 0)))
             (hash (if (eb-flag env "project") (eb-sha source0) (get row 2)))
             (edge (= name "core/eval.o")) (arrays (eb-val meta name))
             (key (eb-hash (cat4 (eb-val env "tool-object") hash (if edge (eb-sha dispatch) "") arrays)))
             (out (eb-in env "objects" name)))
        (unless (ea-check-object env out key false)
          (let* ((cmd (two obj (node "--unit") (node source0)))
                 (job (two (eb-in env "logs" (cat name ".log")) (node out) (node key))))
            (put cmd out)
            (when (or edge (/= arrays "")) (put cmd (if edge dispatch "-")))
            (when (/= arrays "") (put cmd arrays))
            (push! job cmd) (push! tasks job))))))
    (eb-log (cat4 "Native modules reused: " (decimal (- (size units) (size tasks)))
                  ", to compile: " (decimal (size tasks))))
    (eb-pool (eb-level env) tasks
      (lambda ((task node)) node (eb-unlink (get task 0)) (at task 2))
      (lambda ((task node)) unit (ea-commit-object env (get task 0) (get task 1))))))
