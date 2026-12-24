; Bounded object table adapted from SBCL's FASL eq-table/circularity-table
; in src/compiler/dump.lisp. Allocation and edge resolution are separate
; so shared and circular literals do not become duplicated trees.
; The private graph envelope carries numeric and text FOP payloads.
(defun fo-raw-tag? ((kind str)) bool
  (ci-has " function args bindings variable interpret call set block return-from bind active primary save restore code compiled-entry array " kind))
(defun fo-decimal? ((text str)) bool
  (let ((n (bytes text)) (start (if (= (peek text 0) 45) 1 0)))
    (and (> n start) (<= n 4096)
         (or (/= (peek text start) 48) (and (= n 1) (= start 0)))
         (fold (i start n) (ok true)
           (and ok (>= (byte-at text i) 48) (<= (byte-at text i) 57))))))
; Decode the previous textual number records as well as numeric FOPs.
(defun fo-real-fields-valid? ((r node) (start i64)) bool
  (let ((kind (get r start)) (num (get r (+ start 1))) (den (get r (+ start 2))) (sign (get r (+ start 3))))
    (and (ci-has " integer ratio single double " kind) (fo-decimal? num) (fo-decimal? den)
         (not (dl-neg? den)) (/= den "0")
         (or (/= kind "integer") (= den "1"))
         (or (/= kind "ratio") (/= den "1"))
         (or (= sign "") (and (= sign "negative-zero") (= num "0")
                              (ci-has " single double " kind))))))
(defun fo-real-from-fields ((r node) (start i64)) node
  (let* ((kind (get r start)) (num (sx-integer (node (get r (+ start 1)))))
         (den (sx-integer (node (get r (+ start 2))))) (sign (get r (+ start 3)))
         (exact (dl-ratio num den)))
    (cond ((ci-has " integer ratio " kind) exact)
          ((= sign "negative-zero") (two kind (iv-num 0) (node "negative-zero")))
          (else (dl-to-float exact kind)))))
(defun fo-graph-kind ((v node)) str
  (let ((k (tag v)))
    (cond ((= k "") "missing") ((or (= k "nil") (= k "t")) k)
          ((fo-decimal? k) "integer") ((= k "sym") "symbol") ((= k "pkg") "package")
          ((or (> (nf-float-code v) 0) (sa-packed-storage? v)) "numeric-fop")
          ((ci-has " ratio single double " k) "real") ((= k "complex") "complex")
          ((or (= k "text") (= k "char") (= k "pair") (= k "vector") (= k "code-bytes") (= k "bits") (= k "path")) k)
          ((fo-raw-tag? k) "raw") (else "unsupported"))))
(defun fo-identity? ((kind str)) bool
  (ci-has " symbol text pair vector raw code-bytes bits path numeric-fop package " kind))
(defun fo-index ((objects node) (value node)) i64
  (let ((kind (fo-graph-kind value)))
    (fold (i 0 (size objects)) (idx -1)
      (if (>= idx 0) idx
        (let ((old (at objects i)))
          (if (and (= kind (fo-graph-kind old))
                   (if (fo-identity? kind) (same-node? value old)
                     (and (ci-has " nil t missing integer " kind) (= (tag value) (tag old)))))
            i idx))))))
(defun fo-ref ((s node) (objects node) (value node)) node
  (let ((idx (fo-index objects value)))
    (if (>= idx 0) (iv-num idx)
      (if (>= (size objects) 8192) (ci-unsupported s "FASL object table limit")
        (let ((ref (iv-num (size objects)))) (push! objects value) ref)))))
 ; Port SBCL DUMP-PACKAGE: save the primary name, not the live symbol table.
(defun fo-package-record ((s node) (pkg node)) node
  (let ((name (get pkg 0)))
    (if (and (fo-package-name? name) (same-node? pkg (ci-package s name)))
      (one "package" (node name))
      (ci-error s "file-error" "cannot dump deleted or unregistered package"))))
(defun fo-package-object ((s node) (record node)) node
  (let* ((name (get record 0)) (pkg (ci-package s name)))
    (if (and (found pkg) (= (get pkg 0) name)) pkg
      (ci-error s "file-error" (cat "FASL package missing: " name)))))
