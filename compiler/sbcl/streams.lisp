; Runtime file overlay. The host filesystem supplies read-only inputs.
; Writes remain image-local unless an explicit trusted --build-root was selected.
; Stream layout: buffer, cursor, absolute path, element type, open flag.
(defun sf-object ((s node) (path str)) node (ci-get (at s 31) path))
(defun sf-file? ((stream node)) bool
  (and (= (size stream) 5) (or (= (tag stream) "input-stream") (= (tag stream) "output-stream")
                              (= (tag stream) "binary-input") (= (tag stream) "binary-output"))))
 ; A string stream retains its class after CLOSE. File streams share
; the input/output tags but carry backing pathname and open state.
(defun sf-string-stream? ((v node)) bool
  (and (not (sf-file? v)) (ci-has " input-stream output-stream closed-stream " (tag v))))
(defun sf-open? ((v node)) bool (and (sf-file? v) (dl-truth (at v 4))))
(defun sf-composite? ((v node)) bool (ci-has " two-way-stream broadcast-stream echo-stream concatenated-stream synonym-stream " (tag v)))
(defun sf-bidirectional? ((v node)) bool
  (and (sf-file? v) (> (size (at v 1)) 0) (= (get (at v 1) 0) "bidirectional")))
(defun sf-input-p ((v node)) bool
  (or (sf-bidirectional? v) (ci-has " stdin input-stream binary-input two-way-stream echo-stream concatenated-stream " (tag v))))
(defun sf-output-p ((v node)) bool
  (ci-has " stdout stderr output-stream binary-output pretty-stream two-way-stream broadcast-stream echo-stream " (tag v)))
(defun sf-closed? ((v node)) bool
  (or (= (tag v) "closed-stream") (and (sf-file? v) (not (sf-open? v)))
      (and (sf-composite? v) (ci-null (at v 1)))))
 ; SBCL src/code/ansi-stream.lisp SYNONYM-STREAM and stream.lisp
; MAYBE-RESOLVE-SYNONYM-STREAM. Store the symbol, never a snapshot of
; its binding. CLOSE changes the wrapper's open flag only.
(defun sf-synonym ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s op))
          ((= op "make-synonym-stream")
           (if (dl-kind x "symbolp") (two "synonym-stream" x (ci-yes)) (ci-wrong s op x "symbol")))
          ((= (tag x) "synonym-stream") (at x 0))
          (else (ci-wrong s op x "synonym-stream")))))
(defun sf-route-next ((v node) (mode str)) node
  (cond ((or (= mode "resolve") (sf-closed? v)) (missing))
        ((or (= (tag v) "two-way-stream") (and (/= mode "input") (= (tag v) "echo-stream")))
         (at (at v 0) (if (= mode "input") 0 1)))
        ((and (= mode "last") (= (tag v) "broadcast-stream") (> (size (at v 0)) 0))
         (at (at v 0) (- (size (at v 0)) 1)))
        (else (missing))))
; Detect cycles even when a dynamic binding leads back through a two-way
; or echo stream. Ordinary streams never allocate a visited table.
(defun sf-route ((s node) (stream node) (mode str)) node
  (if (and (/= (tag stream) "synonym-stream") (not (found (sf-route-next stream mode)))) stream
    (let ((cursor (dl-box stream)) (seen (node "seen")) (done (missing)))
      (while (and (ci-ok s) (not (found done)))
        (let ((v (at cursor 0)))
          (cond ((= (tag v) "synonym-stream")
                 (let ((name (at v 0)))
                   (cond ((sf-closed? v) (ci-io-error s "stream-error" "closed synonym stream" v))
                         ((fold (i 0 (size seen)) (hit false) (or hit (same-node? (at seen i) v)))
                          (ci-io-error s "stream-error" "cyclic synonym stream" v))
                         (else (push! seen v) (dl-store cursor (cf-bound-symbol s name))))))
                (else
                 (let ((next (sf-route-next v mode)))
                   (if (found next) (dl-store cursor next)
                     (progn (set-tag! done "done") v)))))))
      (if (ci-ok s) (at cursor 0) (ci-nil)))))
(defun sf-resolve ((s node) (v node)) node
  (if (= (tag v) "synonym-stream") (sf-route s v "resolve") v))
(defun sf-direction ((s node) (v node) (output bool)) node
  (let ((leaf (sf-route s v (if output "output" "input"))))
    (if (and (not output) (sf-bidirectional? leaf) (sf-output-p leaf))
      (let* ((binary (= (tag leaf) "binary-output"))
             (data (if binary (at leaf 0) (one "text" (node (join (at leaf 0) ""))))))
        (add (add (add (two (if binary "binary-input" "input-stream") data (at leaf 1))
                       (at leaf 2)) (at leaf 3)) (at leaf 4)))
      leaf)))
(defun sf-last-output ((s node) (v node)) node (sf-route s v "last"))
(defun sf-element-type ((s node) (stream node)) node
  (let ((v (sf-resolve s stream))) (sf-resolved-element-type s v)))
(defun sf-resolved-element-type ((s node) (v node)) node
  (cond ((sf-file? v) (at v 3))
        ((= (tag v) "concatenated-stream")
         (let ((current (sf-current-input v))) (if (found current) (sf-element-type s current) (ci-yes))))
        ((or (= (tag v) "two-way-stream") (= (tag v) "echo-stream"))
         (let ((left (sf-element-type s (at (at v 0) 0))) (right (sf-element-type s (at (at v 0) 1))))
           (if (ci-equal s left right) left (ci-yes))))
        ((= (tag v) "broadcast-stream")
         (if (= (size (at v 0)) 0) (ci-yes) (sf-element-type s (sf-last-output s v))))
        ((or (sf-input-p v) (sf-output-p v) (= (tag v) "closed-stream")) (ci-cl-symbol s "character"))
        (else (ci-wrong s "stream-element-type" v "stream"))))
