; Runtime file overlay. The host filesystem supplies read-only inputs.
; Writes remain image-local unless an explicit trusted --build-root was selected.
; Stream layout: buffer, cursor, absolute path, element type, open flag.
(defun sf-object ((s node) (path str)) node (ci-get (at s 31) path))
(defun sf-file? ((stream node)) bool
  (and (= (size stream) 5) (or (= (tag stream) "input-stream") (= (tag stream) "output-stream")
                              (= (tag stream) "binary-input") (= (tag stream) "binary-output"))))
(defun sf-open? ((v node)) bool (and (sf-file? v) (dl-truth (at v 4))))
(defun sf-composite? ((v node)) bool (ci-has " two-way-stream broadcast-stream " (tag v)))
(defun sf-input-p ((v node)) bool
  (ci-has " stdin input-stream binary-input two-way-stream " (tag v)))
(defun sf-output-p ((v node)) bool
  (ci-has " stdout stderr output-stream binary-output pretty-stream two-way-stream broadcast-stream " (tag v)))
(defun sf-closed? ((v node)) bool
  (or (= (tag v) "closed-stream") (and (sf-file? v) (not (sf-open? v)))
      (and (sf-composite? v) (ci-null (at v 1)))))
(defun sf-direction ((v node) (output bool)) node
  (if (and (= (tag v) "two-way-stream") (not (sf-closed? v)))
      (sf-direction (at (at v 0) (if output 1 0)) output) v))
(defun sf-last-output ((v node)) node
  (cond ((= (tag v) "two-way-stream") (sf-last-output (at (at v 0) 1)))
        ((and (= (tag v) "broadcast-stream") (> (size (at v 0)) 0))
         (sf-last-output (at (at v 0) (- (size (at v 0)) 1))))
        (else v)))
(defun sf-element-type ((s node) (v node)) node
  (cond ((sf-file? v) (at v 3))
        ((= (tag v) "two-way-stream")
         (let ((left (sf-element-type s (at (at v 0) 0))) (right (sf-element-type s (at (at v 0) 1))))
           (if (ci-equal s left right) left (ci-yes))))
        ((= (tag v) "broadcast-stream")
         (if (= (size (at v 0)) 0) (ci-yes) (sf-element-type s (sf-last-output v))))
        ((or (sf-input-p v) (sf-output-p v) (= (tag v) "closed-stream")) (ci-cl-symbol s "character"))
        (else (ci-wrong s "stream-element-type" v "stream"))))
(defun sf-composite-call ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)) (y (ci-arg args 1)) (n (size args)))
    (cond ((= op "make-two-way-stream")
           (cond ((/= n 2) (ci-bad s op))
                 ((not (sf-input-p x)) (ci-wrong s op x "input stream"))
                 ((not (sf-output-p y)) (ci-wrong s op y "output stream"))
                 (else (two "two-way-stream" (two "streams" x y) (ci-yes)))))
          ((= op "make-broadcast-stream")
           (each args (lambda ((stream node)) unit
             (unless (sf-output-p stream) (ci-wrong s op stream "output stream") (progn0))))
           (if (ci-ok s) (two "broadcast-stream" args (ci-yes)) (ci-nil)))
          ((/= n 1) (ci-bad s op))
          ((= op "broadcast-stream-streams")
           (if (= (tag x) "broadcast-stream") (dl-suffix (at x 0) 0)
             (ci-wrong s op x "broadcast-stream")))
          ((/= (tag x) "two-way-stream") (ci-wrong s op x "two-way-stream"))
          (else (at (at x 0) (if (= op "two-way-stream-input-stream") 0 1))))))
; Resolve a DEFTYPE before selecting the stream representation, using the
; same registered package-qualified compiler expander and budget as TYPEP.
; This is required for the pinned SB-ASSEM:ASSEMBLY-UNIT alias.
(defun sf-expand-element-type ((s node) (type node)) node
  (let ((expander (cf-defined-type-expander s type)))
    (cond ((not (found expander)) type)
          ((not (and (ci-ok s) (ci-budget s) (ci-eval-depth-allowed? s)))
           (if (ci-ok s) (ci-unsupported s "recursive stream element type expansion limit") (ci-nil)))
          (else
            (let ((args (if (ci-pair type) (ci-pack s (ci-cdr type)) (node "args"))))
              (move (at s 11) (+ 1 (pos (at s 11))))
              (let* ((expanded (dl-primary (ce-call s (missing) expander args)))
                     (resolved (if (ci-ok s) (sf-expand-element-type s expanded) (ci-nil))))
                (move (at s 11) (- (pos (at s 11)) 1)) resolved))))))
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
; Canonical lower-case hex pairs are invariant within a binary conversion;
; construct them once, then retain exactly the same octet validation.
(defun sf-hex-octets ((s node) (data node)) str
  (let ((out (node ""))
        (pairs (fold (i 0 256) (v (node "")) (add v (node (sf-hex-byte i))))))
    (each data (lambda ((x node)) unit
      (if (and (integer? (tag x)) (>= (pos x) 0) (<= (pos x) 255))
        (push! out (at pairs (pos x)))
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
         (old (sf-object s path)) (type (sf-expand-element-type s (ci-opt args 1 "element-type" (cr-atom s "character"))))
         (binary (sf-binary? type)) (present (or (found old) (cp-present path))))
    (when (= dir "input") (cp-trace-work s path))
    (when (= (tag s) "trace") (console "stderr" (cat4 "OPEN " dir " " (cat path "\n"))))
    (cond
      ((not (ci-ok s)) (ci-nil))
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
          (add (add (add (two kind data (iv-num (if (and binary output (= (ci-kw existing) "append")) (size data) 0))) (node path)) type) (dl-bool (not probe))))))))
