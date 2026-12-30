; Workspace operations for the standalone Emacs driver. Paths are never
; shell programs. Absolute names are resolved before entering subtrees.
(defun eb-set ((env node) (name str) (value str)) unit
  (let ((prior (lookup env name)))
    (if (found prior) (set-tag! (at prior 0) value) (push! env (one name (node value))))))
(defun eb-val ((env node) (name str)) str
  (let ((x (lookup env name))) (if (found x) (get x 0) "")))
(defun eb-flag ((env node) (name str)) bool (/= (eb-val env name) ""))
(defun eb-level ((env node)) i64 (integer (eb-val env "jobs")))
(defun eb-log ((s str)) unit (console "stderr" (cat s "\n")) (progn0))
(defun eb-pair ((a str) (b str)) str (cat3 a "\n" b))
(defun eb-path ((dir str) (file str)) str
  (cond ((= file "") dir) ((or (= dir "") (begins file "/")) file)
        ((= dir "/") (cat dir file)) (else (cat3 dir "/" file))))
(defun eb-in ((env node) (key str) (file str)) str
  (let ((dir (eb-val env key)))
    (require (/= dir "") (cat "Missing directory " key))
    (eb-path dir file)))
(defun eb-start ((s str) (ch i64) (i i64)) i64
  (if (or (>= i (bytes s)) (= (byte-at s i) ch)) i (eb-start s ch (+ i 1))))
(defun eb-slash ((path str)) i64
  (fold (i 0 (bytes path)) (n -1) (if (= (byte-at path i) 47) i n)))
(defun eb-tail ((s str) (i i64)) str (slice s i (bytes s)))
(defun eb-cut ((s str) (n i64)) str (slice s 0 (- (bytes s) n)))
(defun eb-base ((path str)) str (eb-tail path (+ (eb-slash path) 1)))
(defun eb-parent ((path str)) str
  (let ((i (eb-slash path))) (cond ((< i 0) ".") ((= i 0) "/") (else (slice path 0 i)))))
(defun eb-no-lf ((s str)) unit
  (require (not (or (repl-contains s "\n") (repl-contains s "\r"))) "Unsupported newline in argument"))
(defun eb-relative ((s str)) unit
  (eb-no-lf s)
  (require (and (/= s "") (not (or (begins s "/") (dialect-suffix s "/")
                                     (repl-contains s "//")
                                     (repl-contains (cat3 "/" s "/") "/../")
                                     (repl-contains (cat3 "/" s "/") "/./"))))
           (cat "Expected a relative file name: " s)))
(defun eb-split ((s str) (sep i64)) node
  (let ((out (node "")))
    (let ((end (fold (i 0 (bytes s)) (start 0)
                 (if (= (byte-at s i) sep) (progn (put out (slice s start i)) (+ i 1)) start))))
      (put out (eb-tail s end))) out))
(defun eb-words ((s str)) node
  (let ((out (node "")) (p (iv-num (space-end s 0))))
    (while (< (pos p) (bytes s))
      (let ((start (pos p)))
        (while (and (< (pos p) (bytes s)) (> (byte-at s (pos p)) 32)) (tick p))
        (put out (slice s start (pos p))) (move p (space-end s (pos p)))))
    out))
(defun eb-rows ((file str)) node (split-lines (read-file file)))
(defun eb-text ((rows node)) str (if (= (size rows) 0) "" (cat (join rows "\n") "\n")))
(defun eb-all ((out node) (items node)) unit
  (each items (lambda ((item node)) unit (push! out item))))
(defun eb-sub ((rows node) (lo i64) (hi i64)) node
  (fold (i lo hi) (out (node "")) (add out (at rows i))))
(defun eb-ordered ((x str) (y str) (i i64)) bool
  (cond ((= i (bytes x)) true) ((= i (bytes y)) false)
        ((= (byte-at x i) (byte-at y i)) (eb-ordered x y (+ i 1)))
        (else (< (byte-at x i) (byte-at y i)))))
(defun eb-sort ((rows node) (lo i64) (hi i64)) node
  (if (<= (- hi lo) 1) (eb-sub rows lo hi)
    (let* ((mid (shr (+ lo hi) 1)) (a (eb-sort rows lo mid)) (b (eb-sort rows mid hi))
           (out (node "")))
      (fold (k 0 (- hi lo)) (i 0)
        (let ((j (- k i)))
          (if (or (= j (size b)) (and (< i (size a)) (eb-ordered (get a i) (get b j) 0)))
            (progn (push! out (at a i)) (+ i 1))
            (progn (push! out (at b j)) i))))
      out)))
(defun eb-sorted ((rows node)) node (eb-sort rows 0 (size rows)))
(defun eb-kind ((path str)) str (console "file-kind" path))
(defun eb-file ((path str)) bool (= (eb-kind path) "file"))
(defun eb-dir ((path str)) bool (= (eb-kind path) "directory"))
(defun eb-missing ((path str)) bool (= (eb-kind path) ""))
(defun eb-tree ((dir str)) node (eb-sorted (split-lines (console "directory" dir))))
(defun eb-root ((path str)) str
  (let ((s (console "realpath" path)))
    (require (/= s "") (cat "Cannot resolve " path)) (eb-no-lf s) s))
