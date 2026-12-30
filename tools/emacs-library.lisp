; Patching stays in hex so bytecode constants, embedded NUL and
; absolute lazy documentation offsets survive unchanged. Each edit
; must fit its own verified interval, even if the next one has room.
(defun ep-spaces ((n i64)) str
  (require (and (>= n 0) (< n 268435456)) "Invalid library padding")
  (if (< n 16) (slice "20202020202020202020202020202020" 0 (* 2 n))
    (let ((s (ep-spaces (shr n 1)))) (cat3 s s (if (= (rem n 2) 0) "" "20")))))
(defun ep-width ((s str) (n i64)) str
  (let ((length0 (shr (bytes s) 1)))
    (require (and (= (bytes s) (* 2 length0)) (<= length0 n)) "Native dispatch does not fit")
    (cat s (ep-spaces (- n length0)))))
(defun ep-output ((path str) (hex str)) unit
  (eb-mkdir (eb-parent path))
  (let ((tmp (cat path ".new")))
    (eb-unlink tmp)
    (require (= (console "write-hex-new" (eb-pair tmp hex)) (decimal (shr (bytes hex) 1)))
             (cat "Short library output: " path))
    (eb-op "rename" (eb-pair tmp path))))
(defun ep-edit ((edits node) (row node) (field i64) (stub str)) unit
  (let ((n (ec-number (get row (+ field 1)))))
    (push! edits (two (tag row) (iv-num n) (node (ep-width stub n))))))
(defun ep-patch ((raw str) (edits node)) str
  (let ((ordered (eb-sorted edits)) (out (node "")))
    (let ((last (fold (i 0 (size ordered)) (end 0)
                 (let* ((edit (at ordered i)) (start (ec-number (tag edit))))
                   (require (>= start end) "Overlapping library definitions")
                   (put out (ec-region raw end start))
                   (put out (get edit 1)) (+ start (pos (at edit 0)))))))
      (put out (eb-tail raw (* last 2))))
    (let ((patched (join out "")))
      (require (= (bytes raw) (bytes patched)) "Changed lazy documentation offsets") patched)))
(defun ep-doc ((raw str)) str
  (let ((start (ez-find raw (ec-hex "] '(#$ . ") (dt-max 0 (- (bytes raw) 96)))))
    (if (or (< start 0) (not (dialect-suffix raw "2929"))) ")"
      (let* ((tail (ec-unhex (eb-tail raw (+ start 2))))
             (n (slice tail 8 (- (bytes tail) 2))))
        (require (integer? n) "Invalid lazy documentation offset")
        tail))))
(defun ep-stub ((part str) (row node) (loader str) (arg0 str)) str
  (let* ((sym (get row 1)) (end (if (ec-selected row) (ep-doc part) ")"))
         (call (cat4 "(" loader " " (cat3 arg0 ")" end)))
         (s (cat4 "\n(defalias '" sym " " call)) (size0 (ec-number (get row 3))))
    (ec-hex (if (<= (bytes s) size0) s (cat3 "\n(defalias'" sym call)))))
(defun ep-inline ((part str) (name str) (unit0 str) (slot str)) str
  (let ((prefix0 (cat4 (dialect-literal (cat name "c")) " (" unit0 (cat3 " " slot " "))))
    (require (begins part "0a28") "Missing inline definition")
    (cat3 (ec-hex prefix0) (eb-tail part 4) "0a")))
(defun ep-string-end ((s str) (i i64)) i64
  (require (< i (bytes s)) "Unterminated initializer instructions")
  (let ((c (slice s i (+ i 2))))
    (cond ((= c "22") (+ i 2)) ((= c "5c") (ep-string-end s (+ i 4)))
          (else (ep-string-end s (+ i 2))))))
(defun ep-packet ((part str) (unit0 str) (slot str)) str
  (let* ((token (ec-hex "(byte-code \"")) (start (ez-find part token 0)))
    (require (and (>= start 2) (or (= start 2) (begins part (ec-hex "\n(defvar "))
                                        (begins part (ec-hex "\n(defconst "))))
             "Unexpected initializer packet layout")
    (let* ((end (ep-string-end part (+ start (bytes token))))
           (prefix0 (ec-hex (cat4 "(lispect--b " unit0 " " (cat slot " "))))
           (n (- (+ end 2) start))
           (code (if (= (bytes prefix0) (+ n 2)) (eb-cut prefix0 2) prefix0)))
      (require (and (= (slice part end (+ end 4)) "205b") (begins part "0a"))
               "Invalid initializer constant vector")
      (cat3 (slice part 0 start) (ep-width code (shr n 1)) (eb-tail part (+ end 2))))))
(defun ep-columns ((row node) (field i64)) str (cat3 (get row field) "\t" (get row (+ 1 field))))
(defun ep-manifest ((name str) (sym str) (unit0 str) (slot str) (pos0 str) (signature str)) str
  (cat4 name "\t" sym (cat4 "\t" unit0 "\t" (cat4 slot "\t" pos0 (cat "\t" signature)))))