; SBCL native stream misc FINISH-OUTPUT/FORCE-OUTPUT publish pending
; output without closing. The overlay gets an independent snapshot, and
; trusted file writes retain the existing checked/atomic host path.
(defun sf-publish-output ((s node) (v node)) unit
  (if (= (cp-host-root s) "")
    (let ((snapshot (if (= (tag v) "binary-output")
                      (fold (i 0 (size (at v 0))) (out (node "binary")) (add out (at (at v 0) i)))
                      (dl-text (join (at v 0) "")))))
      (ci-put (at s 31) (get v 2) snapshot) (progn0))
    (sf-host-output s v)))
(defun sf-flush ((s node) (op str) (args node)) node
  (let* ((stream (ci-arg args 0)) (dest (ct-output-destination s stream)))
    (cond ((> (size args) 1) (ci-bad s op))
          ((sf-closed? dest)
           (ci-error s "stream-error" "closed stream"))
          ((= (tag dest) "broadcast-stream")
           (each (at dest 0) (lambda ((stream node)) unit
             (when (ci-ok s) (sf-flush s op (one "args" stream)) (progn0))))
           (ci-nil))
          ((and (sf-file? dest) (or (= (tag dest) "output-stream") (= (tag dest) "binary-output")))
           (sf-publish-output s dest) (ci-nil))
          ((cf-type s dest (node "stream")) (ci-nil))
          (else (ci-wrong s op dest "stream")))))
(defun sf-close ((s node) (v node) (abort bool)) node
  (cond
    ((sf-open? v)
     (when (and (not abort) (or (= (tag v) "output-stream") (= (tag v) "binary-output")))
       (sf-publish-output s v))
     (set-at! v 4 (ci-nil)) (ci-yes))
    ((sf-file? v) (ci-yes))
    ((sf-composite? v) (set-at! v 1 (ci-nil)) (ci-yes))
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
 ; Pinned SBCL FILE-POSITION in src/code/stream.lisp and GENESIS
; OUTPUT-GSPACE: binary file seeks are in element units, and writing
; overwrites at the cursor, zero-filling any formerly unallocated gap.
; SBCL compiler/main.lisp source offsets use FILE-POSITION on the
; source character file stream. The immutable UTF-8 buffer cursor is
; already measured in bytes; binary streams remain in element units.
(defun sf-position-end ((stream node)) i64
  (if (= (tag stream) "input-stream") (bytes (cp-text (at stream 0)))
      (size (at stream 0))))
(defun sf-file-position ((s node) (args node) (stream node)) node
  (cond ((or (< (size args) 1) (> (size args) 2)) (ci-bad s "file-position"))
        ((not (sf-open? stream)) (ci-type-error s "file-position"))
        ((not (or (= (tag stream) "binary-input") (= (tag stream) "binary-output") (= (tag stream) "input-stream")))
         (ci-unsupported s "character output file-position"))
        ((= (size args) 1) (iv-num (pos (at stream 1))))
        (else
          (let ((value (at args 1)))
            (cond ((= (ci-kw value) "start") (move (at stream 1) 0) (ci-yes))
                  ((= (ci-kw value) "end") (move (at stream 1) (sf-position-end stream)) (ci-yes))
                  ((and (integer? (tag value)) (>= (pos value) 0))
                   (move (at stream 1) (pos value)) (ci-yes))
                  (else (ci-type-error s "file-position")))))))
(defun sf-write-binary-byte ((s node) (value node) (stream node)) node
  ; SBCL's binary stream writer checks the element before advancing the
; position or touching buffered output. In particular, Genesis octet
; streams must reject out-of-range integers at WRITE-BYTE, not CLOSE.
  (if (and (sf-open? stream) (= (tag stream) "binary-output")
           (dl-number? value) (cf-type s value (at stream 3)))
    (let ((data (at stream 0)) (cursor (at stream 1)))
      (while (and (< (size data) (pos cursor)) (ci-budget s))
        (push! data (iv-num 0)))
      (if (ci-ok s)
        (progn
          (if (< (pos cursor) (size data)) (set-at! data (pos cursor) value) (push! data value))
          (move cursor (+ 1 (pos cursor))) value)
        (ci-nil)))
    (ci-type-error s "write-byte")))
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
     (if (cf-type s x (node "stream")) (dl-bool (not (sf-closed? x))) (ci-wrong s op x "stream")))
    ((= op "stream-element-type") (sf-element-type s x))
    ((= op "file-position") (sf-file-position s args x))
    ((= op "write-byte")
     (let ((out (sf-direction y true)))
       (cond ((sf-closed? out) (ci-error s "stream-error" "closed stream"))
             ((= (tag out) "broadcast-stream")
              (each (at out 0) (lambda ((stream node)) unit
                (when (ci-ok s) (sf-call s op (two "args" x stream) x stream) (progn0)))) x)
             (else (sf-write-binary-byte s x out)))))
    ((= op "read-byte")
     (let ((in (sf-direction x false)))
       (cond ((sf-closed? in) (ci-error s "stream-error" "closed stream"))
             ((and (sf-open? in) (= (tag in) "binary-input"))
              (let ((i (pos (at in 1))))
                (cond ((< i (size (at in 0))) (move (at in 1) (+ 1 i)) (at (at in 0) i))
                      ((and (> (size args) 1) (ci-null y)) (ci-arg args 2))
                      (else (ci-error s "end-of-file" op)))))
             (else (ci-type-error s op)))))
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
         (pos0 (iv-num start)) (leaf (sf-direction stream (not readp)))
         (bytesp (or (ci-has " binary-input binary-output " (tag leaf))
                     (and (not readp) (= (tag leaf) "broadcast-stream")
                          (= (tag (sf-last-output leaf)) "binary-output")))))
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