(defun sf-composite-call ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)) (y (ci-arg args 1)) (n (size args)))
    (cond ((= op "make-concatenated-stream")
           (each args (lambda ((stream node)) unit
             (unless (sf-input-p (sf-resolve s stream)) (ci-wrong s op stream "input stream") (progn0))))
           (if (ci-ok s) (add (two "concatenated-stream" args (ci-yes)) (iv-num 0)) (ci-nil)))
          ((or (= op "make-two-way-stream") (= op "make-echo-stream"))
           (cond ((/= n 2) (ci-bad s op))
                 ((not (sf-input-p (sf-resolve s x))) (ci-wrong s op x "input stream"))
                 ((not (sf-output-p (sf-resolve s y))) (ci-wrong s op y "output stream"))
                 ((= op "make-echo-stream") (add (two "echo-stream" (two "streams" x y) (ci-yes)) (ci-nil)))
                 (else (two "two-way-stream" (two "streams" x y) (ci-yes)))))
          ((= op "make-broadcast-stream")
           (each args (lambda ((stream node)) unit
             (unless (sf-output-p (sf-resolve s stream)) (ci-wrong s op stream "output stream") (progn0))))
           (if (ci-ok s) (two "broadcast-stream" args (ci-yes)) (ci-nil)))
          ((/= n 1) (ci-bad s op))
          ((= op "concatenated-stream-streams")
           (if (= (tag x) "concatenated-stream") (dl-suffix (at x 0) (pos (at x 2)))
             (ci-wrong s op x "concatenated-stream")))
          ((begins op "echo-stream-")
           (if (= (tag x) "echo-stream") (at (at x 0) (if (= op "echo-stream-input-stream") 0 1))
             (ci-wrong s op x "echo-stream")))
          ((= op "broadcast-stream-streams")
           (if (= (tag x) "broadcast-stream") (dl-suffix (at x 0) 0)
             (ci-wrong s op x "broadcast-stream")))
          ((/= (tag x) "two-way-stream") (ci-wrong s op x "two-way-stream"))
          (else (at (at x 0) (if (= op "two-way-stream-input-stream") 0 1))))))
; SBCL src/code/stream.lisp CONCATENATED-IN, CONCATENATED-BIN,
; CONCATENATED-MISC and ECHO-IN. Advance an exhausted input only when
; probing it. Keep unread state on the wrapper, separate from its input.
(defun sf-multi-input? ((stream node)) bool
  (or (= (tag stream) "echo-stream") (= (tag stream) "concatenated-stream")))
(defun sf-current-input ((in node)) node
  (cond ((= (tag in) "echo-stream") (at (at in 0) 0))
        ((< (pos (at in 2)) (size (at in 0))) (at (at in 0) (pos (at in 2))))
        (else (missing))))
(defun sf-available ((s node) (stream node)) node
  (let ((in (sf-direction s stream false)))
    (cond ((sf-closed? in) (ci-io-error s "stream-error" "closed stream" in))
          ((= (tag in) "echo-stream") (sf-available s (sf-current-input in)))
          ((= (tag in) "concatenated-stream")
           (let ((answer (dl-box (missing))) (index (at in 2)))
             (while (and (ci-ok s) (not (found (at answer 0))) (< (pos index) (size (at in 0))))
               (dl-store answer (sf-available s (sf-current-input in)))
               (unless (found (at answer 0)) (move index (+ 1 (pos index)))))
             (at answer 0)))
          ((= (tag in) "input-stream")
           (if (< (pos (at in 1)) (bytes (cp-text (at in 0)))) in (missing)))
          ((= (tag in) "binary-input") (if (< (pos (at in 1)) (size (at in 0))) in (missing)))
          ((= (tag in) "stdin") (if (< (pos (at in 1)) (bytes (cp-text (at in 0)))) in (missing)))
          (else (ci-wrong s "input" in "stream")))))
(defun sf-composite-take ((s node) (stream node) (binary bool)) node
  (let ((in (sf-direction s stream false)))
    (cond ((sf-multi-input? in)
           (let ((v (sf-composite-take s (sf-current-input in) binary)))
             (when (and (ci-ok s) (= (tag in) "echo-stream"))
               (let ((out (at (at in 0) 1)))
                 (if (dl-truth (at in 2)) (set-at! in 2 (ci-nil))
                   (if binary (progn (sf-call s "write-byte" (two "args" v out) v out) (progn0))
                     (ct-emit s out (cp-code v)))))) v))
          (binary (sf-call s "read-byte" (one "args" in) in (ci-nil)))
          (else (ct-io s "read-char" (one "args" in) in (ci-nil))))))
