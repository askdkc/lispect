; Resolve archive members from the external symbol records. The
; planner never parses instructions or relocations. It computes the
; same transitive closure as lk-extract, including archive precedence.
(defun ea-index-symbols ((path str) (hex str) (digest str)) node
  (let* ((out (two path (node "") (node ""))) (header (+ 128 (* 80 (lk-word hex 96))))
         (start (lk-word hex (+ header 8))) (n (lk-word hex (+ header 12)))
         (strs (lk-word hex (+ header 16))) (len (lk-word hex (+ header 20))))
    (require (and (= (lk-word hex 0) 4277009103) (= (lk-word hex 12) 1)
                  (= (lk-word hex header) 2) (= (+ start (* 16 n)) strs)
                  (= (+ strs len) (mo-n hex))) (cat "Malformed symbol table: " path))
    (fold (i 0 n) (k 0)
      (let* ((off (+ start (* 16 i))) (kind (lk-byte hex (+ off 4))))
        (unless (= kind 14)
          (let ((offset (lk-word hex off)))
            (require (and (< offset len) (or (= kind 1) (= kind 15) (= kind 31)))
                     "Invalid external symbol")
            (put (at out (if (= kind 1) 1 0)) (lk-string hex (+ strs offset) (- len offset))))) 0))
    (put out digest)
    out))
; Index the same bytes used to verify a cache hit or write a receipt.
; Only the symbol names and a digest remain live after the object check.
(defun ea-archive () node
  (let ((index (two "archive" (name-table 1024) (name-table 1024)))) (put index "") index))
(defun ea-work-index ((env node)) node
  (let ((entry (lookup env "object-index")))
    (if (found entry) (at entry 0)
      (let ((index (ea-archive)))
        (push! env (one "object-index" (share index))) index))))
(defun ea-check-object ((env node) (path str) (key str) (new bool)) bool
  (let* ((stamp (cat path ".id")) (record (if (or new (not (eb-file stamp))) "" (read-file stamp))))
    (and (or new (and (= (bytes record) 129) (= (slice record 0 64) key) (eb-file path)))
         (let* ((hex (console "read-hex" path)) (digest (console "hex-sha256" hex)))
           (and (or new (= (eb-tail record 65) digest))
                (progn
                  (name-insert (at (ea-work-index env) 0) (ea-index-symbols path hex digest))
                  (when new (eb-save stamp (eb-pair key digest))) true))))))
(defun ea-commit-object ((env node) (path str) (key str)) unit
  (require (ea-check-object env path key true) (cat "Missing built object: " path)))
(defun ea-index-member ((index node) (path str) (archive bool)) node
  (let ((unit0 (named-lookup (at index 0) path)))
    (require (found unit0) (cat "Object missing from build index: " path))
    (when archive
      (each (at unit0 0) (lambda ((sym node)) unit
        (unless (found (named-lookup (at index 1) (tag sym)))
          (name-insert (at index 1) (one (tag sym) (share unit0)))))))
    unit0))
(defun ea-provide ((units node) (defined node) (unit0 node)) unit
  (each (at unit0 0) (lambda ((sym node)) unit
    (unless (found (named-lookup defined (tag sym))) (name-insert defined sym))))
  (push! units unit0))
(defun ea-dependencies ((index node) (paths node)) node
  (let ((units (node "")) (defined (name-table 8192)) (cursor (iv-num 0)))
    (each paths (lambda ((file node)) unit
      (ea-provide units defined (ea-index-member index (tag file) false))))
    (while (< (pos cursor) (size units))
      (each (at (at units (pos cursor)) 1) (lambda ((name node)) unit
        (let ((provider (named-lookup (at index 1) (tag name))))
          (when (and (found provider) (not (found (named-lookup defined (tag name)))))
            (ea-provide units defined (at provider 0))))))
      (tick cursor))
    units))
(defun ea-link-plan ((env node) (index node) (name str) (paths node)) node
  (let* ((main (= name "temacs")) (files (ea-dependencies index paths))
         (libs (if main (eb-val env "libraries") "lib /usr/lib/libSystem.B.dylib\n"))
         (hashes (node "")) (direct (node "")) (manifest (node "")))
    (when main (put manifest "fingerprint"))
    (fold (i 0 (size files)) (k 0)
      (let ((file (at files i)))
        (put manifest (cat (if (< i (size paths)) "obj " "gnu ") (tag file)))
        (when (< i (size paths)) (put direct (get file 2)))
        (put hashes (get file 2)) 0))
    ; Recognize receipts from before selective archive extraction without
    ; making existing workspaces relink once to change the key format.
    (add (two name (node (eb-hash (cat4 (eb-val env "tool-link") name (join hashes "") libs)))
                   (node (cat (eb-text manifest) libs)))
         (node (eb-hash (cat4 (eb-val env "tool-link") (join direct "") (get index 2) libs))))))
(defun ea-link-plans ((env node) (units node)) node
  (let* ((members (eb-objects env units "gnu/")) (index (ea-work-index env)) (all (node "")) (plans (node ""))
         (core (one "" (node (eb-in env "objects" "core/core.o")))))
    (each members (lambda ((file node)) unit
      (put all (get (ea-index-member index (tag file) true) 2))))
    (set-tag! (at index 2) (eb-hash (join all "")))
    (eb-all core (eb-objects env units "core/"))
    (each (eb-words "lispect-port.o lispect-posix.o lispect-primitives.o lispect-sort.o")
      (lambda ((n node)) unit (put core (eb-in env "objects" (cat "core/" (tag n))))))
    (push! plans (ea-link-plan env index "temacs" core))
    (each (eb-words "emacsclient etags ebrowse movemail hexl make-docfile make-fingerprint")
      (lambda ((tool node)) unit
        (let ((objs (one "" (node (eb-in env "objects" (cat3 "helpers/" (tag tool) ".o"))))))
          (when (= (tag tool) "movemail") (put objs (eb-in env "objects" "helpers/pop.o")))
          (push! plans (ea-link-plan env index (tag tool) objs)))))
    plans))