(defun ep-initializers ((file node) (raw str) (edits node) (state0 node)) unit
  (let ((manifest (at state0 1)) (forms (at state0 2)) (first (pos (at state0 0))))
    (each (at file 1) (lambda ((row node)) unit
      (let* ((part (ec-range raw (tag file) row 1)) (n (size manifest))
             (unit0 (decimal (+ first (/ n 100)))) (slot (decimal (rem n 100)))
             (sym (cat4 "lispect--init-" unit0 "-" slot)))
        (ep-edit edits row 1 (ep-packet part unit0 slot))
        (when (= (rem n 100) 0) (push! forms (node unit0)))
        (put (at forms (/ n 100)) (cat4 "(defun " sym " (lp-pool) " (cat (get row 4) ")")))
        (put manifest (ep-manifest (tag file) sym unit0 slot (ep-columns row 1) "((1 . 1) nil nil)")))))))
; State: first initializer unit, initializer manifest and forms, lazy
; and reload manifests, inline data, providers, inline cache, next unit.
(defun ep-state ((book node)) node
  (let* ((files (at book 1))
         (first (fold (i 0 (size files)) (n 0) (+ n (/ (+ 99 (pos (at (at files i) 3))) 100))))
         (out (one "patch" (iv-num first))))
    (fold (i 1 6) (k 0) (put out "") 0)
    (push! out (ec-providers book)) (push! out (name-table 1024)) (put out "0") out))
(defun ep-definitions ((file node) (raw str) (edits node) (state0 node)) node
  (let ((accepted (node "")) (name (tag file)) (base (pos (at state0 8)))
        (opts (if (> (pos (at file 3)) 0) (ec-optimizers raw) (name-table 1))))
    (each (at file 0) (lambda ((row node)) unit
      (cond
        ((ec-selected row)
         (let ((part (ec-verified raw row)) (idx (get row 7)))
           (ep-edit edits row 2 (ep-stub part row "lispect--p" idx))
           (put (at state0 4) (cat4 (ep-columns row 0) "\t" idx
                                  (cat4 "\t" (ep-columns row 2) "\t" (get row 4))))))
        ((ec-lazy row)
         (let* ((part (ec-verified raw row)) (sym (get row 1))
                (unit0 (decimal (+ base (/ (size accepted) 100)))) (slot (decimal (rem (size accepted) 100)))
                (loader (if (ec-macro row) "lispect--macro" "lispect--fn")))
           (ep-edit edits row 2 (ep-stub part row loader (cat3 unit0 " " slot)))
           (when (and (not (ec-macro row)) (found (named-lookup opts sym)))
             (put (at state0 5) (ep-inline part name unit0 slot)))
           (push! accepted (at row 6))
           (put (at state0 3) (ep-manifest name sym unit0 slot (ep-columns row 2) (get row 5)))))
        (else (progn0)))))
    (require (= (size accepted) (pos (at file 3))) "Unexpected number of library definitions")
    accepted))
(defun ep-library ((env node) (file node) (state0 node)) unit
  (let* ((name (tag file)) (dir (eb-in env "work" "libraries")) (raw (ec-library env name))
         (edits (node "")) (forms (ep-definitions file raw edits state0))
         (imports (if (> (size forms) 0) (ec-imports env (at state0 6) name) (node ""))))
    (fold (i 0 (/ (+ (size forms) 99) 100)) (k 0)
      (let* ((group (eb-sub forms (* i 100) (dt-min (size forms) (* 100 (+ i 1)))))
             (part (cat "lib-" (get state0 8))) (private (eb-path dir (cat part ".inline.el")))
             (inline0 (ec-library-inlines env imports (at state0 7) group raw)))
        (ec-save-group dir part group)
        (if (= inline0 "") (eb-unlink private) (eb-save private inline0))
        (tick (at state0 8)) 0))
    (ep-initializers file raw edits state0)
    (when (> (size edits) 0)
      (ep-output (eb-in env "work" (cat3 "library-patches/" name "c")) (ep-patch raw edits)))))
(defun ep-libraries ((env node) (book node)) i64
  (let* ((dir (eb-in env "work" "libraries")) (state0 (ep-state book))
         (n (ei-initializers env book)))
    (eb-log (cat "Lowered initialization packets: " (decimal n)))
    (eb-mkdir dir)
    (each (at book 1) (lambda ((file node)) unit
      (when (> (+ (size (at file 0)) (size (at file 1))) 0) (ep-library env file state0))))
    (require (and (= (get state0 8) (get state0 0)) (> n 0) (= n (size (at state0 1))))
             "Incomplete initialization or function coverage")
    (each (at state0 2) (lambda ((group node)) unit (ec-save-group dir (cat "lib-" (tag group)) group)))
    (eb-save (eb-in env "work" "initializers.tsv") (eb-text (at state0 1)))
    (eb-save (eb-in env "work" "libraries.tsv") (eb-text (at state0 3)))
    (eb-save (eb-in env "work" "reloads.tsv") (eb-text (at state0 4)))
    (ep-output (eb-path (ec-native-root env) "lispect/inline.dat") (join (at state0 5) ""))
    (eb-log (cat4 "Library definitions: " (decimal (size (at state0 3)))
                  ", preload bindings: " (decimal (size (at state0 4)))))
    (+ (pos (at state0 0)) (size (at state0 2)))))