(defun sf-composite-byte ((s node) (in node) (args node)) node
  (let ((leaf (sf-available s in)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((found leaf) (sf-composite-take s in true))
          ((and (> (size args) 1) (ci-null (at args 1))) (ci-arg args 2))
          (else (ci-io-error s "end-of-file" "read-byte" in)))))
(defun sf-unread ((s node) (v node) (stream node)) node
  (let ((in (sf-direction s stream false)))
    (cond ((sf-closed? in) (ci-io-error s "stream-error" "closed stream" in))
          ((sf-multi-input? in)
           (let ((current (sf-current-input in)))
             (when (found current)
               (sf-unread s v current)
               (when (and (ci-ok s) (= (tag in) "echo-stream")) (set-at! in 2 (ci-yes)))) (ci-nil)))
          ((and (= (tag in) "input-stream") (>= (pos (at in 1)) (bytes (get v 0))))
           (move (at in 1) (- (pos (at in 1)) (bytes (get v 0)))) (ci-nil))
          (else (ci-io-error s "stream-error" "cannot unread character" in)))))
(defun sf-composite-line ((s node) (in node) (errorp bool) (fallback node)) node
  (let ((out (node "")) (newline (missing)))
    (while (and (not (found newline)) (ci-ok s) (found (sf-available s in)) (ci-budget s))
      (let ((c (sf-composite-take s in false)))
        (when (ci-ok s)
          (if (= (cp-code c) "\n") (set-tag! newline "yes") (put out (cp-code c))))))
    (if (or (found newline) (> (size out) 0)) (cf-dual (dl-text (join out "")) (not (found newline)))
      (if errorp (ci-io-error s "end-of-file" "read-line" in) (cf-dual fallback true)))))
(defun sf-composite-character ((s node) (in node) (peek bool) (kind node)
                               (errorp bool) (fallback node)) node
  (let ((v (dl-box (missing))))
    (while (and (ci-ok s) (not (found (at v 0))) (found (sf-available s in)) (ci-budget s))
      (if (not peek) (dl-store v (sf-composite-take s in false))
        (let* ((leaf (sf-available s in))
               (c (ct-io s "peek-char" (two "args" (ci-nil) leaf) (ci-nil) leaf)))
          (if (or (ci-null kind) (and (= (tag kind) "t") (not (sh-int-space? (peek (cp-code c) 0))))
                  (and (= (tag kind) "char") (= (cp-code c) (cp-code kind))))
            (dl-store v c) (sf-composite-take s in false)))))
    (cond ((found (at v 0)) (at v 0)) (errorp (ci-io-error s "end-of-file" "read-char" in)) (else fallback))))
; The CL reader accepts a byte buffer. Project the remaining text of
; the component streams, then commit just the consumed characters.
(defun sf-reader-pieces ((s node) (stream node) (out node) (seen node)) unit
  (let ((in (sf-direction s stream false)))
    (cond ((fold (i 0 (size seen)) (yes false) (or yes (same-node? in (at seen i)))) (progn0))
          ((= (tag in) "concatenated-stream")
           (fold (i (pos (at in 2)) (size (at in 0))) (n 0)
             (sf-reader-pieces s (at (at in 0) i) out seen) 0) (progn0))
          ((= (tag in) "echo-stream") (sf-reader-pieces s (sf-current-input in) out seen))
          ((= (tag in) "input-stream")
           (push! seen in)
           (let ((text (cp-text (at in 0)))) (put out (slice text (pos (at in 1)) (bytes text)))))
          (else (ci-wrong s "read" in "character stream") (progn0)))))
(defun sf-composite-object ((s node) (in node) (errorp bool) (fallback node)
                            (recursive bool) (preserve bool)) node
  (let ((out (node "")) (cursor (iv-num 0)))
    (sf-reader-pieces s in out (node ""))
    (let* ((text (join out "")) (i (iv-num 0))
           (answer (cr-stream-object s in text cursor (dl-truth (ci-var s "*read-suppress*"))
                                     recursive errorp fallback preserve)))
      (while (and (ci-ok s) (< (pos i) (pos cursor)) (found (sf-available s in)))
        (sf-composite-take s in false) (ct-skip-character text i))
      answer)))
(defun sf-input-control ((s node) (op str) (args node) (x node)) node
  (let ((in (cond ((ci-null x) (ci-var s "*standard-input*"))
                  ((= (tag x) "t") (ci-var s "*terminal-io*")) (else x))))
    (cond ((> (size args) 1) (ci-bad s op))
          ((not (sf-input-p (sf-resolve s in))) (ci-wrong s op in "stream"))
          ((sf-closed? in) (ci-io-error s "stream-error" "closed stream" in))
          ((= op "listen") (dl-bool (found (sf-available s in))))
          ((= (tag (sf-direction s in false)) "stdin")
           (let ((terminal (sf-direction s in false)))
             (move (at terminal 1) (bytes (cp-text (at terminal 0)))) (ci-nil)))
          (else (ci-nil)))))
; Resolve a DEFTYPE before selecting the stream representation, using the
; same registered package-qualified compiler expander and budget as TYPEP.
; This is required for the pinned SB-ASSEM:ASSEMBLY-UNIT alias.
(defun sf-expand-element-type ((s node) (type node)) node
  (cf-resolve-defined-type s type "recursive stream element type expansion limit"))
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
  (let ((encoded (sb-octet-hex-raw data)))
    (when (/= (bytes encoded) (* 2 (size data))) (ci-type-error s "not an octet") (progn0))
    encoded))
 ; SBCL src/code/fd-stream.lisp. File positions count elements while
; the Darwin backend persists little-endian octets in 8/16/32/64-bit lanes.
(defun sf-file-element ((s node) (type node)) node
  (if (or (not (sf-binary? type)) (sf-octet-type? type)) type
    (let* ((name (ci-key (sd-first type))) (kind (sa-upgrade-number type))
           (signed (or (= name "signed-byte") (= kind "fixnum") (begins kind "(signed-byte ")))
           (width (cond ((and (ci-has " signed-byte unsigned-byte " name)
                              (integer? (tag (ci-first type 1))) (> (pos (ci-first type 1)) 64)
                              (< (pos (ci-first type 1)) (ca-size-limit))) (pos (ci-first type 1)))
                        ((sa-byte-type? kind) (sa-byte-width kind))
                        ((= kind "fixnum") 64)
                        ((or (not (ci-pair type)) (= kind "bit")) 8)
                        (else 0))))
      (if (= width 0) type
        (ci-two (ci-cl-symbol s (if signed "signed-byte" "unsigned-byte"))
                (iv-num (cond ((<= width 8) 8) ((<= width 16) 16) ((<= width 32) 32) ((<= width 64) 64) (else (* 8 (/ (+ width 7) 8))))))))))
