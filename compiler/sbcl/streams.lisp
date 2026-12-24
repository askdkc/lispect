; Runtime file overlay. The host filesystem supplies read-only inputs.
; Writes remain image-local unless an explicit trusted --build-root was selected.
; Stream layout: buffer, cursor, absolute path, element type, open flag.
(defun sf-object ((s node) (path str)) node (ci-get (at s 31) path))
(defun sf-file? ((stream node)) bool
  (and (= (size stream) 5) (or (= (tag stream) "input-stream") (= (tag stream) "output-stream")
                              (= (tag stream) "binary-input") (= (tag stream) "binary-output"))))
(defun sf-open? ((v node)) bool (and (sf-file? v) (dl-truth (at v 4))))
(defun sf-binary? ((type node)) bool
  (let ((name (ci-name (if (ci-pair type) (ci-car type) type))))
    (or (= name "signed-byte") (= name "unsigned-byte") (= name "bit") (= name "integer"))))
; Keep an immutable UTF-8 buffer private to this file stream. A
; READ-LINE result is a fresh CL string, never an alias of the buffer.
(defun sf-input-buffer ((s node) (old node) (path str)) node
  (one "text" (node (if (found old) (cp-text old) (ca-source s path)))))
(defun sf-octet-type? ((type node)) bool
  (and (ci-pair type) (= (ci-name (ci-car type)) "unsigned-byte")
       (= (tag (ci-first type 1)) "8")))
(defun sf-hex-byte ((n i64)) str
  (let ((digits "0123456789abcdef") (hi (/ n 16)) (lo (rem n 16)))
    (cat (slice digits hi (+ hi 1)) (slice digits lo (+ lo 1)))))
(defun sf-hex-text ((text str)) str
  (let ((out (node "")))
    (fold (i 0 (bytes text)) (next 0)
      (cond ((< i next) next)
            ((and (= (byte-at text i) 192) (= (peek text (+ i 1)) 128))
             (put out "00") (+ i 2))
            (else (put out (sf-hex-byte (byte-at text i))) (+ i 1))))
    (join out "")))
(defun sf-hex-octets ((s node) (data node)) str
  (let ((out (node "")))
    (each data (lambda ((x node)) unit
      (if (and (integer? (tag x)) (>= (pos x) 0) (<= (pos x) 255))
        (put out (sf-hex-byte (pos x)))
        (progn (ci-type-error s "not an octet") (progn0)))))
    (join out "")))
(defun sf-host-output ((s node) (v node)) unit
  (let ((hex (if (= (tag v) "binary-output") (sf-hex-octets s (at v 0))
                 (sf-hex-text (join (at v 0) "")))))
    (when (ci-ok s) (cp-host-io s "write" (get v 2) "" hex)
      (when (ci-ok s) (cp-invalidate-path s (get v 2))) (progn0))))