(defun eb-dest ((path str)) str
  (eb-no-lf path)
  (let* ((name (eb-base path)) (parent (eb-parent path)))
    (eb-relative name)
    (eb-path (if (eb-missing parent) (eb-dest parent) (eb-root parent)) name)))
(defun eb-absolute ((pwd str) (path str)) str
  (require (/= path "") "Empty path")
  (eb-no-lf path)
  (cond ((begins path "~/") (eb-path (console "environment" "HOME") (eb-tail path 2)))
        ((and (> (bytes path) 1) (dialect-suffix path "/")) (eb-absolute pwd (eb-cut path 1)))
        (else (eb-path pwd path))))
(defun eb-op ((action str) (arg0 str)) unit
  (require (= (console action arg0) "0") (cat3 action " failed: " arg0)))
(defun eb-env ((key str) (s str)) unit (eb-op "set-environment" (eb-pair key s)))
(defun eb-cd ((dir str)) unit (eb-op "change-directory" dir) (eb-env "PWD" dir))
(defun eb-mkdir ((dir str)) unit
  (unless (eb-dir dir)
    (require (and (/= dir "") (eb-missing dir)) (cat "Expected directory: " dir))
    (eb-mkdir (eb-parent dir))
    (require (or (= (console "make-directory" dir) "0") (eb-dir dir)) (cat "Cannot create " dir))))
(defun eb-write ((path str) (data str)) unit
  (eb-no-lf path)
  (require (= (console "write-text-new" (eb-pair path data)) (decimal (bytes data)))
           (cat "Cannot write " path)))
(defun eb-unlink ((path str)) unit
  (unless (eb-missing path)
    (require (or (eb-file path) (= (eb-kind path) "link")) (cat "Expected file: " path))
    (eb-op "unlink" path)))
(defun eb-save ((path str) (data str)) unit
  (let ((temp (cat path ".new")))
    (require (or (eb-missing path) (eb-file path)) (cat "Invalid target: " path))
    (eb-unlink temp) (eb-write temp data) (eb-op "rename" (eb-pair temp path))))
(defun eb-copy ((from str) (to str)) unit
  (require (eb-file from) (cat "Expected input file: " from))
  (eb-op "copy-new" (eb-pair from to)))
(defun eb-binary ((from str) (to str)) unit
  (eb-copy from to) (eb-op "make-executable" to))
(defun eb-sha ((path str)) str
  (require (eb-file path) (cat "Missing regular file: " path))
  (console "file-sha256" path))
(defun eb-hash ((s str)) str (console "text-sha256" s))
(defun eb-check ((path str) (hash str)) bool (and (eb-file path) (= (eb-sha path) hash)))
(defun eb-run ((cmd node) (data str)) str
  (let ((r (run-process cmd data)))
    (unless (= (tag r) "0")
      (eb-log (get r 1)) (eb-log (get r 0))
      (error (cat4 "Command failed: " (tag cmd) " " (join cmd " "))))
    (get r 0)))
(defun eb-exec ((cmd node)) unit (eb-run cmd "") (progn0))
(defun eb-cmd ((path str) (args node)) node
  (let ((c (node path))) (eb-all c args) c))
(defun eb-launch ((cmd node) (log str)) str
  (eb-no-lf log) (eb-no-lf (tag cmd))
  (each cmd (lambda ((x node)) unit (eb-no-lf (tag x))))
  (eb-unlink log)
  (let* ((data (eb-pair log (tag cmd)))
         (pid (console "start-job" (if (= (size cmd) 0) data (eb-pair data (join cmd "\n"))))))
    (require (> (integer pid) 0) (cat "Cannot launch " (tag cmd))) pid))
(defun eb-detail ((log str)) unit
  (when (eb-file log)
    (let ((s (read-file log)))
      (eb-log (if (< (bytes s) 2400) s (cat3 (slice s 0 1200) "\n...\n" (eb-tail s (- (bytes s) 1200))))))))
(defun eb-await ((pid str) (log str)) bool
  (let ((ok (= (console "wait-job" pid) "0")))
    (unless ok (eb-log (cat "Command failed. Log: " log)) (eb-detail log)) ok))
(defun eb-logged ((cmd node) (log str)) unit
  (require (eb-await (eb-launch cmd log) log) (cat "Failed: " (tag cmd))))
(defun eb-index-from ((s str) (token str) (i i64)) i64
  (if (> (+ i (bytes token)) (bytes s)) -1
    (if (and (= (byte-at s i) (byte-at token 0)) (= (slice s i (+ i (bytes token))) token)) i
      (eb-index-from s token (+ i 1)))))
(defun eb-find ((s str) (token str) (i i64)) i64
  (require (and (> (bytes token) 0) (>= i 0)) "Invalid substring search")
  (eb-index-from s token i))
(defun eb-has ((s str) (token str)) bool (>= (eb-find s token 0) 0))