(defun fo-record ((s node) (objects node) (value node)) node
  (let ((kind (fo-graph-kind value)))
    (cond ((= kind "unsupported") (ci-unsupported s (cat "FASL object " (tag value))))
          ((= kind "package") (fo-package-record s value))
          ((= kind "symbol")
           (add (two kind (node (get value 2)) (node (cs-spelling value))) (node (ci-key value))))
          ((= kind "code-bytes")
           (if (= (tag (fp-machine-unpack value)) "invalid-code")
             (ci-error s "file-error" "invalid compiled code section") value))
          ((= kind "numeric-fop")
           (if (sa-packed-storage? value) (sa-dump-storage value) (nf-dump-float value)))
          ((= kind "bits") (one kind (node (join value ""))))
          ((= kind "path") (one kind (node (get value 0))))
          ((ci-has " integer real complex " kind) (nf-dump-exact value))
          ((or (= kind "text") (= kind "char"))
           (if (> (bytes (get value 0)) 1048576) (ci-unsupported s "FASL string limit") (tf-dump value)))
          ((or (= kind "nil") (= kind "t") (= kind "missing")) (node kind))
          ((> (size value) 4096) (ci-unsupported s "FASL object arity limit"))
          (else
            (let ((rec (node kind)))
              (when (= kind "raw") (push! rec (node (tag value))))
              (fold (i 0 (size value)) (dummy 0)
                (when (ci-ok s) (push! rec (fo-ref s objects (at value i)))) 0) rec)))))
(defun fo-freeze ((s node) (root node)) node
  (let ((objects (one "objects" root)) (table (node "graph")) (idx (node "0")))
    (while (and (ci-ok s) (< (pos idx) (size objects)))
      (push! table (fo-record s objects (at objects (pos idx))))
      (set-tag! idx (decimal (+ 1 (pos idx)))))
    (if (ci-ok s) table (ci-nil))))
(defun fo-edge-start ((record node)) i64
  (if (= (tag record) "raw") 1 0))
(defun fo-edge-record? ((record node)) bool
  (ci-has " pair vector raw " (tag record)))
(defun fo-valid-edges? ((record node) (n i64)) bool
  (and (<= (- (size record) (fo-edge-start record)) 4096)
       (fold (i (fo-edge-start record) (size record)) (ok true)
         (let ((ref (at record i)))
           (and ok (integer? (tag ref)) (>= (pos ref) 0) (< (pos ref) n))))))
(defun fo-valid-record? ((record node) (n i64)) bool
  (let ((kind (tag record)) (len (size record)))
    (cond ((fo-edge-record? record)
           (and (or (/= kind "pair") (= len 2))
                (or (/= kind "raw") (and (> len 0) (fo-raw-tag? (get record 0))
                                       (or (/= (get record 0) "array") (= len 3))))
                (fo-valid-edges? record n)))
          ((= kind "numeric-fop") (nf-valid? record))
          ((= kind "text-fop") (tf-valid? record))
          ((= kind "code-bytes") (/= (tag (fp-machine-unpack record)) "invalid-code"))
          ((= kind "bits")
           (and (= len 1) (fold (i 0 (bytes (get record 0))) (ok true)
             (and ok (or (= (byte-at (get record 0) i) 48) (= (byte-at (get record 0) i) 49))))))
          ((= kind "path") (and (= len 1) (fo-utf8? (get record 0))))
          ((= kind "real") (and (= len 4) (fo-real-fields-valid? record 0)))
          ((= kind "complex") (and (= len 8) (fo-real-fields-valid? record 0) (fo-real-fields-valid? record 4)))
          ((= kind "integer") (and (= len 1) (fo-decimal? (get record 0))))
          ((= kind "text") (and (= len 1) (fo-utf8? (get record 0))))
          ((= kind "char") (and (= len 1) (> (bytes (get record 0)) 0)
                               (= (fo-utf8-width (get record 0) 0) (bytes (get record 0)))))
          ((= kind "symbol") (= len 3))
          ((= kind "package") (and (= len 1) (fo-package-name? (get record 0))))
          ((ci-has " nil t missing " kind) (= len 0))
          (else false))))