; Host UTF-8 boundary of SBCL src/code/octets.lisp STRING-TO-OCTETS.
; The Lispect text representation is already UTF-8 except internal NUL
; (C0 80). Convert that representation to canonical octets without
; losing character-indexed START/END semantics.
(defun sf-utf8-octets ((s node) (text str) (null-pad bool)) node
  (let ((out (node "vector")))
    (if (not (fo-utf8? text)) (ci-error s "error" "invalid UTF-8 character")
      (progn
        (fold (i 0 (bytes text)) (next 0)
          (cond ((< i next) next)
                ((and (= (byte-at text i) 192) (= (peek text (+ i 1)) 128))
                 (push! out (iv-num 0)) (+ i 2))
                (else (push! out (iv-num (byte-at text i))) (+ i 1))))
        (when null-pad (push! out (iv-num 0)))
        (let* ((type (ci-two (ci-cl-symbol s "unsigned-byte") (iv-num 8)))
               (args (add (add (add (two "args" (iv-num (size out)) (ci-keyword s "element-type"))
                           type) (ci-keyword s "initial-contents")) (dl-vector out))))
          (ca-make s "make-array" args))))))
(defun sf-string-to-octets ((s node) (args node)) node
  (let ((x (ci-arg args 0)))
    (cond ((not (sp-valid s args "string-to-octets" 1 -1 "external-format start end null-terminate")) (ci-nil))
          ((not (cf-string-object? x)) (ci-wrong s "string-to-octets" x "string"))
          (else
            (let* ((format0 (ci-opt args 1 "external-format" (ci-keyword s "default")))
                   (value (cf-string-text s x)) (text (get value 0)) (n (pos (dl-vlength value)))
                   (start (ci-opt args 1 "start" (iv-num 0))) (end0 (ci-opt args 1 "end" (ci-nil)))
                   (end (if (ci-null end0) (iv-num n) end0)))
              (cond ((not (or (ci-eql format0 (ci-keyword s "utf-8")) (ci-eql format0 (ci-keyword s "default"))))
                     (ci-unsupported s "string-to-octets external format"))
                    ((not (and (integer? (tag start)) (integer? (tag end))
                       (>= (dl-cmp start (iv-num 0)) 0) (<= (dl-cmp start end) 0)
                       (<= (dl-cmp end (iv-num n)) 0)))
                     (ci-type-error s "string-to-octets bounds"))
                    (else (sf-utf8-octets s (slice text (dl-byte-pos text (pos start)) (dl-byte-pos text (pos end)))
                                    (dl-truth (ci-opt args 1 "null-terminate" (ci-nil)))))))))))
(defun sf-install-octets ((s node)) unit
  (let ((key (ci-key (ci-export-name (ci-package s "sb-ext") "string-to-octets"))))
    (ci-put (at s 18) key (node "string-to-octets")) (progn0)))