(defun sf-lane-size ((type node)) i64
  (if (and (ci-has " unsigned-byte signed-byte " (ci-key (ci-car type)))
           (integer? (tag (ci-first type 1))) (> (pos (ci-first type 1)) 0)
           (= (rem (pos (ci-first type 1)) 8) 0)) (/ (pos (ci-first type 1)) 8) 0))
(defun sf-pack-elements ((s node) (type node) (data node)) node
  (if (sf-octet-type? type) data
    (let ((width (sf-lane-size type)) (out (node "binary")) (octets (sf-byte-table s)))
      (when (= width 0) (ci-unsupported s "binary file element type") (progn0))
      (each data (lambda ((v node)) unit
        (if (> width 8)
          ; FD-STREAM's generic wide-element routine emits the high
          ; octet first, unlike its native Darwin word routines.
          (let ((magnitude (if (dl-neg? (tag v)) (dl-add v (dl-pow 2 (* width 8))) v))
                (base (size out)))
            (fold (i 0 width) (unused 0) (push! out (at octets 0)) 0)
            (fold (i 0 width) (word magnitude)
              (let ((qr (dl-divmod word (iv-num 256))))
                (set-at! out (+ base (- (- width 1) i)) (at octets (pos (at qr 1)))) (at qr 0))) (progn0))
          (let ((bits (cn-low-word v)))
            (fold (i 0 width) (unused 0)
              (push! out (at octets (logand (shr bits (* i 8)) 255))) 0) (progn0)))))
      out)))
(defun sf-unpack-elements ((s node) (type node) (data node)) node
  (if (sf-octet-type? type) data
    (let ((width (sf-lane-size type)) (out (node "binary"))
          (signed (= (ci-key (ci-car type)) "signed-byte")))
      (cond ((= width 0) (ci-unsupported s "binary file element type"))
            ((/= (rem (size data) width) 0) (ci-error s "end-of-file" "partial binary file element"))
            (else
              (fold (i 0 (/ (size data) width)) (unused 0)
                (if (> width 8)
                  (let* ((base (* i width))
                         (negative (and signed (>= (pos (at data base)) 128)))
                         (v (fold (j 0 width) (word (iv-num (if negative -1 0)))
                              (dl-add (dl-mul word (iv-num 256)) (at data (+ base j))))))
                    (push! out v) 0)
                (let* ((bits (fold (j 0 width) (word 0)
                              (logior word (shl (pos (at data (+ (* i width) j))) (* 8 j)))))
                       (sign (shl 1 (- (* width 8) 1))))
                  (push! out (if signed (iv-num (- (logxor bits sign) sign)) (shx-unsigned-word bits))) 0)))
              out)))))
(defun sf-host-output ((s node) (v node)) unit
  (let ((hex (if (= (tag v) "binary-output") (sf-hex-octets s (sf-pack-elements s (at v 3) (at v 0)))
                 (sf-hex-text (join (at v 0) "")))))
    (when (ci-ok s) (cp-host-io s "write" (get v 2) "" hex)
      (when (ci-ok s) (cp-invalidate-path s (get v 2))) (progn0))))
; SBCL src/code/fd-stream.lisp PICK-BACKUP-NAME, OPEN and CLOSE.
; Keep backup metadata on this open stream. Another stream on the same
; pathname must not inherit this stream's rollback or commit action.
(defun sf-rename-path ((s node) (old str) (new str)) unit
  (if (= (cp-host-root s) "")
    (progn (cp-rename-store s old new) (progn0))
    (progn (cp-host-io s "rename" old new "")
           (when (ci-ok s) (cp-invalidate-path s old) (cp-invalidate-path s new)))))
(defun sf-remove-path ((s node) (path str)) unit
  (unless (= (cp-host-root s) "") (cp-host-io s "delete" path "" "") (progn0))
  (when (ci-ok s) (cp-invalidate-path s path)))
(defun sf-complete-replacement ((s node) (v node) (abort bool)) unit
  (let* ((state (at v 4)) (path (get v 2)) (original (get state 0)) (transfer (at s 5)))
    ; WITH-OPEN-FILE may be unwinding a THROW, RETURN-FROM or condition.
    (set-at! s 5 (missing))
    (cond ((and abort (/= original "")) (sf-rename-path s original path))
          ((and abort (/= (tag state) "unlinked")) (sf-remove-path s path))
          ((and (not abort) (/= original "") (= (get state 1) "rename-and-delete"))
           (sf-remove-path s original))
          (else (progn0)))
    (when (ci-ok s) (set-at! s 5 transfer))))
(defun sf-start-replacement ((s node) (stream node) (mode str) (present bool)) node
  (let* ((path (get stream 2)) (backup (if present (cat path ".bak") "")))
    (when present (sf-rename-path s path backup))
    (when (ci-ok s)
      (set-at! stream 4 (two "replacement" (node backup) (node mode)))
      (sf-publish-output s stream)
      (when (and (not (ci-ok s)) present) (sf-complete-replacement s stream true)))
    (if (ci-ok s) stream (ci-nil))))
