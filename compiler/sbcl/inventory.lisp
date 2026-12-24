
; This file is linked after the Lispect compiler library. Enumerate the
; actual upstream tree, including unclaimed files. Fail on stale claims.
(defun pm-git ((root str) (args str)) str
  (let ((cmd (two "/usr/bin/git" (node "-C") (node root))))
    (each (read-all args) (lambda ((x node)) unit
      (put cmd (if (= (tag x) "head") "HEAD" (tag x)))))
    (let ((r (run-process cmd "")))
      (require (= (tag r) "0") (cat "cannot read SBCL checkout: " (get r 1)))
      (get r 0))))
(defun pm-module? ((path str)) bool
  (and (or (not (repl-contains path "/")) (begins path "src/")
           (begins path "tools-for-build/") (begins path "contrib/"))
       (or (dialect-suffix path ".lisp") (dialect-suffix path ".lisp-expr")
           (dialect-suffix path ".lsp") (dialect-suffix path ".asd")
           (dialect-suffix path ".c") (dialect-suffix path ".h")
           (dialect-suffix path ".S") (dialect-suffix path ".s")
           (dialect-suffix path ".asm") (dialect-suffix path ".inc")
           (dialect-suffix path ".grovel"))))
(defun pm-state ((code str)) str
  (cond ((= code "complete") "移植済み") ((= code "partial") "部分移植")
        ((= code "local") "Lispect固有実装") (else (progn (error (cat "invalid port state " code)) ""))))
(defun pm-evidence ((path str)) unit
  (require (and (not (begins path "/")) (not (repl-contains path ".."))
                (> (bytes (read-file path)) 0)) (cat "missing evidence " path)))
(defun pm-index ((forms node)) node
  (let ((table (node "modules")))
    (each forms (lambda ((entry node)) unit
      (require (and (= (size entry) 6) (or (= (get entry 3) "checked") (= (get entry 3) "pending")) (= (get entry 5) "\"")) "invalid port record")
      (let ((path (head entry)))
        (require (not (found (lookup table path))) (cat "duplicate module " path))
        (pm-evidence (get entry 2)) (pm-evidence (get entry 4))
        (push! table (one path entry)))))
    table))
(defun pm-row ((path str) (claim node)) str
  (if (not (found claim)) (cat path "\t未移植\t-\t未検証\t-\t-")
    (let* ((fields (at claim 0)) (status (pm-state (get fields 1))))
      (cat4 path "\t" status
        (cat4 "\t" (get fields 2) (if (= (get fields 3) "checked") "\t動作検証済み\t" "\t未検証\t")
              (cat3 (get fields 4) "\t" (get (at fields 5) 0)))))))
(defun pm-inventory ((root str) (manifest str)) unit
  (let* ((rev (repl-trim (pm-git root "rev-parse HEAD")))
         (table (pm-index (read-all (read-file manifest))))
         (rows (node "")) (count (iv-num 0)))
    (require (= rev "deb779f4c2a8997a4d7aae4882e95cb90a718215") "unexpected SBCL revision")
    (each (split-lines (pm-git root "ls-tree -r --name-only HEAD"))
      (lambda ((entry node)) unit
        (when (pm-module? (tag entry))
          (let ((claim (lookup table (tag entry))))
            (when (found claim) (move count (+ (pos count) 1)))
            (put rows (pm-row (tag entry) claim))))))
    (require (= (pos count) (size table)) "port record missing from upstream inventory")
    (require (= (size rows) 1242) "incomplete source inventory")
    (print "SBCL\t移植状態\tLispect\t記載範囲の検証\t検証先\t対応範囲")
    (print (join rows "\n"))))
(pm-inventory (arg 0) (arg 1))