(defun sf-open ((s node) (args node)) node
  (let* ((spec (cf-text-view s (ci-arg args 0))) (path (cp-name s spec))
         (dir (ci-kw (ci-opt args 1 "direction" (ci-keyword s "input"))))
         (output (= dir "output")) (probe (= dir "probe"))
         (missing-file (ci-opt args 1 "if-does-not-exist" (if probe (ci-nil) (ci-keyword s (if output "create" "error")))))
         (existing (ci-opt args 1 "if-exists" (ci-keyword s "new-version")))
         (old (sf-object s path)) (type (ci-opt args 1 "element-type" (cr-atom s "character")))
         (binary (sf-binary? type)) (present (or (found old) (cp-present path))))
    (when (= (tag s) "trace") (console "stderr" (cat4 "OPEN " dir " " (cat path "\n"))))
    (cond
      ((or (= (cp-text spec) "") (/= (rem (size args) 2) 1)) (ci-bad s "invalid open arguments"))
      ((and (ci-null (ci-opt args 1 "allow-other-keys" (ci-nil)))
            (fold (i 0 (/ (- (size args) 1) 2)) (bad false)
              (or bad (not (ci-has " direction element-type if-exists if-does-not-exist external-format allow-other-keys "
                                    (ci-kw (at args (+ 1 (* i 2))))))))) (ci-bad s "unknown open keyword"))
      ((not (or probe output (= dir "input"))) (ci-unsupported s "open direction"))
      ((and output present (/= (cp-host-root s) "") (not (ci-null existing))
            (not (ci-has " new-version supersede error append " (ci-kw existing))))
       (ci-unsupported s "build-root if-exists mode"))
      ((and output (/= (cp-host-root s) "") binary (not (sf-octet-type? type)))
       (ci-unsupported s "build-root output requires unsigned octets"))
      ((and output (/= (cp-host-root s) "")
            (ci-ok s) (not (= (tag (cp-host-io s "check" path "" "")) "0"))) (ci-nil))
      ((and (not present) (ci-null missing-file)) (ci-nil))
      ((and (not present) (/= (ci-kw missing-file) "create")) (ci-error s "file-error" path))
      ((and output present (ci-null existing)) (ci-nil))
      ((and output present (= (ci-kw existing) "error")) (ci-error s "file-error" path))
      ((and (not output) (found old) binary (/= (tag old) "binary")) (ci-type-error s "incompatible stream format"))
      (else
        (let* ((data
                 (cond
                   (output (let ((buf (node (if binary "binary" "buffer"))))
                     (when (and present (= (ci-kw existing) "append"))
                       (cond ((and binary (found old)) (each old (lambda ((b node)) unit (push! buf b))))
                             ((and binary (/= (cp-host-root s) ""))
                              (each (sf-octets s path type) (lambda ((b node)) unit (push! buf b))))
                             (binary (ci-unsupported s "append binary host data") (progn0))
                             (else (put buf (if (found old) (cp-text old) (ca-source s path)))))) buf))
                   (probe (dl-text ""))
                   ((and (found old) (not binary) (= (tag old) "binary")) (sf-text s old))
                   ((and binary (found old)) old)
                   ((and present binary) (sf-octets s path type))
                   (present (sf-input-buffer s old path))
                   (else (let ((empty (if binary (node "binary") (dl-text ""))))
                           (if (= (cp-host-root s) "") (ci-put (at s 31) path empty)
                             (progn (cp-host-io s "write" path "" "") empty))))))
               (kind (if output (if binary "binary-output" "output-stream")
                                (if binary "binary-input" "input-stream"))))
          (add (add (add (two kind data (iv-num 0)) (node path)) type) (dl-bool (not probe))))))))
(defun sf-close ((s node) (v node) (abort bool)) node
  (cond
    ((sf-open? v)
     (when (and (not abort) (or (= (tag v) "output-stream") (= (tag v) "binary-output")))
       (if (= (cp-host-root s) "")
         (progn (ci-put (at s 31) (get v 2) (if (= (tag v) "binary-output") (at v 0) (dl-text (join (at v 0) "")))) (progn0))
         (sf-host-output s v)))
     (set-at! v 4 (ci-nil)) (ci-yes))
    ((sf-file? v) (ci-yes))
    ((or (= (tag v) "input-stream") (= (tag v) "output-stream")) (set-tag! v "closed-stream") (ci-yes))
    (else (ci-type-error s "close"))))
(defun sf-with ((s node) (env node) (spec node) (body node)) node
  (let* ((saved (at s 4)) (args (ce-args s env (ci-cdr spec) false))
         (stream (if (ci-ok s) (sf-open s args) (ci-nil)))
         (v (ce-body s (ci-bind s env (ci-key (ci-car spec)) stream) body)))
    (set-at! s 4 saved)
    (when (sf-file? stream) (sf-close s stream (not (ci-ok s))) (progn0)) v))
(defun sf-directory ((s node) (spec node)) node
  (let* ((glob (cp-name s spec)) (name (cp-file glob)) (entries (node "args")))
    (each (at s 31) (lambda ((bucket node)) unit
      (each bucket (lambda ((b node)) unit
        (when (and (found (at b 0)) (= (cp-dir glob) (cp-dir (tag b)))
                   (or (= name "*") (= name "*.*") (= name (cp-file (tag b)))
                       (and (begins name "*.") (= (cp-after (tag b) 46) (+ 1 (bytes (cp-stem (tag b)))))
                            (= (slice name 2 (bytes name)) (slice (tag b) (cp-after (tag b) 46) (bytes (tag b)))))))
          (push! entries (cp-path (tag b))))))))
    (dl-suffix entries 0)))