(defun fo-symbol ((s node) (record node)) node
  (let ((home (get record 0)) (spelling (get record 1)) (key (get record 2)))
    (cond ((= home "")
           (let ((fresh (ci-gen s (lower spelling))))
             (ci-exact-sym (lower spelling) (ci-key fresh) "" spelling)))
          ; The parser uses three private pseudo-symbols, not an actual
          ; user package. Restore only their exact canonical identities.
          ((= home "lispect-reader")
           (if (and (ci-has " quasiquote unquote unquote-splicing " key)
                    (= spelling (dialect-upper key)))
             (ci-sym key key home)
             (ci-error s "file-error" "invalid FASL reader token")))
          ((and (= home "lispect") (begins key "%special:"))
           (let ((name (slice key 9 (bytes key))))
             (if (and (sh-standard-macro? name) (= spelling (dialect-upper name)))
               (ci-sym name key home)
               (ci-error s "file-error" "invalid FASL private special token"))))
          (else
            (let ((pkg (ci-package s home)))
              (if (not (found pkg)) (ci-error s "file-error" (cat "FASL package missing: " home))
                (let ((symbol (cs-intern pkg spelling true)))
                  (if (and (= (ci-key symbol) key) (= (get symbol 2) home)) symbol
                    (ci-error s "file-error" (cat4 "FASL symbol identity changed: " home ":" (cat3 spelling " expected " (cat3 key " got " (ci-key symbol)))))))))))))
(defun fo-shell ((s node) (record node)) node
  (let ((kind (tag record)) (n (size record)))
    (cond ((= kind "missing") (missing))
          ((or (= kind "nil") (= kind "t")) (node kind))
          ((= kind "code-bytes") record)
          ((= kind "numeric-fop")
           (cond ((= (get record 0) "43") (sa-load-storage s record))
                 ((<= (pos (at record 0)) 40) (sx-integer (nf-load-exact record)))
                 (else (nf-load-float record))))
          ((= kind "text-fop")
           (let ((value (tf-load s record)))
             (if (= (tag value) "text") (sb-string-raw (get value 0)) value)))
          ((= kind "bits") (sb-bits-raw (dl-bit-vector (get record 0))))
          ((= kind "path") (cp-path (get record 0)))
          ((= kind "real") (fo-real-from-fields record 0))
          ((= kind "complex") (dl-complex (fo-real-from-fields record 0) (fo-real-from-fields record 4)))
          ((= kind "integer") (sx-integer (node (get record 0))))
          ((= kind "symbol") (fo-symbol s record))
          ((= kind "package") (fo-package-object s record))
          ((= kind "text") (sb-string-raw (get record 0)))
          ((= kind "char") (one "char" (node (get record 0))))
          ((= kind "pair") (dl-pair (ci-nil) (ci-nil)))
          ((= kind "vector") (dl-vector (fold (i 0 n) (v (node "args")) (add v (ci-nil)))))
          (else (fold (i 1 n) (v (node (get record 0))) (add v (ci-nil)))))))
(defun fo-array-valid? ((v node)) bool
  (if (/= (tag v) "array") true
    (let ((shape (at v 0)) (items (at v 1)))
      (and (= (size v) 2) (= (tag shape) "vector")
           (or (= (tag items) "vector") (sa-packed-storage? items))
           (< (size shape) 64)
           (= (fold (i 0 (size shape)) (total 1)
                (let ((dim (at shape i)))
                  (if (or (< total 0) (not (integer? (tag dim))) (< (pos dim) 0)
                          (> (pos dim) 1000000) (> (* total (pos dim)) 1000000))
                    -1 (* total (pos dim)))))
              (if (sa-packed-storage? items) (size (at items 0)) (size items)))))))
(defun fo-thaw ((s node) (table node)) node
  (let ((n (size table)))
    (if (or (/= (tag table) "graph") (= n 0) (> n 8192)
            (not (fold (i 0 n) (ok true) (and ok (fo-valid-record? (at table i) n)))))
      (ci-error s "file-error" "invalid FASL object table")
      (let ((objects (node "objects")))
        (fold (i 0 n) (dummy 0) (when (ci-ok s) (push! objects (fo-shell s (at table i)))) 0)
        (when (ci-ok s)
          (fold (i 0 n) (dummy 0)
            (let ((record (at table i)))
              (when (fo-edge-record? record)
                (fold (j (fo-edge-start record) (size record)) (k 0)
                  (set-at! (at objects i) (- j (fo-edge-start record)) (at objects (pos (at record j)))) 0))) 0))
        (if (and (ci-ok s) (fold (i 0 n) (ok true) (and ok (fo-array-valid? (at objects i)))))
          (at objects 0) (ci-error s "file-error" "invalid FASL array shape"))))))

