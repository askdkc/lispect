; Captured definitions retain the exact byte range from their owning
; library. Group by owner as input arrives. Raw .elc bytes are loaded
; only at verification or patch time and never interpreted as text.
(defun ec-fields ((s str) (limit i64) (sep i64)) node
  (let ((out (node "")))
    (let ((p (fold (i 0 limit) (pos0 0)
               (let ((end (eb-start s sep pos0)))
                 (require (< end (bytes s)) "Incomplete capture record")
                 (put out (slice s pos0 end)) (+ end 1)))))
      (put out (eb-tail s p))) out))
(defun ec-pad ((s str) (width i64)) str
  (require (and (<= width 12) (<= (bytes s) width)) "Invalid field width")
  (cat (slice "000000000000" 0 (- width (bytes s))) s))
(defun ec-number ((s str)) i64
  (require (and (> (bytes s) 0) (<= (bytes s) 10)
                (fold (i 0 (bytes s)) (ok true)
                  (and ok (>= (byte-at s i) 48) (<= (byte-at s i) 57)))) "Invalid capture offset")
  (integer s))
(defun ec-raw ((path str)) str (console "read-hex" path))
(defun ec-hex ((s str)) str (console "encode-hex" s))
(defun ec-unhex ((s str)) str (console "decode-hex" s))
(defun ec-region ((s str) (start i64) (end i64)) str
  (require (and (>= start 0) (>= end start) (<= end (shr (bytes s) 1))) "Invalid bytecode region")
  (slice s (* 2 start) (* 2 end)))
(defun ec-range ((raw str) (name str) (row node) (field i64)) str
  (let* ((pos0 (ec-number (get row field))) (n (ec-number (get row (+ field 1))))
         (part (ec-region raw pos0 (+ pos0 n))))
    (require (and (> n 0) (= (console "hex-sha256" part) (get row (+ field 2))))
             (cat4 "Bytecode changed in " name " at " (decimal pos0))) part))
(defun ec-library ((env node) (name str)) str
  (eb-relative name)
  (let ((replay (eb-val env (cat "replay/" name))))
    (ec-raw (if (= replay "") (eb-in env "lisp" (cat name "c")) replay))))
(defun ec-macro ((row node)) bool (dialect-suffix (get row 5) " macro)"))
(defun ec-verified ((raw str) (row node)) str
  (let* ((name (get row 0)) (sym (get row 1)) (macro0 (ec-macro row)) (form (get row 6))
         (prefix0 (cat3 "\n(defalias '" sym (if macro0 " '(macro . #[" " #[")))
         (part (ec-range raw name row 2)))
    (require (and (begins part (ec-hex prefix0))
                  (or (= form "nil") (begins form (cat3 (if macro0 "(defmacro " "(defun ") sym " "))))
             (cat4 "Definition mismatch: " name " " sym))
    part))
; Book: file index, files in discovery order, pending copies.
; File: all definitions, initializers, preload binding index, lazy count.
(defun ec-book () node (add (two "book" (name-table 4096) (node "")) (node "")))
(defun ec-file ((book node) (name str)) node
  (let ((prior (named-lookup (at book 0) name)))
    (if (found prior) prior
      (let ((file (two name (node "") (node ""))))
        (eb-relative name)
        (require (dialect-suffix name ".el") (cat "Invalid capture owner: " name))
        (put file "") (put file "0")
        (name-insert (at book 0) (share file))
        (push! (at book 1) (share file)) file))))
(defun ec-parse ((book node) (path str) (init bool)) unit
  (each (eb-rows path) (lambda ((line0 node)) unit
    (unless (= (tag line0) "")
      (let* ((s (tag line0)) (row (if init (eb-split s 9) (ec-fields s 6 9)))
             (name (get row 0)) (file (ec-file book name)))
        (require (>= (size row) (if init 4 7)) "Incomplete capture row")
        (set-tag! row (ec-pad (get row (if init 1 2)) 10))
        (if init (push! (at file 1) row)
          (progn
            (put row "")
            (if (begins (get row 6) "@copy ") (push! (at book 2) row) (push! (at file 0) row)))))))))
(defun ec-resolve ((env node) (book node)) unit
  (each (at book 2) (lambda ((row node)) unit
    (let* ((from (ec-fields (get row 6) 2 32)) (name (get from 2))
           (provider (named-lookup (at book 0) name)) (candidates (node "")))
      (require (and (/= name (get row 0)) (found provider)) (cat "Missing copy provider " name))
      (each (at provider 0) (lambda ((other node)) unit
        (when (and (= (get other 1) (get row 1)) (= (get other 4) (get from 1))
                   (= (get other 5) (get row 5)) (/= (get other 6) "nil"))
          (push! candidates other))))
      (require (= (size candidates) 1) (cat "Missing or ambiguous copied function " (get row 1)))
      (let ((other (at candidates 0)))
        (ec-verified (ec-library env name) other)
        (set-at! row 6 (at other 6))))))
  (each (at book 2) (lambda ((row node)) unit
    (push! (at (ec-file book (get row 0)) 0) row))))
(defun ec-read ((env node) (dir str) (with-init bool)) node
  (let ((book (ec-book)))
    (each (eb-tree dir) (lambda ((p node)) unit
      (when (dialect-suffix (tag p) ".tsv")
        (let ((path (eb-path dir (tag p))))
          (ec-parse book path false)
          (when with-init (ec-parse book (cat path ".init") true))))))
    (ec-resolve env book)
    (set-at! book 1 (eb-sorted (at book 1)))
    book))
(defun ec-candidates ((book node)) node
  (let ((items (node "")))
    (each (at book 1) (lambda ((file node)) unit
      (let ((rows (at file 0)) (names (name-table 256)))
        (each rows (lambda ((row node)) unit
          (unless (= (get row 6) "nil")
            (let* ((sym (get row 1)) (old (named-lookup names sym)))
              (if (found old) (put old "duplicate") (name-insert names (node sym)))))))
        (each rows (lambda ((row node)) unit
          (when (and (/= (get row 6) "nil") (= (size (named-lookup names (get row 1))) 0))
            (push! items row)))))))
    items))
(defun ec-list ((items node)) str
  (let ((out (node "")))
    (fold (i 0 (size items)) (k 0)
      (let ((row (at items i)))
        (put out (cat4 (decimal i) "\t" (get row 0) (cat4 "\t" (get row 1) "\t" (get row 5)))) 0))
    (eb-text out)))
