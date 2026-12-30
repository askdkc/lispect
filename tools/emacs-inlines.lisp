; Inline definitions have two independent witnesses: a defsubst in
; the provider source and an optimizer attached in the compiled file.
; Cache the names only. Do not pin all .elc buffers in the driver.
(defun ec-end-symbol ((s str) (i i64)) i64
  (let ((b (peek s i)))
    (if (or (<= b 32) (= b 40) (= b 41)) i (ec-end-symbol s (+ i 1)))))
(defun ec-symbols ((s str) (prefix0 str) (suffix0 str) (bol bool)) node
  (let ((out (name-table (if bol 128 2048))) (p (iv-num 0)))
    (while (< (pos p) (bytes s))
      (let ((i (eb-find s prefix0 (pos p))))
        (if (< i 0) (move p (bytes s))
          (let* ((start0 (+ i (bytes prefix0))) (start (if bol (space-end s start0) start0))
                 (end (ec-end-symbol s start)) (sym (slice s start end)))
            (when (and (or (not bol) (= i 0) (= (byte-at s (- i 1)) 10))
                       (/= sym "") (or (= suffix0 "") (and (<= (+ end (bytes suffix0)) (bytes s))
                      (= (slice s end (+ end (bytes suffix0))) suffix0)))
                       (not (found (named-lookup out sym))))
              (name-insert out (node sym)))
            (move p (dt-max start0 end))))))
    out))
(defun ec-callers ((forms node)) node (ec-symbols (join forms "\n") "(" "" false))
(defun ec-optimizer-end ((s str) (i i64)) i64
  (let ((b (peek s i)))
    (if (or (< b 0) (= b 10) (= b 93)) i (ec-optimizer-end s (+ i 1)))))
(defun ec-optimizers ((raw str)) node
  (let* ((out (name-table 64)) (head0 "[function-put ") (marker "put byte-optimizer byte-compile-inline-expand")
         (p (iv-num 0)) (s (get (ez-input raw) 0)))
    (while (< (pos p) (bytes s))
      (let ((i (eb-find s head0 (pos p))))
        (if (< i 0) (move p (bytes s))
          (let* ((start (+ i (bytes head0))) (end (ec-end-symbol s start))
                 (to (ec-optimizer-end s end)) (part (slice s end to))
                 (name (slice s start end)) (m (eb-find part marker 0)))
            (when (and (> m 0) (= (peek s end) 32)
                       (or (= (+ m (bytes marker)) (bytes part)) (= (peek part (+ m (bytes marker))) 32))
                       (/= name "") (not (found (named-lookup out name))))
              (name-insert out (node name)))
            (move p end)))))
    out))
(defun ec-inline ((env node) (cache node) (row node)) bool
  (let* ((name (get row 0)) (sym (get row 1)) (old (named-lookup cache name))
         (idx (if (found old) old
                (let* ((s (get (ez-input (ec-raw (eb-in env "lisp" name))) 0))
                       (subs (ec-symbols s "(defsubst " "" true))
                       (entry (one name subs)))
                  (name-insert cache (share entry)) entry))))
    (and (found (named-lookup (at idx 0) sym))
         (progn
           (when (= (size idx) 1)
             (let* ((raw (ec-library env name)) (opts (ec-optimizers raw)))
               (push! idx opts)))
           (found (named-lookup (at idx 1) sym))))))
(defun ec-new-inline ((env node) (out node) (row node)) unit
  (let ((sym (get row 1)))
    (require (not (found (lookup out sym))) (cat "Ambiguous inline function " sym))
    (ec-verified (ec-library env (get row 0)) row)
    (push! out (one sym (at row 6)))))
(defun ec-inline-text ((out node)) str
  (let ((forms (node "")))
    (each (eb-sorted out) (lambda ((row node)) unit (put forms (get row 0))))
    (eb-text forms)))
(defun ec-preload-inlines ((env node) (candidates node) (forms node)) str
  (let ((calls (ec-callers forms)) (out (node "")) (cache (name-table 1024)))
    (each (eb-rows (eb-in env "work" "unbound.txt")) (lambda ((n node)) unit
      (let ((row (at candidates (ec-number (tag n)))))
        (when (and (found (named-lookup calls (get row 1))) (ec-inline env cache row))
          (ec-new-inline env out row)))))
    (ec-inline-text out)))
(defun ec-providers ((book node)) node
  (let ((out (name-table 4096)))
    (each (at book 1) (lambda ((file node)) unit
      (let* ((key (eb-cut (eb-base (tag file)) 3)) (prior (named-lookup out key)))
        (if (found prior) (push! prior file) (name-insert out (one key file))))))
    out))
(defun ec-imports ((env node) (providers node) (name str)) node
  (let* ((src (get (ez-input (ec-raw (eb-in env "lisp" name))) 0)) (out (node ""))
         (prefix0 "(eval-when-compile") (p (iv-num 0)))
    (while (< (pos p) (bytes src))
      (let ((i (eb-find src prefix0 (pos p))))
        (if (< i 0) (move p (bytes src))
          (let ((start (space-end src (+ i (bytes prefix0)))))
            (when (and (or (= i 0) (= (byte-at src (- i 1)) 10))
                       (> start (+ i (bytes prefix0))) (<= (+ start 8) (bytes src))
                       (= (slice src start (+ start 8)) "(require"))
              (let* ((a (space-end src (+ start 8))) (b (ec-end-symbol src (+ a 1))))
                (when (and (> a (+ start 8)) (= (peek src a) 39) (= (peek src b) 41)
                           (= (peek src (+ b 1)) 41))
                  (let ((group (named-lookup providers (slice src (+ a 1) b))))
                    (when (found group)
                      (each group (lambda ((file node)) unit
                        (unless (or (= (tag file) name) (found (lookup out (tag file))))
                          (push! out file)))))))))
            (move p start)))))
    out))
(defun ec-library-inlines ((env node) (imports node) (cache node) (forms node) (raw str)) str
  (if (= (size imports) 0) ""
    (let ((calls (ec-callers forms)) (out (node "")))
      (each imports (lambda ((file node)) unit
        (each (at file 0) (lambda ((row node)) unit
          (when (and (= (get row 7) "") (/= (get row 6) "nil")
                     (found (named-lookup calls (get row 1))) (ec-inline env cache row)
                     (< (ez-find raw (ec-hex (get row 1)) 0) 0))
            (ec-new-inline env out row))))))
      (ec-inline-text out))))
