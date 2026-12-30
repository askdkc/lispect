; Discover inputs in a stable order. No input tree is modified and a
; source symlink is never followed into a pre-existing installation.
(defun eb-hidden ((name str)) bool
  (or (begins name ".") (begins name "#") (begins name "=")
      (dialect-suffix name "~") (dialect-suffix name ".orig") (dialect-suffix name ".rej")))
(defun eb-walk ((base str) (rel str) (out node)) unit
  (let ((dir (eb-path base rel)))
    (require (eb-dir dir) (cat "Expected source directory: " dir))
    (each (eb-tree dir) (lambda ((entry node)) unit
      (unless (eb-hidden (tag entry))
        (let* ((name (eb-path rel (tag entry))) (kind (eb-kind (eb-path base name))))
          (cond ((= kind "directory") (eb-walk base name out))
                ((= kind "file") (put out name))
                (else (error (cat "Unexpected source entry: " name))))))))))
(defun eb-files ((base str) (rel str)) node
  (let ((out (node ""))) (eb-walk base rel out) (eb-sorted out)))
(defun eb-data-file ((n str)) bool
  (if (begins n "lisp/")
    (or (dialect-suffix n ".map") (dialect-suffix n ".dat") (dialect-suffix n ".txt")
        (and (dialect-suffix n ".gz") (not (dialect-suffix n ".el.gz")))
        (= n "lisp/COPYING") (= n "lisp/README") (= n "lisp/term/README"))
    (not (or (begins (eb-base n) "ChangeLog") (dialect-suffix n ".el") (dialect-suffix n ".elc")
             (dialect-suffix n ".eln") (dialect-suffix n ".o") (= n "etc/DOC")
             (and (begins n "etc/refcards/")
                  (or (dialect-suffix n ".aux") (dialect-suffix n ".dvi")
                      (dialect-suffix n ".log") (dialect-suffix n ".in")))))))
(defun eb-indexed ((items node)) node
  (let ((table (name-table (if (> (size items) 512) 4096 512))))
    (each items (lambda ((row node)) unit
      (require (not (found (named-lookup table (tag row)))) (cat "Duplicate entry: " (tag row)))
      (name-insert table row)))
    table))
(defun eb-unique-paths ((base str) (relative str)) node
  (let ((items (eb-rows (eb-path base relative))))
    (each items (lambda ((item node)) unit (eb-relative (tag item))))
    (eb-indexed items) items))
(defun eb-sync ((from str) (to str)) unit
  (eb-mkdir (eb-parent to))
  (if (eb-missing to) (eb-copy from to)
    (require (eb-check to (eb-sha from)) (cat "Changed input or partial copy: " from))))
(defun eb-put-file ((dest str) (content str)) unit
  (eb-mkdir (eb-parent dest))
  (if (eb-missing dest) (eb-write dest content)
    (require (eb-check dest (eb-hash content)) (cat "Changed generated file " dest))))
(defun eb-project-file ((env node) (file str)) str
  (if (eb-flag env "emit")
    (eb-in env "emit" (cat3 "elisp/" (eb-cut file 3) ".lisp")) ""))
(defun eb-file-job ((items node) (from str) (to str) (keep str)) unit
  (eb-mkdir (eb-parent to))
  (unless (= keep "") (eb-mkdir (eb-parent keep)))
  (push! items (two from (node to) (node keep))))
(defun eb-file-batches ((env node) (items node) (name str) (emit bool)) unit
  (let ((tasks (node "")) (limit 32) (action (if emit "emit-lispect" "project-elisp"))
        (inventory (or (= name "sources") (= name "tables") (= name "generated"))))
    (fold (i 0 (/ (+ (size items) (- limit 1)) limit)) (k 0)
      (let* ((file (eb-in env "logs" (cat3 name "-" (decimal i))))
             (job (one (cat file ".log") (node (cat file ".input"))))
             (args (node "")))
        (fold (j (* i limit) (dt-min (size items) (* (+ i 1) limit))) (k0 0)
          (let* ((row (at items j)) (src (tag row)) (dst (get row 0)) (save (get row 1)))
            (eb-no-lf src) (eb-no-lf dst) (eb-no-lf save)
            (unless (= src dst) (eb-unlink dst))
            (unless (= save "") (eb-unlink save))
            (put args src) (put args dst) (put args save) 0))
        (eb-save (get job 0) (eb-text args))
        (push! tasks job) 0))
    (eb-pool (eb-level env) tasks
      (lambda ((task node)) node
        (add (two (eb-tool env "emacs") (node action) (node (if inventory "--inventory" "--files"))) (at task 0)))
      (lambda ((task node)) unit (progn0)))
    (when inventory
      (let ((rows (node "")))
        (each tasks (lambda ((task node)) unit (eb-all rows (eb-rows (tag task)))))
        (require (= (size rows) (size items)) "Missing Elisp conversion records")
        (eb-save (eb-in env "logs" (cat name ".inventory")) (eb-text rows))))))