; Private versioned object-table byte stream. References use the SBCL varint
; codec, never printable Lisp source or a host-pointer value.
(defun fo-kinds () node (read-all "missing nil t integer symbol text char pair vector raw code-bytes bits path real complex numeric-fop text-fop package"))
(defun fo-opcode ((kind str)) i64
  (let ((kinds (fo-kinds)))
    (fold (i 0 (size kinds)) (idx -1) (if (= (get kinds i) kind) i idx))))
(defun fo-put-u32 ((out node) (value i64)) unit
  (each (fp-varint-write value) (lambda ((b node)) unit (push! out b))))
(defun fo-put-text ((out node) (value str)) unit
  (fo-put-u32 out (bytes value))
  (fold (i 0 (bytes value)) (dummy 0) (push! out (iv-num (byte-at value i))) 0)
  (progn0))
(defun fo-put-record ((out node) (record node)) unit
  (let ((kind (tag record)))
    (fo-put-u32 out (fo-opcode kind))
    (cond ((or (= kind "code-bytes") (= kind "numeric-fop") (= kind "text-fop"))
           (fo-put-u32 out (size record))
           (each record (lambda ((b node)) unit (push! out b))))
          ((fo-edge-record? record)
           (when (= kind "raw") (fo-put-text out (get record 0)))
           (fo-put-u32 out (- (size record) (fo-edge-start record)))
           (fold (i (fo-edge-start record) (size record)) (dummy 0)
             (fo-put-u32 out (pos (at record i))) 0) (progn0))
          ((ci-has " integer text char symbol bits path real complex package " kind)
           (fold (i 0 (size record)) (dummy 0) (fo-put-text out (get record i)) 0) (progn0))
          (else (progn0)))))
(defun fo-record-small? ((record node)) bool
  (or (fo-edge-record? record) (= (tag record) "code-bytes") (= (tag record) "numeric-fop") (= (tag record) "text-fop")
      (fold (j 0 (size record)) (ok true) (and ok (<= (bytes (get record j)) 1048576)))))
(defun fo-emit-record ((s node) (out node) (record node)) unit
  (if (not (fo-record-small? record))
    (progn (ci-unsupported s "FASL string limit") (progn0))
    (progn (fo-put-record out record)
           (when (> (size out) 16777216) (ci-unsupported s "FASL byte limit") (progn0)))))
(defun fo-encode ((s node) (root node)) node
  (let ((table (fo-freeze s root)) (out (node "octets")))
    (when (ci-ok s)
      (fo-put-text out "LPCG1")
      (fo-put-u32 out (size table))
      (fold (i 0 (size table)) (dummy 0)
        (when (ci-ok s) (fo-emit-record s out (at table i))) 0))
    (if (ci-ok s) out (ci-nil))))
(defun fo-read-u32 ((s node) (reader node)) i64
  (let ((reply (fp-varint-read (at reader 0) (pos (at reader 1)))))
    (if (/= (tag reply) "varint")
      (progn (ci-error s "file-error" "malformed FASL integer") 0)
      (progn (set-at! reader 1 (at reply 1)) (pos (at reply 0))))))
(defun fo-continuation? ((c i64)) bool (and (>= c 128) (<= c 191)))
(defun fo-utf8-width ((text str) (i i64)) i64
  (let ((a (peek text i)) (b (peek text (+ i 1))) (c (peek text (+ i 2))) (d (peek text (+ i 3))))
    (cond ((and (> a 0) (< a 128)) 1)
          ((and (= a 192) (= b 128)) 2)
          ((and (>= a 194) (<= a 223) (fo-continuation? b)) 2)
          ((and (>= a 224) (<= a 239) (fo-continuation? b) (fo-continuation? c)
                (or (/= a 224) (>= b 160)) (or (/= a 237) (< b 160))) 3)
          ((and (>= a 240) (<= a 244) (fo-continuation? b) (fo-continuation? c) (fo-continuation? d)
                (or (/= a 240) (>= b 144)) (or (/= a 244) (<= b 143))) 4)
          (else 0))))
(defun fo-utf8? ((text str)) bool
  (let ((cursor (node "0")) (valid (node "yes")))
    (while (and (= (tag valid) "yes") (< (pos cursor) (bytes text)))
      (let ((n (fo-utf8-width text (pos cursor))))
        (if (= n 0) (set-tag! valid "no") (set-tag! cursor (decimal (+ n (pos cursor)))))))
    (= (tag valid) "yes")))