(defun sf-open ((s node) (args node)) node
  (let* ((spec (sf-resolve s (cf-text-view s (ci-arg args 0)))) (path (cp-name s spec))
         (dir (ci-kw (ci-opt args 1 "direction" (ci-keyword s "input"))))
         (io (= dir "io")) (output (or io (= dir "output"))) (probe (= dir "probe"))
         (existing (ci-opt args 1 "if-exists" (ci-keyword s "new-version")))
         (preserve (ci-has " append overwrite " (ci-kw existing)))
         (missing-file (ci-opt args 1 "if-does-not-exist"
                          (if probe (ci-nil) (ci-keyword s (if (and output (not preserve)) "create" "error")))))
         (old (sf-object s path)) (type (sf-file-element s (sf-expand-element-type s (ci-opt args 1 "element-type" (cr-atom s "character")))))
         (binary (sf-binary? type)) (present (or (found old) (cp-present path))))
    (when (= dir "input") (cp-trace-work s path))
    (when (= (tag s) "trace") (console "stderr" (cat4 "OPEN " dir " " (cat path "\n"))))
    (cond
      ((not (ci-ok s)) (ci-nil))
      ((or (= (cp-text spec) "") (/= (rem (size args) 2) 1)) (ci-bad s "invalid open arguments"))
      ((and (ci-null (ci-opt args 1 "allow-other-keys" (ci-nil)))
            (fold (i 0 (/ (- (size args) 1) 2)) (bad false)
              (or bad (not (ci-has " direction element-type if-exists if-does-not-exist external-format auto-close allow-other-keys "
                                    (ci-kw (at args (+ 1 (* i 2))))))))) (ci-bad s "unknown open keyword"))
      ((not (or probe output (= dir "input"))) (ci-unsupported s "open direction"))
      ((and output present (/= (cp-host-root s) "") (not (ci-null existing))
            (not (ci-has " new-version supersede error append overwrite rename rename-and-delete " (ci-kw existing))))
       (ci-unsupported s "build-root if-exists mode"))
      ((and output (/= (cp-host-root s) "") binary (= (sf-lane-size type) 0))
       (ci-unsupported s "binary file element type"))
      ((and output (/= (cp-host-root s) "")
            (ci-ok s) (not (= (tag (cp-host-io s "check" path "" "")) "0"))) (ci-nil))
      ((and (not present) (ci-null missing-file)) (ci-nil))
      ((and (not present) (/= (ci-kw missing-file) "create")) (ci-io-error s "file-error" path (cp-path path)))
      ((and output present (ci-null existing)) (ci-nil))
      ((and output present (= (ci-kw existing) "error")) (ci-io-error s "file-error" path (cp-path path)))
      ((and (not output) (found old) binary (/= (tag old) "binary")) (ci-type-error s "incompatible stream format"))
      (else
        (let* ((data
                 (cond
                   (output (let ((buf (node (if binary "binary" "buffer"))))
                     (when (and present preserve)
                       (cond ((and binary (found old)) (each old (lambda ((b node)) unit (push! buf b))))
                             ((and binary (/= (cp-host-root s) ""))
                              (each (sf-octets s path type) (lambda ((b node)) unit (push! buf b))))
                             (binary (ci-unsupported s "append binary host data") (progn0))
                             (else (put buf (if (found old) (cp-text old) (ca-source s path)))))) buf))
                   ((and probe present) (dl-text ""))
                   ((and (found old) (not binary) (= (tag old) "binary")) (sf-text s old))
                   ((and binary (found old)) old)
                   ((and present binary) (sf-octets s path type))
                   (present (sf-input-buffer s old path))
                   (else (let ((empty (if binary (node "binary") (dl-text ""))))
                           (if (= (cp-host-root s) "") (ci-put (at s 31) path empty)
                             (progn (cp-host-io s "write" path "" "") empty))))))
               (kind (if output (if binary "binary-output" "output-stream")
                                (if binary "binary-input" "input-stream"))))
          (let* ((mode (ci-kw existing))
                 (cursor (if (and output (= mode "append")) (if binary (size data) (bytes (join data ""))) 0))
                 (stream (add (add (add (two kind data (iv-num cursor)) (node path)) type) (dl-bool (not probe)))))
            (when output
              (push! (at stream 1) (node (if io "bidirectional" "write-only")))
              (unless binary (push! (at stream 1) (iv-num (bytes (join data ""))))))
            (let ((p (cp-as-path s spec "")))
              (when (cp-logical? p) (push! (at stream 2) p)))
            (if (and output (ci-ok s) (or (= mode "rename") (= mode "rename-and-delete")))
              (sf-start-replacement s stream mode present)
              stream)))))))
; SBCL native stream misc FINISH-OUTPUT/FORCE-OUTPUT publish pending
; output without closing. The overlay gets an independent snapshot, and
; trusted file writes retain the existing checked/atomic host path.
(defun sf-publish-output ((s node) (v node)) unit
  (unless (= (get v 4) "unlinked") (sf-publish-linked s v)))
(defun sf-publish-linked ((s node) (v node)) unit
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
           (ci-io-error s "stream-error" "closed stream" dest))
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
     (when (= (size (at v 4)) 2)
       (sf-complete-replacement s v (or abort (not (ci-ok s)))))
     (set-at! v 4 (ci-nil)) (ci-yes))
    ((sf-file? v) (ci-yes))
    ((sf-composite? v) (set-at! v 1 (ci-nil)) (ci-yes))
    ((sf-string-stream? v) (set-tag! v "closed-stream") (ci-yes))
    (else (ci-type-error s "close"))))
(defun sf-with ((s node) (env node) (spec node) (body node)) node
  (let* ((saved (at s 4)) (args (ce-args s env (ci-cdr spec) false))
         (stream (if (ci-ok s) (sf-open s args) (ci-nil)))
         (specials (ce-let-specials s body))
         (scope (ce-let-bind s env (ci-key (ci-car spec)) stream specials))
         (v (ce-body s (ce-special-scope scope specials) body)))
    (set-at! s 4 saved)
    (when (sf-file? stream) (sf-close s stream (not (ci-ok s))) (progn0)) v))