(defun eb-table-files ((env node)) unit
  (let ((jobs (node "")))
    (each (eb-rows (eb-in env "ports" "tables.sources")) (lambda ((line0 node)) unit
      (let ((fields (eb-split (tag line0) 32)))
        (require (eb-check (eb-in env "source" (get fields 0)) (get fields 1))
                 (cat "Changed Unicode or charset input: " (get fields 0))))))
    (each (eb-rows (eb-in env "ports" "tables.index")) (lambda ((line0 node)) unit
      (let* ((fields (eb-split (tag line0) 32)) (name (get fields 0))
             (src (eb-in env "ports" (cat "tables/" name))))
        (require (and (= name (eb-base name)) (eb-check src (get fields 1))) (cat "Invalid table " name))
        (if (dialect-suffix name ".map") (eb-sync src (eb-in env "work" (cat "etc/charsets/" name)))
          (let* ((rel (cat3 "lisp/international/" (eb-cut name 5) ".el")) (keep (eb-project-file env rel)))
            (unless (= keep "") (eb-sync src keep))
            (eb-file-job jobs src (eb-in env "work" rel) ""))))))
    (eb-file-batches env jobs "tables" false)))
(defun eb-subdirs ((root str)) str
  (let* ((list0 (eb-tree root)) (out (node "")))
    (fold (i 0 (size list0)) (k 0)
      (let ((name (get list0 (- (size list0) (+ 1 i)))))
        (when (and (eb-dir (eb-path root name)) (not (eb-hidden name))
                   (not (or (= name "term") (= name "obsolete") (= name "RCS") (= name "CVS") (= name "Old"))))
          (put out (dialect-literal name))) 0))
    (when (eb-dir (eb-path root "obsolete")) (put out " \"obsolete\""))
    (cat3 ";; In load-path, after this directory should come  -*- lexical-binding: t -*-
;; certain of its subdirectories.  Here we specify them.
(normal-top-level-add-to-load-path '(" (join out " ") "))
;; Local Variables:
;; version-control: never
;; no-byte-compile: t
;; no-update-autoloads: t
;; End:\n")))
(defun eb-doc ((env node)) unit
  (let ((cmd (two (eb-in env "bin" "make-docfile") (node "-d") (node (eb-in env "source" "src")))))
    (eb-all cmd (eb-rows (eb-in env "ports" "machine")))
    (eb-all cmd (eb-rows (eb-in env "ports" "docs")))
    (eb-put-file (eb-in env "work" "etc/DOC") (eb-run cmd ""))))
; Keep path components in their own sort fields. For instance files
; below cedet/ede precede cedet/ede.el in the byte compiler batches.
(defun eb-source-order ((paths node)) node
  (let ((rows (node "")) (out (node "")))
    (each paths (lambda ((p node)) unit
      (let* ((path (tag p)) (dir (if (begins path "lisp/") "0" "1"))
             (order (cat dir (join (eb-split path 47) "\t"))))
        (push! rows (one order p)))))
    (each (eb-sorted rows) (lambda ((x node)) unit (push! out (at x 0))))
    out))
(defun eb-checkout ((env node)) node
  (let* ((src (eb-val env "source")) (work (eb-val env "work")) (inputs (node "")) (jobs (node ""))
         (generated (eb-unique-paths (eb-val env "ports") "generated")) (skip0 (eb-indexed generated)))
    (each (eb-words "lisp etc") (lambda ((dir node)) unit
      (each (eb-files src (tag dir)) (lambda ((file node)) unit
        (let* ((name (tag file)) (from (eb-path src name)) (to (eb-path work name)))
          (cond
            ((found (named-lookup skip0 name)) (progn0))
            ((dialect-suffix name ".el")
             (let ((input (if (= name "lisp/font-lock.el")
                            (let ((temp (eb-path work "font-lock.el")))
                              (eb-save temp (eb-run (two (eb-tool env "core") (node "font-lock") (node from)) ""))
                              temp)
                            from)))
               (put inputs name) (eb-file-job jobs input to (eb-project-file env name))))
            ((eb-data-file name) (eb-sync from to))
            (else (progn0))))))))
    (eb-table-files env)
    (eb-doc env)
    (eb-log (cat "Converting Elisp sources: " (decimal (size jobs))))
    (eb-file-batches env jobs "sources" true)
    (eb-put-file (eb-path work "lisp/subdirs.el") (eb-subdirs (eb-path work "lisp")))
    (eb-put-file (eb-path work "site-lisp/subdirs.el")
                 "(if (fboundp 'normal-top-level-add-subdirs-to-load-path)\n    (normal-top-level-add-subdirs-to-load-path))\n")
    (eb-all inputs generated)
    (eb-source-order inputs)))