(defun fo-read-text ((s node) (reader node)) str
  (let* ((n (fo-read-u32 s reader)) (at0 (pos (at reader 1))) (source (at reader 0))
         (pieces (node "")))
    (if (or (> n 1048576) (> n (- (size source) at0)) (not (ci-ok s)))
      (progn (ci-error s "file-error" "malformed FASL string length") "")
      (progn
        (fold (i at0 (+ at0 n)) (dummy 0)
          (let* ((b (at source i)) (k (if (integer? (tag b)) (pos b) -1)))
            (if (or (<= k 0) (> k 255)) (progn (ci-error s "file-error" "malformed FASL string byte") (progn0))
              (push! pieces (at (at s 19) k)))) 0)
        (set-at! reader 1 (iv-num (+ at0 n)))
        (let ((text (join pieces "")))
          (if (fo-utf8? text) text (progn (ci-error s "file-error" "invalid FASL UTF-8") "")))))))
(defun fo-read-blob ((s node) (reader node) (record node) (limit i64)) unit
  (let* ((n (fo-read-u32 s reader)) (start (pos (at reader 1))) (source (at reader 0)))
    (if (or (> n limit) (> n (- (size source) start)))
      (progn (ci-error s "file-error" "invalid FASL data length") (progn0))
      (progn
        (fold (i start (+ start n)) (dummy 0)
          (push! record (at source i)) 0)
        (set-at! reader 1 (iv-num (+ start n)))))))
(defun fo-read-record ((s node) (reader node)) node
  (let* ((code (fo-read-u32 s reader)) (kinds (fo-kinds)))
    (if (or (not (ci-ok s)) (>= code (size kinds))) (ci-error s "file-error" "unknown FASL opcode")
      (let* ((kind (get kinds code)) (record (node kind)))
        (cond
          ((= kind "code-bytes") (fo-read-blob s reader record 4194309))
          ((= kind "numeric-fop") (fo-read-blob s reader record 16777216))
          ((= kind "text-fop") (fo-read-blob s reader record 4194309))
          ((fo-edge-record? record)
           (when (= kind "raw") (push! record (node (fo-read-text s reader))))
           (let ((n (fo-read-u32 s reader)))
             (if (> n 4096) (progn (ci-error s "file-error" "invalid FASL arity") (progn0))
               (progn (fold (i 0 n) (dummy 0)
                 (when (ci-ok s) (push! record (iv-num (fo-read-u32 s reader)))) 0) (progn0)))))
          ((ci-has " integer text char symbol bits path real complex package " kind)
           (fold (i 0 (cond ((= kind "symbol") 3) ((= kind "real") 4) ((= kind "complex") 8) (else 1))) (dummy 0)
             (when (ci-ok s) (push! record (node (fo-read-text s reader)))) 0) (progn0))
          (else (progn0)))
        record))))
(defun fo-decode ((s node) (octets node)) node
  (if (> (size octets) 16777216) (ci-error s "file-error" "FASL byte limit")
    (let* ((reader (two "reader" octets (iv-num 0))) (magic (fo-read-text s reader)) (n (fo-read-u32 s reader))
           (table (node "graph")))
      (if (or (not (ci-ok s)) (/= magic "LPCG1") (= n 0) (> n 8192))
        (ci-error s "file-error" "invalid FASL object table header")
        (progn
          (fold (i 0 n) (dummy 0) (when (ci-ok s) (push! table (fo-read-record s reader))) 0)
          (if (and (ci-ok s) (= (pos (at reader 1)) (size octets))) (fo-thaw s table)
            (ci-error s "file-error" "truncated or trailing FASL bytes")))))))

; File compiler record: keep the function's reader-resolved metadata and
; constant pool as an object graph, and the actual emitted code as packed
; 32-bit instructions. Never serialize an mmap pointer or reread Lisp source.
; Only persistent DEFUNs need to retain the unlinked instruction words.
; Slot 2 stays available to the live image for its operand cache.
(defun fo-file-entry ((s node) (form node)) node
  (if (and (ci-pair form) (= (ci-key (ci-car form)) "defun")
           (= (tag (ci-first form 1)) "sym") (dl-kind (ci-first form 2) "listp"))
    (let* ((name (ci-first form 1)) (forms (ci-cdr (ci-cdr form)))
           (f (ce-fn (missing) name forms)) (pool (node "args"))
           (ir (sx-sequence s (missing) (ci-cdr forms) 0)))
      (if (not (ci-ok s)) (ci-nil)
        (let* ((words (sx-code-words (sx-lower pool (sn-partition s ir 0))))
               (code (sb-link-raw words)))
          (if (= (tag code) "machine-code")
            (two "install-compiled" name
              (cg-compiled-function f (add (add (two "unit" code pool) (node "fragments")) (node words))))
            (ci-error s "error" (tag code))))))
    form))