; Enumerate physical names separately from the in-image file overlay.
; Matching stays in the pathname layer and is shared with PATHNAME-MATCH-P.
(defun sf-directory-host ((s node) (glob str) (entries node)) unit
  (let* ((dir (cp-dir glob)) (data (node "octets")) (pattern (cp-fields s (cp-path glob)))
         (parts (dl-box (node "name"))))
    (when (sb-directory-raw (if (= dir "") "." dir) (sf-byte-table s) data)
      (each data (lambda ((b node)) unit
        (if (/= (pos b) 0) (push! (at parts 0) (at (at s 19) (pos b)))
          (let* ((name (join (at parts 0) "")) (path (cat dir name)))
            (dl-store parts (node "name"))
            (when (and (ci-ok s) (/= name ".") (/= name "..") (not (found (sf-object s path)))
                       (cp-path-match? s (cp-fields s (cp-path path)) pattern))
              (push! entries (cp-path path))))))))))
(defun sf-directory ((s node) (spec node)) node
  (let* ((glob (cp-name s spec)) (name (cp-file glob)) (entries (node "args")))
    (each (at s 31) (lambda ((bucket node)) unit
      (each bucket (lambda ((b node)) unit
        (when (and (found (at b 0)) (= (cp-dir glob) (cp-dir (tag b)))
                   (or (= name "*") (= name "*.*") (= name (cp-file (tag b)))
                       (and (begins name "*.") (= (cp-after (tag b) 46) (+ 1 (bytes (cp-stem (tag b)))))
                            (= (slice name 2 (bytes name)) (slice (tag b) (cp-after (tag b) 46) (bytes (tag b)))))))
          (push! entries (cp-path (tag b))))))))
    ; A version wildcard alone names the same physical file on Darwin.
    (if (or (repl-contains name "*") (repl-contains name "?") (repl-contains name "["))
      (sf-directory-host s glob entries)
      (when (and (= (size entries) 0) (cp-present glob))
        (push! entries (cp-path glob))))
    (dl-suffix entries 0)))
 ; Pinned SBCL FILE-POSITION in src/code/stream.lisp and GENESIS
; OUTPUT-GSPACE: binary file seeks are in element units, and writing
; overwrites at the cursor, zero-filling any formerly unallocated gap.
; SBCL compiler/main.lisp source offsets use FILE-POSITION on the
; source character file stream. The immutable UTF-8 buffer cursor is
; already measured in bytes; binary streams remain in element units.
(defun sf-position-end ((stream node)) i64
  (cond ((= (tag stream) "input-stream") (bytes (cp-text (at stream 0))))
        ((= (tag stream) "output-stream")
         (if (and (sf-file? stream) (> (size (at stream 1)) 1)) (pos (at (at stream 1) 1))
           (bytes (join (at stream 0) ""))))
        (else (size (at stream 0)))))
(defun sf-file-position ((s node) (args node) (stream node)) node
  (cond ((or (< (size args) 1) (> (size args) 2)) (ci-bad s "file-position"))
        ((and (sf-string-stream? stream) (= (tag stream) "output-stream"))
         (if (= (size args) 1) (iv-num (sf-position-end stream))
           (dl-bool (or (= (ci-kw (at args 1)) "end")
                        (ci-eql (at args 1) (iv-num (sf-position-end stream)))))))
        ((not (or (sf-open? stream) (= (tag stream) "input-stream")))
         (ci-wrong s "file-position" stream "file-stream"))
        ((= (size args) 1) (iv-num (pos (at stream 1))))
        (else
          (let ((value (at args 1)))
            (cond ((= (ci-kw value) "start") (move (at stream 1) 0) (ci-yes))
                  ((= (ci-kw value) "end") (move (at stream 1) (sf-position-end stream)) (ci-yes))
                  ((and (integer? (tag value)) (>= (pos value) 0))
                   (move (at stream 1) (pos value)) (ci-yes))
                  (else (ci-type-error s "file-position")))))))
(defun sf-write-text ((s node) (stream node) (text str)) unit
  (if (not (sf-file? stream))
    (progn
      (when (and (= (size stream) 2) (= (get stream 1) "fill-target"))
        (let ((target (at (at stream 1) 0)))
          (each (cf-sequence s (dl-text text)) (lambda ((c node)) unit
            (when (ci-ok s)
              (cf-call s (missing) "vector-push-extend" (two "args" c target)) (progn0))))))
      (put (at stream 0) text))
    (let* ((cursor (at stream 1)) (start (pos cursor)) (end (+ start (bytes text)))
           (buffer (at stream 0)) (length (sf-position-end stream)))
      (cond ((= start length) (put buffer text))
            ((> start length) (ci-io-error s "stream-error" "write beyond character file" stream) (progn0))
            (else
              (let ((old (join buffer "")))
                (set-at! stream 0 (one "buffer" (node (cat3 (slice old 0 start) text
                                             (slice old (dt-min end length) length))))))))
      (when (ci-ok s)
        (when (and (> end length) (> (size cursor) 1)) (move (at cursor 1) end))
        (move cursor end)))))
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
; SBCL src/code/stream.lisp misc operations. File positions and lengths
; on the Darwin character adapter are measured in UTF-8 bytes.
(defun sf-stream-property ((s node) (op str) (args node) (stream node) (object node)) node
  (cond ((/= (size args) (if (= op "file-string-length") 2 1)) (ci-bad s op))
        ((not (cf-type s stream (node "stream"))) (ci-wrong s op stream "stream"))
        (else
         (let ((v (sf-direction s stream (/= op "interactive-stream-p"))))
           (cond ((not (ci-ok s)) (ci-nil))
                 ((sf-closed? v) (ci-io-error s "stream-error" "closed stream" v))
                 ((= op "interactive-stream-p")
                  (dl-bool (and (ci-has " stdin stdout stderr " (tag v)) (= (console "tty" "") "yes"))))
                 ((= op "stream-external-format")
                  (ci-keyword s (if (and (sf-file? v) (ci-has " input-stream output-stream " (tag v)))
                                    "utf-8" "default")))
                 ((not (or (= (tag object) "char") (cf-string-object? object)))
                  (ci-type-error s op))
                 ((and (sf-file? v) (= (tag v) "output-stream"))
                  (iv-num (bytes (get (cf-text-view s object) 0))))
                 (else (ci-nil)))))))