(defun sf-call ((s node) (op str) (args node) (x node) (y node)) node
  (cond
    ((= op "ensure-directories-exist")
     (let ((dir (cp-dir (cp-name s x))))
       (if (/= (cp-host-root s) "")
         (let ((r (cp-host-io s "mkdir" dir "" "")))
           (if (ci-ok s) (cf-dual x (= (get r 0) "1")) (ci-nil)))
         (if (or (cp-present dir) (found (sf-object s dir))) (cf-dual x false)
         (progn (ci-put (at s 31) dir (node "directory")) (cf-dual x true))))))
    ((= op "open") (sf-open s args))
    ((or (= op "read-sequence") (= op "write-sequence")) (sf-transfer s op args x y))
    ((= op "file-length")
     (cond ((not (sf-open? x)) (ci-type-error s op))
           ((= (tag x) "input-stream") (dl-length (at x 0)))
           ((= (tag x) "output-stream") (dl-length (dl-text (join (at x 0) ""))))
           (else (iv-num (size (at x 0))))))
    ((= op "close") (sf-close s x (dl-truth (ci-opt args 1 "abort" (ci-nil)))))
    ((= op "open-stream-p")
     (cond ((sf-file? x) (at x 4)) ((= (tag x) "closed-stream") (ci-nil))
           ((cf-type s x (node "stream")) (ci-yes)) (else (ci-wrong s op x "stream"))))
    ((= op "stream-element-type")
     (cond ((sf-file? x) (at x 3)) ((cf-type s x (node "stream")) (cr-atom s "character")) (else (ci-type-error s op))))
    ((= op "write-byte")
     (if (and (sf-open? y) (= (tag y) "binary-output") (dl-number? x))
       (progn (push! (at y 0) x) x) (ci-type-error s op)))
    ((= op "read-byte")
     (if (and (sf-open? x) (= (tag x) "binary-input"))
       (let ((i (pos (at x 1))))
         (cond ((< i (size (at x 0))) (move (at x 1) (+ 1 i)) (at (at x 0) i))
               ((and (> (size args) 1) (ci-null y)) (ci-arg args 2))
               (else (ci-error s "end-of-file" op))))
       (ci-type-error s op)))
    (else (ci-unsupported s op))))


; Decode the host's byte stream once. Only unsigned octet files can be
; imported this way. Typed data written by the image retains its elements.
(defun sf-octets ((s node) (path str) (type node)) node
  (let* ((cmd (add (add (two "/usr/bin/od" (node "-An") (node "-v")) (node "-tx1")) (node path)))
         (out (node "binary")) (octets (fold (i 0 256) (v (node "")) (add v (iv-num i)))))
    (if (not (and (= (ci-name (ci-car type)) "unsigned-byte") (= (tag (ci-first type 1)) "8")))
      (ci-unsupported s "expected (unsigned-byte 8) input")
      (let* ((reply (run-process cmd "")) (raw (get reply 0)))
        (unless (= (tag reply) "0") (ci-error s "file-error" path) (progn0))
        (fold (i 0 (bytes raw)) (next 0)
          (if (or (< i next) (<= (byte-at raw i) 32)) next
            (let ((c (+ (* 16 (ca-byte (byte-at raw i))) (ca-byte (byte-at raw (+ i 1))))))
              (push! out (at octets c)) (+ i 2))))
        out))))
(defun sf-text ((s node) (data node)) node
  (let ((pieces (node "")))
    (each data (lambda ((x node)) unit
      (if (and (integer? (tag x)) (>= (pos x) 0) (<= (pos x) 255))
        (push! pieces (at (at s 19) (pos x))) (progn (ci-type-error s "not an octet stream") (progn0)))))
    (one "text" (node (join pieces "")))))
(defun sf-transfer ((s node) (op str) (args node) (seq node) (stream node)) node
  (let* ((readp (= op "read-sequence")) (items (cf-sequence s seq)) (n (size items))
         (opts (dx-tail args 2)) (start (cq-limit s opts "start" 0 n)) (end (cq-limit s opts "end" n n))
         (pos0 (iv-num start)) (bytesp (or (= (tag stream) "binary-input") (= (tag stream) "binary-output"))))
    (when (or (< (size args) 2) (< end start)) (ci-bad s op) (progn0))
    (if readp
      (let ((done (node "")) (marker (node "eof-marker")))
        (while (and (< (pos pos0) end) (not (found done)) (ci-budget s))
          (let* ((a (add (two "args" stream (ci-nil)) marker))
                 (v (if bytesp (sf-call s "read-byte" a stream (ci-nil)) (ct-io s "read-char" a stream (ci-nil)))))
            (if (same-node? v marker) (set-tag! done "yes")
              (progn (set-at! items (pos pos0) v) (move pos0 (+ (pos pos0) 1))))))
        (when (ci-ok s) (cq-output s seq items true) (progn0)) pos0)
      (progn
        (while (and (< (pos pos0) end) (ci-budget s))
          (let ((item (at items (pos pos0))))
            (if bytesp (sf-call s "write-byte" args item stream)
              (ct-io s "write-char" args item stream))
            (move pos0 (+ (pos pos0) 1)))) seq))))