(defun fo-file-freeze-entry ((s node) (form node)) node
  (if (/= (tag form) "install-compiled") form
    (let* ((compiled (at form 1)) (unit-data (at compiled 1)))
      (if (or (/= (tag compiled) "compiled") (/= (size unit-data) 4))
        (ci-error s "file-error" "cannot persist compiled function")
        (let ((packed (fp-machine-pack (get unit-data 3))))
          (if (/= (tag packed) "octets") (ci-error s "file-error" "cannot persist code section")
            (progn (set-tag! packed "code-bytes")
              (add (add (two "compiled-entry" (at form 0) (at compiled 0)) (at unit-data 1)) packed))))))))
; Integrity seal on the canonical hex encoding of the payload. This
; detects corruption, not adversarial authenticity; the caller must
; explicitly identify a trusted build root before linking machine code.
(defun fo-hash ((s node) (octets node)) str
  (let* ((hex (sf-hex-octets s octets))
         (reply (run-process (two "/usr/bin/shasum" (node "-a") (node "256")) hex))
         (raw (get reply 0)) (digest (slice raw 0 (dt-min 64 (bytes raw)))))
    (if (and (= (tag reply) "0") (= (bytes digest) 64)
             (fold (i 0 64) (ok true)
               (let ((c (byte-at digest i)))
                 (and ok (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102)))))))
      digest (progn (ci-error s "file-error" "FASL checksum unavailable") ""))))
(defun fo-seal ((s node) (payload node)) node
  (let ((out (node "octets")) (header (cat "LPCF2" (fo-hash s payload))))
    (if (not (ci-ok s)) (ci-nil)
      (progn
        (fold (i 0 (bytes header)) (dummy 0) (push! out (iv-num (byte-at header i))) 0)
        (each payload (lambda ((b node)) unit (push! out b))) out))))
(defun fo-unseal ((s node) (octets node)) node
  (if (or (< (size octets) 69) (> (size octets) 16777285))
    (ci-error s "file-error" "invalid FASL file size")
    (let ((head0 (node "")) (payload (node "octets")))
      (fold (i 0 69) (dummy 0)
        (let* ((b (at octets i)) (k (if (integer? (tag b)) (pos b) -1)))
          (if (or (< k 32) (> k 126)) (progn (ci-error s "file-error" "invalid FASL file header") (progn0))
            (push! head0 (at (at s 19) k)))) 0)
      (fold (i 69 (size octets)) (dummy 0) (push! payload (at octets i)) 0)
      (let ((head1 (join head0 "")))
        (if (and (ci-ok s) (= (slice head1 0 5) "LPCF2") (= (slice head1 5 69) (fo-hash s payload)) (ci-ok s))
          payload (ci-error s "file-error" "invalid FASL checksum"))))))
; SBCL FASL output records package references separately from object
; references (src/compiler/dump.lisp). A file may declare a new package
; before any of its symbols are needed. Do not invent undeclared packages.
(defun fo-package-name? ((name str)) bool
  (and (> (bytes name) 0) (<= (bytes name) 128) (= (lower name) name) (fo-utf8? name)))
(defun fo-package-list ((s node) (records node)) node
  (let ((names (node "names")))
    (each records (lambda ((form node)) unit
      (when (and (ci-ok s) (ci-pair form) (= (ci-key (ci-car form)) "defpackage"))
        (let ((name (ci-name (ci-first form 1))))
          (if (not (fo-package-name? name))
            (progn (ci-error s "file-error" "invalid FASL package declaration") (progn0))
            (unless (found (lookup names name)) (push! names (node name))))))))
    (when (> (size names) 256) (ci-error s "file-error" "FASL package count limit") (progn0))
    names))