(defun sf-valid-indices ((s node) (op str) (args node)) bool
  (let ((start (ci-opt args 2 "start" (iv-num 0))) (end (ci-opt args 2 "end" (ci-nil))))
    (cond ((not (cf-type s start (node "unsigned-byte"))) (ci-wrong s op start "unsigned-byte") false)
          ((not (or (ci-null end) (cf-type s end (node "unsigned-byte"))))
           (ci-exit s "error" (node "type-error")
             (add (add (two "condition" (node "type-error") (node op)) end)
               (dl-pair (ci-cl-symbol s "or") (ci-two (ci-cl-symbol s "null") (ci-cl-symbol s "unsigned-byte")))))
           false)
          (else true))))
 ; SBCL src/code/filesys.lisp ENSURE-DIRECTORIES-EXIST. Resolve
; string views for the filesystem, returning the original pathspec.
(defun sf-ensure-directories ((s node) (args node) (spec node)) node
  (let ((path (cf-text-view s spec)))
    (cond ((not (sp-valid s args "ensure-directories-exist" 1 -1 "verbose")) (ci-nil))
          ((not (cp-designator? path)) (cp-designator-error s "ensure-directories-exist" spec))
          ((dl-truth (cp-wild s (cp-fields s path) (ci-nil)))
           (ci-io-error s "file-error" "wild pathname" (cp-fields s path)))
          (else
           (let* ((dir (cp-dir (cp-name s path)))
                  (created (cond ((not (ci-ok s)) false)
                                 ((/= (cp-host-root s) "")
                                  (let ((r (cp-host-io s "mkdir" dir "" "")))
                                    (and (ci-ok s) (= (get r 0) "1"))))
                                 ((or (cp-present dir) (found (sf-object s dir))) false)
                                 (else (ci-put (at s 31) dir (node "directory")) true))))
             (when (and created (dl-truth (ci-opt args 1 "verbose" (ci-nil))))
               (ct-emit s (ci-var s "*standard-output*") (cat3 "; created directory " dir "\n")))
             (if (ci-ok s) (cf-dual spec created) (ci-nil)))))))
(defun sf-call ((s node) (op str) (args node) (x node) (y node)) node
  (cond
    ((and (ci-has " file-length stream-element-type open-stream-p " op) (/= (size args) 1)) (ci-bad s op))
    ((and (= op "read-byte") (not (sp-valid s args op 1 3 ""))) (ci-nil))
    ((and (= op "write-byte") (/= (size args) 2)) (ci-bad s op))
    ((and (= op "read-byte") (not (cf-type s x (node "stream")))) (ci-wrong s op x "stream"))
    ((and (= op "write-byte") (not (cf-type s y (node "stream")))) (ci-wrong s op y "stream"))
    ((and (= (tag x) "broadcast-stream") (ci-has " file-position file-string-length " op))
     (cond ((not (sp-arity s args op (if (= op "file-position") 1 2) 2)) (ci-nil))
           ((= (size (at x 0)) 0) (iv-num (if (= op "file-position") 0 1)))
           (else (sf-call s op args (sf-last-output s x) y))))
    ((ci-has " interactive-stream-p file-string-length stream-external-format " op)
     (sf-stream-property s op args x y))
    ((and (= (tag x) "synonym-stream") (ci-has " file-length file-position " op))
     (let ((resolved (sf-resolve s x)))
       (if (ci-ok s) (sf-call s op args resolved y) (ci-nil))))
    ((= op "ensure-directories-exist") (sf-ensure-directories s args x))
    ((or (= op "listen") (= op "clear-input")) (sf-input-control s op args x))
    ((= op "clear-output") (sf-flush s op args))
    ((= op "open") (sf-open s args))
    ((or (= op "read-sequence") (= op "write-sequence"))
     (if (and (sp-valid s args op 2 -1 "start end") (sf-valid-indices s op args))
       (sf-transfer s op args x y) (ci-nil)))
    ((= op "file-length")
     (cond ((= (tag x) "broadcast-stream")
            (if (= (size (at x 0)) 0) (iv-num 0)
              (sf-call s op args (sf-last-output s x) y)))
           ((not (sf-open? x)) (ci-wrong s op x "file-stream"))
           ((ci-has " input-stream output-stream " (tag x)) (iv-num (sf-position-end x)))
           (else (iv-num (size (at x 0))))))
    ((= op "close") (sf-close s x (dl-truth (ci-opt args 1 "abort" (ci-nil)))))
    ((= op "open-stream-p")
     (if (cf-type s x (node "stream")) (dl-bool (not (sf-closed? x))) (ci-wrong s op x "stream")))
    ((= op "stream-element-type") (sf-element-type s x))
    ((= op "file-position") (sf-file-position s args x))
    ((= op "write-byte")
     (let ((out (sf-direction s y true)))
       (cond ((sf-closed? out) (ci-io-error s "stream-error" "closed stream" out))
             ((= (tag out) "broadcast-stream")
              (each (at out 0) (lambda ((stream node)) unit
                (when (ci-ok s) (sf-call s op (two "args" x stream) x stream) (progn0)))) x)
             (else (sf-write-binary-byte s x out)))))
    ((= op "read-byte")
     (let ((in (sf-direction s x false)))
       (cond ((sf-closed? in) (ci-io-error s "stream-error" "closed stream" in))
             ((sf-multi-input? in) (sf-composite-byte s in args))
             ((and (sf-open? in) (= (tag in) "binary-input"))
              (let ((i (pos (at in 1))))
                (cond ((< i (size (at in 0))) (move (at in 1) (+ 1 i)) (at (at in 0) i))
                      ((and (> (size args) 1) (ci-null y)) (ci-arg args 2))
                      (else (ci-io-error s "end-of-file" op in)))))
             (else (ci-type-error s op)))))
    (else (ci-unsupported s op))))


; Decode the host's byte stream once. Only unsigned octet files can be
; imported this way. Typed data written by the image retains its elements.
(defun sf-read-octets ((s node) (path str)) node
  (let ((out (node "binary")) (octets (sf-byte-table s)))
    (if (sb-read-table-raw path octets out) out (ci-io-error s "file-error" path (cp-path path)))))
(defun sf-octets ((s node) (path str) (type node)) node
  (sf-unpack-elements s type (sf-read-octets s path)))
(defun sf-text ((s node) (data node)) node
  (let ((pieces (node "")))
    (each data (lambda ((x node)) unit
      (if (and (integer? (tag x)) (>= (pos x) 0) (<= (pos x) 255))
        (push! pieces (at (at s 19) (pos x))) (progn (ci-type-error s "not an octet stream") (progn0)))))
    (one "text" (node (join pieces "")))))
; SBCL src/code/stream.lisp READ-SEQUENCE/READ-FUNCTION and
; WRITE-SEQUENCE/WRITE-FUNCTION. Bound the active vector (including
; its fill pointer) before resolving any displaced backing storage.
(defun sf-transfer ((s node) (op str) (args node) (seq node) (stream node)) node
  (let* ((input (= op "read-sequence")) (leaf (sf-direction s stream (not input))))
    (if (and (ci-ok s) (>= (size args) 2) (sf-open? leaf)
             (= (tag leaf) (if input "binary-input" "binary-output"))
             (sf-octet-type? (at leaf 3)) (ca-vector-view? seq)
             (= (cq-element seq) "(unsigned-byte 8)"))
      (sf-transfer-vector s op args seq leaf input)
      (sf-transfer-elements s op args seq stream))))
(defun sf-transfer-vector ((s node) (op str) (args node) (seq node) (leaf node) (input bool)) node
  (let* ((n (pos (ca-view-length seq))) (opts (dx-tail args 2))
         (start (cq-limit s opts "start" 0 n)) (end (cq-limit s opts "end" n n))
         (buf (at leaf 0)) (cursor (at leaf 1)) (offset (pos cursor))
         (available (dt-max 0 (- (size buf) offset))) (requested (- end start))
         (count (if input (dt-min available requested) requested))
         (gap (if (or input (= count 0)) 0 (dt-max 0 (- offset (size buf)))))
         (steps (+ (+ count gap) (if (and input (< count requested)) 1 0))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((< end start) (ci-bad s op))
          ((= requested 0) (if input (iv-num start) seq))
          ((= count 0) (if (ci-budget s) (iv-num start) (ci-nil)))
          (else
           (let ((address (ca-address s seq (iv-num start))))
             (if (not (ci-ok s)) (ci-nil)
               (let* ((base (at address 0)) (index (pos (at address 1))))
                 (cond
                   ((or (< steps 0) (> steps (pos (at s 8)))
                        (/= (cq-element base) "(unsigned-byte 8)")
                        (not (sa-packed-storage? (at base 1)))
                        (> count (- (ca-total base) index)))
                    (sf-transfer-elements s op args seq leaf))
                   ((sb-octets-raw (at (at base 1) 0) buf (sf-byte-table s) index count offset input)
                    (move (at s 8) (- (pos (at s 8)) steps))
                    (move cursor (+ offset count))
                    (if input (iv-num (+ start count)) seq))
                   (else (ci-type-error s "not an octet"))))))))))
(defun sf-byte-table ((s node)) node
  (let ((old (ci-get (at s 21) "stream-octets")))
    (if (found old) old
      (ci-put (at s 21) "stream-octets" (fold (i 0 256) (v (node "")) (add v (iv-num i)))))))
(defun sf-transfer-elements ((s node) (op str) (args node) (seq node) (stream node)) node
  (let* ((readp (= op "read-sequence")) (items (cf-sequence s seq)) (n (size items))
         (opts (dx-tail args 2)) (start (cq-limit s opts "start" 0 n)) (end (cq-limit s opts "end" n n))
         (pos0 (iv-num start)) (leaf (sf-direction s stream (not readp)))
         (bytesp (or (ci-has " binary-input binary-output " (tag leaf))
                     (and readp (sf-multi-input? leaf) (< start end)
                          (= (tag (sf-available s leaf)) "binary-input"))
                     (and (not readp) (= (tag leaf) "broadcast-stream")
                          (= (tag (sf-last-output s leaf)) "binary-output")))))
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
          (let* ((item (at items (pos pos0))) (call (two "args" item stream)))
            (if bytesp (sf-call s "write-byte" call item stream)
              (ct-io s "write-char" call item stream))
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