(defun fo-file-payload ((s node) (names node) (graph node)) node
  (let ((out (node "octets")))
    (fo-put-text out "LPCP1")
    (fo-put-u32 out (size names))
    (each names (lambda ((name node)) unit (fo-put-text out (tag name))))
    (each graph (lambda ((b node)) unit (push! out b)))
    (if (> (size out) 16777216) (ci-error s "file-error" "FASL payload limit") out)))
(defun fo-read-file-payload ((s node) (payload node)) node
  (let* ((reader (two "reader" payload (iv-num 0))) (magic (fo-read-text s reader)) (n (fo-read-u32 s reader))
         (names (node "names")) (graph (node "octets")))
    (if (or (not (ci-ok s)) (/= magic "LPCP1") (> n 256))
      (ci-error s "file-error" "invalid FASL package header")
      (progn
        (fold (i 0 n) (dummy 0)
          (when (ci-ok s)
            (let ((name (fo-read-text s reader)))
              (if (or (not (fo-package-name? name)) (found (lookup names name)))
                (progn (ci-error s "file-error" "invalid FASL package name") (progn0))
                (push! names (node name))))) 0)
        (if (or (not (ci-ok s)) (>= (pos (at reader 1)) (size payload)))
          (ci-error s "file-error" "invalid FASL graph payload")
          (progn (fold (i (pos (at reader 1)) (size payload)) (dummy 0) (push! graph (at payload i)) 0)
                 (two "file-data" names graph)))))))
(defun fo-create-package-shells ((s node) (names node)) node
  (let ((created (node "names")))
    (each names (lambda ((name node)) unit
      (unless (found (ci-package s (tag name)))
        (ci-new-pkg s (tag name)) (push! created name))))
    created))
(defun fo-package-list-equal? ((a node) (b node)) bool
  (and (= (size a) (size b)) (fold (i 0 (size a)) (ok true) (and ok (= (get a i) (get b i))))))
(defun fo-rollback-packages ((s node) (created node)) unit
  (each created (lambda ((name node)) unit (ci-put (at s 3) (tag name) (missing)) (progn0))))
(defun fo-file-freeze ((s node) (code node)) node
  (let ((records (node "code")) (names (fo-package-list s code)))
    (each code (lambda ((form node)) unit
      (when (ci-ok s) (push! records (fo-file-freeze-entry s form)))))
    (if (ci-ok s)
      (let* ((graph (fo-encode s records)) (payload (if (ci-ok s) (fo-file-payload s names graph) (ci-nil))))
        (if (ci-ok s) (fo-seal s payload) (ci-nil)))
      (ci-nil))))
(defun fo-compiled-entry? ((form node)) bool
  (if (/= (tag form) "compiled-entry") true
    (and (= (size form) 4) (= (tag (at form 0)) "sym")
         (= (tag (at form 1)) "function") (= (size (at form 1)) 3)
         (same-node? (at form 0) (at (at form 1) 0))
         (not (found (at (at form 1) 2))) (= (tag (at form 2)) "args")
         (= (tag (at form 3)) "code-bytes")
         (/= (tag (fp-machine-unpack (at form 3))) "invalid-code"))))
(defun fo-file-thaw-entry ((s node) (form node)) node
  (if (/= (tag form) "compiled-entry") form
    (let* ((words (tag (fp-machine-unpack (at form 3)))) (code (sb-link-raw words)))
      (if (/= (tag code) "machine-code") (ci-error s "file-error" "FASL code link failed")
        (two "install-compiled" (at form 0)
             (cg-compiled-function (at form 1) (add (two "unit" code (at form 2)) (node "fragments"))))))))
(defun fo-file-thaw ((s node) (octets node)) node
  (let* ((payload (fo-unseal s octets)) (data (if (ci-ok s) (fo-read-file-payload s payload) (ci-nil))))
    (if (not (ci-ok s)) (ci-nil)
      (let* ((names (at data 0)) (created (fo-create-package-shells s names))
             (records (fo-decode s (at data 1))) (out (node "code")))
        (if (or (not (ci-ok s)) (/= (tag records) "code")
                (not (fo-package-list-equal? names (fo-package-list s records)))
                (not (fold (i 0 (size records)) (ok true) (and ok (fo-compiled-entry? (at records i))))))
          (ci-error s "file-error" "invalid FASL file records")
          (progn
            (each records (lambda ((form node)) unit
              (when (ci-ok s) (push! out (fo-file-thaw-entry s form))))) (ci-nil)))
        (if (ci-ok s) out (progn (fo-rollback-packages s created) (ci-nil)))))))
