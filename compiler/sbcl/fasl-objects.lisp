; Bounded object table adapted from SBCL's FASL eq-table/circularity-table
; in src/compiler/dump.lisp. Allocation and edge resolution are separate
; so shared and circular literals do not become duplicated trees.
; The private graph envelope carries numeric and text FOP payloads.
(defun fo-raw-tag? ((kind str)) bool
  (ci-has " function args bindings variable interpret call set block return-from bind active primary save restore code compiled-entry load-component array closure runtime-template unit flet-bindings labels-bindings macro-bindings function-ref defun defmacro region special-references names intrinsic suspend resumed-value tail-self wide-call wide-mv slot-write range-membership dotimes dolist tagbody tags blocks label go load-time mv-call mv-bind nth-value catch throw restart-case clause restart-options unwind hash-place flat-qq multiple-value-list second-values " kind))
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
          ((fo-decimal? k) "integer") ((= k "sym") "symbol") ((= k "pkg") "package") ((= k "struct") "structure")
          ((or (> (nf-float-code v) 0) (sa-packed-storage? v)) "numeric-fop")
          ((ci-has " ratio single double " k) "real") ((= k "complex") "complex")
          ((or (= k "text") (= k "char") (= k "pair") (= k "vector") (= k "code-bytes") (= k "bits") (= k "path")) k)
          ((fo-raw-tag? k) "raw") (else "unsupported"))))
(defun fo-identity? ((kind str)) bool
  (ci-has " symbol text pair vector raw code-bytes bits path numeric-fop package structure " kind))
; Freeze never mutates the input graph. A bounded shallow key partitions
; immutable objects; colliding keys still require exact identity or scalar
; equality. Bounded depth handles circular literals without recursion cycles.
; Real SBCL ARM64 compiler units can exceed 64K graph objects. Keep
; a finite 256K cap shared by freeze/thaw/decode, with the existing
; independent 16 MiB serialized byte and 4096-edge arity bounds.
(defun fo-object-limit () i64 262144)
(defun fo-key ((value node) (depth i64)) str
  (let* ((text (tag value)) (n (bytes text)) (arity (size value))
         (prefix (cat3 (decimal n) ":" (slice text 0 (if (> n 32) 32 n))))
         (key (one "parts" (node (cat3 prefix "/" (decimal arity))))))
    ; Packed lanes are unboxed numeric payloads, not graph edges. Their
    ; owning storage object is deduplicated by exact node identity.
    (when (and (> depth 0) (/= text "numeric-data"))
      (fold (i 0 (if (> arity 2) 2 arity)) (dummy 0)
        (put key (fo-key (at value i) (- depth 1))) 0))
    (join key "|")))
(defun fo-index-kind ((value node)) str
  (let ((kind (fo-graph-kind value)))
    (cond ((fo-identity? kind) "identity")
          ((ci-has " nil t missing integer " kind) "scalar")
          (else ""))))
(defun fo-index ((state node) (value node) (mode str) (key str)) i64
  (if (= mode "") -1
    (let ((bucket (ci-bucket (at state 1) key)) (objects (at state 0)))
      (fold (i 0 (size bucket)) (idx -1)
        (let* ((entry (at bucket i)) (old (at objects (pos (at entry 0)))))
          (if (and (< idx 0) (= (tag entry) key)
                   (if (= mode "identity") (same-node? value old) (= (tag value) (tag old))))
            (pos (at entry 0)) idx))))))
(defun fo-ref ((s node) (state node) (value node)) node
  (let* ((objects (at state 0)) (mode (fo-index-kind value))
         (key (cond ((= mode "identity") (fo-key value 2)) ((= mode "scalar") (tag value)) (else "")))
         (idx (fo-index state value mode key)))
    (if (>= idx 0) (iv-num idx)
      (if (>= (size objects) (fo-object-limit)) (ci-unsupported s "FASL object table limit")
        (let ((ref (iv-num (size objects))))
          (push! objects value)
          (unless (= mode "") (push! (ci-bucket (at state 1) key) (one key ref)))
          ref)))))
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
 ; A structure is dumpable only when the already-installed MAKE-LOAD-FORM
; method explicitly saves every slot. Do not invent a generic method.
(defun fo-saving-slots-method? ((s node) (value node)) bool
  (let* ((g (ci-get (at s 1) "make-load-form"))
         (m (if (= (tag g) "generic") (cg-select s g (one "args" value)) (missing)))
         (f (if (found m) (at m 1) (missing))))
    (if (/= (tag f) "compiled") false
      (let* ((forms (at (at f 0) 1)) (params (ci-car forms))
             (body (dl-box (ci-cdr forms))))
        (while (and (ci-more body) (or (= (tag (ci-car (at body 0))) "text")
                      (= (ci-key (ci-car (ci-car (at body 0)))) "declare"))) (ci-next body))
        (let* ((call (ci-car (at body 0))) (args (ci-cdr call)))
          (and (ci-null (ci-cdr (at body 0))) (= (ci-key (ci-car call)) "make-load-form-saving-slots")
               (ci-eql (ci-car args) (ci-car params))
               (or (ci-null (ci-cdr args))
                   (and (= (ci-kw (ci-first args 1)) "environment")
                        (= (ci-name (ci-first params 1)) "&optional")
                        (ci-eql (ci-first args 2) (ci-first params 2))
                        (ci-null (ci-cdr (ci-cdr (ci-cdr args))))))))))))
(defun fo-structure-layout ((info node)) str
  (let ((pieces (node "layout")))
    (each (at info 1) (lambda ((field node)) unit
      (let ((name (ci-key (if (ci-pair field) (ci-car field) field))))
        (put pieces (cat3 (decimal (bytes name)) ":" name))))) (join pieces "")))
; Pinned SBCL src/code/cross-early.lisp uses MAKE-LOAD-FORM to
; reconstruct target floats through their interning constructors. Saving
; an ordinary structure shell would lose EQ identity across files.
(defun fo-xc-float-ctor ((key str)) str
  (cond ((= key "sb-xc::single-float") "sb-kernel::make-single-float")
        ((= key "sb-xc::double-float") "sb-kernel::%make-double-float")
        (else "")))
(defun fo-xc-float-bits? ((key str) (bits str)) bool
  (and (/= (fo-xc-float-ctor key) "") (<= (bytes bits) 20) (fo-decimal? bits)
       (let ((single (= key "sb-xc::single-float")) (value (node bits)))
         (and (>= (dl-cmp value (node (if single "-2147483648" "-9223372036854775808"))) 0)
              (<= (dl-cmp value (node (if single "2147483647" "9223372036854775807"))) 0)))))
(defun fo-xc-float-layout? ((s node) (key str)) bool
  (let ((info (cf-structure-info s key)))
    (and (found info) (= (size (at info 1)) 1)
         (let ((slot (at (at info 1) 0)))
           (= (ci-name (if (ci-pair slot) (ci-car slot) slot)) "bits")))))
(defun fo-xc-float-object? ((s node) (value node) (key str) (bits str)) bool
  (and (= (tag value) "struct") (= (get value 0) key) (= (size value) 2)
       (fo-xc-float-layout? s key) (fo-xc-float-bits? key bits) (= (tag (sd-value value 1)) bits)))
(defun fo-xc-float-method? ((s node) (value node) (key str) (bits str)) bool
  (let* ((method (ci-get (at s 1) "make-load-form")) (args (one "args" value)))
    (and (= (tag method) "generic") (found (cg-select s method args))
         (let* ((reply (ce-call s (missing) method args))
                (form (dl-primary reply)))
           (and (ci-ok s) (ci-pair form) (= (ci-key (ci-car form)) (fo-xc-float-ctor key))
                (ci-pair (ci-cdr form)) (ci-null (ci-cdr (ci-cdr form)))
                (= (tag (ci-first form 1)) bits)
                (ci-null (dl-get (dl-values reply) 1)))))))
(defun fo-xc-float-record ((s node) (value node)) node
  (let ((key (get value 0)) (bits (if (= (size value) 2) (tag (sd-value value 1)) "")))
    (if (and (fo-xc-float-object? s value key bits) (fo-xc-float-method? s value key bits))
      (two "xc-float" (node key) (node bits))
      (ci-unsupported s (cat "FASL cross-float method or layout mismatch: " key)))))
(defun fo-xc-float-object ((s node) (record node)) node
  (let* ((key (get record 0)) (bits (get record 1))
         (ctor (ci-get (at s 1) (fo-xc-float-ctor key))))
    (if (and (fo-xc-float-bits? key bits) (fo-xc-float-layout? s key) (= (tag ctor) "compiled"))
      (let ((value (ce-call s (missing) ctor (one "args" (sx-integer (node bits))))))
        (if (and (ci-ok s) (fo-xc-float-object? s value key bits) (fo-xc-float-method? s value key bits))
          value (ci-error s "file-error" (cat "FASL cross-float method or layout mismatch: " key))))
      (ci-error s "file-error" (cat "FASL cross-float constructor missing/changed: " key)))))
; SBCL cross-early.lisp interns COMPLEXNUM through SB-XC:COMPLEX.
; Store bounded exact components, not an uninterned structure shell.
(defun fo-xc-complex-layout? ((s node)) bool
  (let* ((info (cf-structure-info s "sb-impl::complexnum")) (slots (at info 1)))
    (and (found info) (= (size slots) 2)
         (= (cf-field-name (at slots 0)) "real")
         (= (cf-field-name (at slots 1)) "imag"))))
(defun fo-xc-part-fields ((s node) (v node)) node
  (if (dl-rational? v)
    (add (two "part" (node "rational") (node (dl-number (dl-num v)))) (node (dl-number (dl-den v))))
    (let ((key (get v 0)) (bits (tag (at v 1))))
      (if (and (fo-xc-float-object? s v key bits) (fo-xc-float-method? s v key bits))
        (add (two "part" (node key) (node bits)) (node ""))
        (ci-unsupported s "FASL cross-complex component")))))
(defun fo-xc-part-valid? ((r node) (start i64)) bool
  (let ((kind (get r start)) (num (get r (+ start 1))) (den (get r (+ start 2))))
    (if (= kind "rational")
      (and (fo-decimal? num) (fo-decimal? den) (not (dl-neg? den)) (/= den "0"))
      (and (= den "") (fo-xc-float-bits? kind num)))))
(defun fo-xc-complex-record-valid? ((r node)) bool
  (and (= (size r) 6) (= (get r 0) (get r 3))
       (fo-xc-part-valid? r 0) (fo-xc-part-valid? r 3)
       (or (/= (get r 0) "rational") (/= (get r 4) "0"))))
(defun fo-xc-complex-object? ((s node) (value node)) bool
  (and (= (tag value) "struct") (= (get value 0) "sb-impl::complexnum")
       (= (size value) 3) (fo-xc-complex-layout? s)))
(defun fo-xc-complex-method? ((s node) (value node)) bool
  (let* ((method (ci-get (at s 1) "make-load-form")) (args (one "args" value)))
    (and (= (tag method) "generic") (found (cg-select s method args))
         (let* ((reply (ce-call s (missing) method args)) (form (dl-primary reply)))
           (and (ci-ok s) (ci-pair form) (= (ci-key (ci-car form)) "sb-xc::complex")
                (ci-pair (ci-cdr form)) (ci-pair (ci-cdr (ci-cdr form)))
                (ci-null (ci-cdr (ci-cdr (ci-cdr form))))
                (ci-eql (ci-first form 1) (at value 1))
                (ci-eql (ci-first form 2) (at value 2))
                (ci-null (dl-get (dl-values reply) 1)))))))
(defun fo-xc-complex-record ((s node) (value node)) node
  (if (and (fo-xc-complex-object? s value) (fo-xc-complex-method? s value))
    (let ((r (node "xc-complex")))
      (each (fo-xc-part-fields s (at value 1)) (lambda ((x node)) unit (push! r x)))
      (each (fo-xc-part-fields s (at value 2)) (lambda ((x node)) unit (push! r x)))
      (if (and (ci-ok s) (fo-xc-complex-record-valid? r)) r
        (ci-unsupported s "FASL cross-complex invalid component")))
    (ci-unsupported s "FASL cross-complex method or layout mismatch")))
(defun fo-xc-part-object ((s node) (r node) (start i64)) node
  (let ((kind (get r start)) (num (get r (+ start 1))) (den (get r (+ start 2))))
    (if (= kind "rational")
      (dl-ratio (sx-integer (node num)) (sx-integer (node den)))
      (fo-xc-float-object s (two "xc-float" (node kind) (node num))))))
(defun fo-xc-complex-object ((s node) (record node)) node
  (let ((ctor (ci-get (at s 1) "sb-xc::complex")))
    (if (and (fo-xc-complex-record-valid? record) (fo-xc-complex-layout? s) (= (tag ctor) "compiled"))
      (let* ((re (fo-xc-part-object s record 0)) (im (fo-xc-part-object s record 3))
             (value (if (ci-ok s) (ce-call s (missing) ctor (two "args" re im)) (ci-nil))))
        (if (and (ci-ok s) (fo-xc-complex-object? s value)
                 (ci-eql (at value 1) re) (ci-eql (at value 2) im)
                 (fo-xc-complex-method? s value))
          value (ci-error s "file-error" "FASL cross-complex method or layout mismatch")))
      (ci-error s "file-error" "FASL cross-complex constructor missing/changed"))))
; SBCL's host LAYOUT MAKE-LOAD-FORM reconstructs canonical registry
; entries via XC-LOAD-LAYOUT. Preserve its validated data, not structure
; shells, executable forms or arbitrary function names.
(defun fo-layout-numeric? ((depth str) (length str) (bitmap str) (count str)) bool
  (and (fo-decimal? depth) (<= (bytes depth) 10)
       (fo-decimal? length) (<= (bytes length) 10) (not (dl-neg? length))
       (fo-decimal? bitmap) (fo-decimal? count) (<= (bytes count) 4)
       (not (dl-neg? count)) (<= (pos (node count)) 1024)))
(defun fo-layout-form-fields ((s node) (fields node) (form node) (depth i64)) unit
  (if (or (>= depth 64) (>= (size fields) 7168) (not (ci-pair form)))
    (progn (ci-unsupported s "FASL cross-layout form limit") (progn0))
    (let* ((parts (ci-pack s form)) (quoted (at parts 1)) (parents (at parts 3))
           (name (ci-first quoted 1)) (d (tag (at parts 2))) (len (tag (at parts 4))) (bitmap (tag (at parts 5))))
      (if (and (= (size parts) 6) (= (ci-key (at parts 0)) "sb-kernel::xc-load-layout")
               (ci-pair quoted) (= (ci-key (ci-car quoted)) "quote")
               (ci-pair (ci-cdr quoted)) (ci-null (ci-cdr (ci-cdr quoted)))
               (or (= (tag name) "t") (and (= (tag name) "sym") (fo-package-name? (get name 2))))
               (ci-pair parents) (= (ci-key (ci-car parents)) "vector"))
        (let* ((items (ci-pack s (ci-cdr parents))) (count (decimal (size items))))
          (if (and (ci-ok s) (fo-layout-numeric? d len bitmap count))
            (progn
              (push! fields (node (if (= (tag name) "t") "common-lisp" (get name 2)))) (push! fields (node (cs-spelling name)))
              (push! fields (node (ci-key name))) (push! fields (node d)) (push! fields (node len))
              (push! fields (node bitmap)) (push! fields (node count))
              (each items (lambda ((item node)) unit
                (when (ci-ok s) (fo-layout-form-fields s fields item (+ depth 1))))))
            (progn (ci-unsupported s "FASL cross-layout numeric fields") (progn0))))
        (progn (ci-unsupported s "FASL cross-layout method shape") (progn0))))))
(defun fo-layout-next ((record node) (start i64) (depth i64)) i64
  (if (or (>= depth 64) (< start 0) (> (+ start 7) (size record))) -1
    (let ((home (get record start)) (spelling (get record (+ start 1))) (key (get record (+ start 2)))
          (d (get record (+ start 3))) (len (get record (+ start 4))) (bitmap (get record (+ start 5)))
          (count (get record (+ start 6))))
      (if (and (fo-package-name? home) (> (bytes spelling) 0) (> (bytes key) 0)
               (fo-utf8? spelling) (fo-utf8? key) (fo-layout-numeric? d len bitmap count))
        (fold (i 0 (pos (node count))) (next (+ start 7))
          (if (< next 0) -1 (fo-layout-next record next (+ depth 1))))
        -1))))
(defun fo-layout-valid? ((record node)) bool
  (and (> (size record) 0) (<= (size record) 7168)
       (= (fo-layout-next record 0 0) (size record))))
(defun fo-layout-method-record ((s node) (value node)) node
  (let* ((method (ci-get (at s 1) "make-load-form")) (args (one "args" value))
         (fields (node "xc-layout")))
    (if (and (= (tag method) "generic") (found (cg-select s method args)))
      (let ((reply (ce-call s (missing) method args)))
        (if (and (ci-ok s) (ci-null (dl-get (dl-values reply) 1)))
          (progn (fo-layout-form-fields s fields (dl-primary reply) 0)
                 (if (and (ci-ok s) (fo-layout-valid? fields)) fields (ci-unsupported s "FASL invalid cross-layout method")))
          (ci-unsupported s "FASL cross-layout initialization form")))
      (ci-unsupported s "FASL cross-layout method missing"))))
(defun fo-layout-resolve ((s node) (record node) (cursor node) (ctor node)) node
  (let* ((start (pos cursor))
         (name (if (and (= (get record start) "common-lisp") (= (get record (+ start 1)) "T") (= (get record (+ start 2)) "t"))
                   (ci-yes)
                   (fo-symbol s (add (two "symbol" (at record start) (at record (+ start 1))) (at record (+ start 2))))))
         (d (sx-integer (at record (+ start 3)))) (len (sx-integer (at record (+ start 4))))
         (bitmap (sx-integer (at record (+ start 5)))) (count (pos (at record (+ start 6))))
         (parents (node "args")))
    (move cursor (+ start 7))
    (fold (i 0 count) (unused 0)
      (when (ci-ok s) (push! parents (fo-layout-resolve s record cursor ctor))) 0)
    (if (ci-ok s)
      (ce-call s (missing) ctor (add (add (add (two "args" name d) (dl-vector parents)) len) bitmap))
      (ci-nil))))
(defun fo-layout-same-fields? ((a node) (b node)) bool
  (and (= (tag a) (tag b)) (= (size a) (size b))
       (fold (i 0 (size a)) (ok true) (and ok (= (get a i) (get b i))))))
(defun fo-layout-object ((s node) (record node)) node
  (let ((ctor (ci-get (at s 1) "sb-kernel::xc-load-layout")) (cursor (iv-num 0)))
    (if (and (fo-layout-valid? record) (= (tag ctor) "compiled"))
      (let ((value (fo-layout-resolve s record cursor ctor)))
        (if (and (ci-ok s) (= (pos cursor) (size record))
                 (= (tag value) "struct") (= (get value 0) "sb-kernel::layout")
                 (fo-layout-same-fields? record (fo-layout-method-record s value)))
          value (ci-error s "file-error" "FASL cross-layout method or layout mismatch")))
      (ci-error s "file-error" "FASL cross-layout constructor missing/changed"))))
(defun fo-layout-record ((s node) (value node)) node
  (let ((record (fo-layout-method-record s value)))
    (if (and (ci-ok s) (ci-eql value (fo-layout-object s record))) record
      (ci-unsupported s "FASL cross-layout not canonical"))))
(defun fo-structure-record ((s node) (objects node) (value node)) node
  (let* ((key (get value 0)) (info (cf-structure-info s key)))
    (if (or (not (found info)) (/= (size value) (+ 1 (size (at info 1))))
            (not (fo-saving-slots-method? s value)))
      (ci-unsupported s (cat "FASL structure without verified save-slots method: " key))
      (let ((record (two "structure" (node key) (node (fo-structure-layout info)))))
        (fold (i 1 (size value)) (unused 0)
          (when (ci-ok s) (push! record (fo-ref s objects (sd-value value i)))) 0) record))))
(defun fo-structure-shell ((s node) (record node)) node
  (let* ((key (get record 0)) (info (cf-structure-info s key)) (n (- (size record) 2)))
    (if (or (not (found info)) (/= n (size (at info 1))) (/= (get record 1) (fo-structure-layout info)))
      (ci-error s "file-error" (cat "FASL structure layout missing/changed: " key))
      (let ((shell (sd-shell key info)))
        (if (fo-saving-slots-method? s shell) shell
          (ci-error s "file-error" (cat "FASL structure method missing/changed: " key)))))))
; Persist nested units as validated instruction bytes plus their constant
; pool, not mmap addresses, runtime fragment caches or lexical environments.
; A unit may have been executed by a compile-time macro. Its fragment
; cache is transient: omit it whether empty or populated.
(defun fo-unit-record ((s node) (objects node) (value node)) node
  (if (or (/= (size value) 5) (/= (tag (at value 0)) "machine-code")
          (/= (tag (at value 1)) "args") (/= (tag (at value 2)) "fragments"))
    (ci-unsupported s "FASL invalid nested native unit")
    (let ((packed (fp-machine-pack (get value 3))))
      (if (/= (tag packed) "octets") (ci-error s "file-error" "FASL nested code pack failed")
        (progn
          (set-tag! packed "code-bytes")
          (add (add (add (one "raw" (node "unit")) (fo-ref s objects packed))
                    (fo-ref s objects (at value 1)))
               (fo-ref s objects (dl-text (get value 4)))))))))
(defun fo-template-record? ((value node)) bool
  (and (= (size value) 2) (= (tag (at value 0)) "function")
       (or (= (size (at value 0)) 3) (= (size (at value 0)) 4))
       (not (found (at (at value 0) 2))) (= (tag (at value 1)) "unit")))
(defun fo-finish-unit ((s node) (value node)) unit
  (let* ((packed (at value 0)) (pool (at value 1)) (source (at value 2))
         (words (fp-machine-unpack packed)))
    (if (and (= (size value) 3) (= (tag packed) "code-bytes")
             (/= (tag words) "invalid-code") (= (tag pool) "args") (= (tag source) "text"))
      (let ((code (sn-link-code (get source 0) (tag words))))
        (if (= (tag code) "machine-code")
          (progn (set-at! value 0 code) (set-at! value 2 (node "fragments"))
                 (push! value (node (tag words))) (push! value (node (get source 0))))
          (progn (ci-error s "file-error" "FASL nested code link failed") (progn0))))
      (progn (ci-error s "file-error" "FASL invalid nested native unit") (progn0)))))
(defun fo-record ((s node) (objects node) (value node)) node
  (let ((kind (fo-graph-kind value)))
    (cond ((= kind "unsupported") (ci-unsupported s (cat "FASL object " (tag value))))
          ((= (tag value) "unit") (fo-unit-record s objects value))
          ((and (= (tag value) "runtime-template") (not (fo-template-record? value)))
           (ci-unsupported s "FASL invalid runtime template"))
          ((= kind "package") (fo-package-record s value))
          ((= kind "structure")
           (cond ((/= (fo-xc-float-ctor (get value 0)) "") (fo-xc-float-record s value))
                 ((= (get value 0) "sb-impl::complexnum") (fo-xc-complex-record s value))
                 ((= (get value 0) "sb-kernel::layout") (fo-layout-record s value))
                 (else (fo-structure-record s objects value))))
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
  (let* ((objects (node "objects")) (state (two "freeze" objects (ci-table 4095)))
         (table (node "graph")) (idx (node "0")))
    (fo-ref s state root)
    (while (and (ci-ok s) (< (pos idx) (size objects)))
      (push! table (fo-record s state (at objects (pos idx))))
      (set-tag! idx (decimal (+ 1 (pos idx)))))
    (if (ci-ok s) table (ci-nil))))
(defun fo-edge-start ((record node)) i64
  (cond ((= (tag record) "raw") 1) ((= (tag record) "structure") 2) (else 0)))
(defun fo-edge-record? ((record node)) bool
  (ci-has " pair vector raw structure " (tag record)))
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
                                       (or (/= (get record 0) "array") (= len 3))
                                       (or (/= (get record 0) "unit") (= len 4))
                                       (or (/= (get record 0) "runtime-template") (= len 3))
                                       (or (/= (get record 0) "restart-options") (= len 4))
                                       (or (/= (get record 0) "intrinsic") (= len 3))
                                       (or (/= (get record 0) "label") (= len 3))
                                       (or (/= (get record 0) "tagbody") (= len 3))))
                (or (/= kind "structure") (and (>= len 2) (> (bytes (get record 0)) 0) (fo-utf8? (get record 0)) (fo-utf8? (get record 1))))
                (fo-valid-edges? record n)))
          ((= kind "xc-float") (and (= len 2) (fo-xc-float-bits? (get record 0) (get record 1))))
          ((= kind "xc-complex") (fo-xc-complex-record-valid? record))
          ((= kind "xc-layout") (fo-layout-valid? record))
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
          ((= kind "structure") (fo-structure-shell s record))
          ((= kind "xc-float") (fo-xc-float-object s record))
          ((= kind "xc-complex") (fo-xc-complex-object s record))
          ((= kind "xc-layout") (fo-layout-object s record))
          ((= kind "text") (sb-string-raw (get record 0)))
          ((= kind "char") (one "char" (node (get record 0))))
          ((= kind "pair") (dl-pair (ci-nil) (ci-nil)))
          ((= kind "vector") (dl-vector (fold (i 0 n) (v (node "args")) (add v (ci-nil)))))
          (else (fold (i 1 n) (v (node (get record 0))) (add v (ci-nil)))))))
; TAGBODY's destination is an index into its ordered native regions.
; A label at the end is allowed to point one past the last region.
(defun fo-tag-label-valid? ((v node)) bool
  (and (= (tag v) "label") (= (size v) 2)
       (or (dl-kind (at v 0) "symbolp") (dl-number? (at v 0)))
       (integer? (get v 1)) (>= (pos (at v 1)) 0)))
(defun fo-tagbody-valid? ((v node)) bool
  (and (= (size v) 2) (= (tag (at v 0)) "tags") (= (tag (at v 1)) "blocks")
       (let ((labels (at v 0)) (units (at v 1)))
         (and (fold (i 0 (size units)) (ok true) (and ok (= (tag (at units i)) "unit")))
              (fold (i 0 (size labels)) (ok true)
                (and ok (fo-tag-label-valid? (at labels i))
                     (<= (pos (at (at labels i) 1)) (size units))))))))
; Older files stored the options table's numeric mask without its buckets.
; Reject the incomplete clause when loading, before the function can run.
(defun fo-restart-case-valid? ((v node)) bool
  (and (> (size v) 0) (= (get v 0) "unit")
       (fold (i 1 (size v)) (ok true)
         (let ((clause (at v i)))
           (and ok (= (tag clause) "clause") (= (size clause) 3)
                (dl-kind (at clause 0) "symbolp")
                (= (get clause 1) "runtime-template")
                (= (get clause 2) "restart-options"))))))
(defun fo-continuation-valid? ((v node)) bool
  (cond ((= (tag v) "label") (fo-tag-label-valid? v))
        ((= (tag v) "tagbody") (fo-tagbody-valid? v))
         ((= (tag v) "suspend")
         (and (= (size v) 3) (= (tag (at v 0)) "sym")
              (integer? (get v 1)) (>= (pos (at v 1)) 0)
              (= (tag (at v 2)) "unit")))
        ((= (tag v) "resumed-value")
         (and (= (size v) 1) (integer? (get v 0)) (>= (pos (at v 0)) 0)))
        (else true)))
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
(defun fo-thaw-state ((s node) (table node) (defer-layouts bool)) node
  (let ((n (size table)))
    (if (or (/= (tag table) "graph") (= n 0) (> n (fo-object-limit))
            (not (fold (i 0 n) (ok true) (and ok (fo-valid-record? (at table i) n)))))
      (ci-error s "file-error" "invalid FASL object table")
      (let ((objects (node "objects")) (refs (ci-table 63)) (visited (node "visited")) (late (iv-num 0)))
        (fold (i 0 n) (dummy 0)
          (when (ci-ok s)
            (let ((record (at table i)))
              (if (and defer-layouts (= (tag record) "xc-layout"))
                (progn (push! objects (node "late-layout"))
                       (ci-put refs (decimal i) (node "edges"))
                       (move late (+ (pos late) 1)) (progn0))
                (push! objects (fo-shell s record))))) 0)
        (when (ci-ok s)
          (fold (i 0 n) (dummy 0)
            (let ((record (at table i)))
              (when (fo-edge-record? record)
                (fold (j (fo-edge-start record) (size record)) (k 0)
                  (let* ((slot (+ (- j (fo-edge-start record)) (if (= (tag record) "structure") 1 0)))
                         (ref (pos (at record j))) (pending (at objects ref)))
                    (when (ci-ok s)
                      (if (= (tag record) "structure")
                        (progn (sd-store s (at objects i) slot pending) (progn0))
                        (set-at! (at objects i) slot pending)))
                    (when (= (tag pending) "late-layout")
                      (push! (ci-get refs (decimal ref)) (two "edge" (iv-num i) (iv-num slot))))) 0))) 0))
        (when (ci-ok s)
          (fold (i 0 n) (dummy 0)
            (let ((value (at objects i)))
              (when (and (ci-ok s) (= (tag value) "unit")) (fo-finish-unit s value))
              (when (and (ci-ok s) (= (tag value) "restart-case") (not (fo-restart-case-valid? value)))
                (ci-error s "file-error" "invalid FASL restart-case; recompile source") (progn0))) 0))
        (if (and (ci-ok s) (fold (i 0 n) (ok true)
                  (and ok (fo-array-valid? (at objects i))
                       (or (/= (tag (at objects i)) "runtime-template") (fo-template-record? (at objects i)))
                       (or (/= (tag (at objects i)) "intrinsic")
                           (and (= (tag (at (at objects i) 0)) "text")
                                (sn-control? (get (at (at objects i) 0) 0))))
                       (fo-continuation-valid? (at objects i)))))
          (progn
            (when (> (pos late) 0)
              (fold (i 0 n) (unused 0) (push! visited (iv-num 0)) 0) (progn0))
            (add (add (add (add (two "thaw-state" table objects) refs) visited) (iv-num 0)) late))
          (ci-error s "file-error" "invalid FASL array shape"))))))
(defun fo-thaw ((s node) (table node)) node
  (let ((state (fo-thaw-state s table false)))
    (if (ci-ok s) (at (at state 1) 0) (ci-nil))))
; Resolve a canonical layout only immediately before the first component
; which references it. Earlier top-level forms may introduce that classoid.
; The original graph owns all use sites, so shared references keep EQ.
(defun fo-resolve-layout-index ((s node) (state node) (idx i64)) unit
  (let* ((objects (at state 1)) (record (at (at state 0) idx)))
    (when (= (tag (at objects idx)) "late-layout")
      (let ((value (fo-layout-object s record)))
        (when (ci-ok s)
          (set-at! objects idx value)
          (each (ci-get (at state 2) (decimal idx)) (lambda ((edge node)) unit
            (set-at! (at objects (pos (at edge 0))) (pos (at edge 1)) value)))
          (move (at state 5) (- (pos (at state 5)) 1)))))))
(defun fo-enqueue-index ((queue node) (visited node) (stamp i64) (idx i64)) unit
  (when (/= (pos (at visited idx)) stamp)
    (move (at visited idx) stamp) (push! queue (iv-num idx))))
(defun fo-resolve-component-layouts ((s node) (state node) (root i64)) unit
  (when (> (pos (at state 5)) 0)
    (let* ((table (at state 0)) (visited (at state 3))
           (stamp (+ (pos (at state 4)) 1)) (queue (node "queue")) (cursor (iv-num 0)))
      (move (at state 4) stamp)
      (fo-enqueue-index queue visited stamp root)
      (while (and (ci-ok s) (< (pos cursor) (size queue)))
        (let* ((idx (pos (at queue (pos cursor)))) (record (at table idx)))
          (if (= (tag record) "xc-layout")
            (fo-resolve-layout-index s state idx)
            (when (fo-edge-record? record)
              (fold (j (fo-edge-start record) (size record)) (unused 0)
                (fo-enqueue-index queue visited stamp (pos (at record j))) 0) (progn0))))
        (move cursor (+ (pos cursor) 1))))))
(defun fo-deferred-entry ((s node) (form node)) node
  (let* ((state (at form 0)) (idx (pos (at form 1))))
    (fo-resolve-component-layouts s state idx)
    (if (ci-ok s) (fo-file-thaw-entry s (at (at state 1) idx)) (ci-nil))))

; Private versioned object-table byte stream. References use the SBCL varint
; codec, never printable Lisp source or a host-pointer value.
(defun fo-kinds () node (read-all "missing nil t integer symbol text char pair vector raw code-bytes bits path real complex numeric-fop text-fop package structure xc-float xc-complex xc-layout"))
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
           (when (= kind "structure") (fo-put-text out (get record 0)) (fo-put-text out (get record 1)))
           (fo-put-u32 out (- (size record) (fo-edge-start record)))
           (fold (i (fo-edge-start record) (size record)) (dummy 0)
             (fo-put-u32 out (pos (at record i))) 0) (progn0))
          ((= kind "xc-layout")
           (fo-put-u32 out (size record))
           (fold (i 0 (size record)) (dummy 0) (fo-put-text out (get record i)) 0) (progn0))
          ((ci-has " integer text char symbol bits path real complex package xc-float xc-complex " kind)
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
; The opcode table is immutable within a decode; create it once per file.
(defun fo-read-record-with-kinds ((s node) (reader node) (kinds node)) node
  (let ((code (fo-read-u32 s reader)))
    (if (or (not (ci-ok s)) (>= code (size kinds))) (ci-error s "file-error" "unknown FASL opcode")
      (let* ((kind (get kinds code)) (record (node kind)))
        (cond
          ((= kind "code-bytes") (fo-read-blob s reader record 4194309))
          ((= kind "numeric-fop") (fo-read-blob s reader record 16777216))
          ((= kind "text-fop") (fo-read-blob s reader record 4194309))
          ((fo-edge-record? record)
           (when (= kind "raw") (push! record (node (fo-read-text s reader))))
           (when (= kind "structure") (push! record (node (fo-read-text s reader))) (push! record (node (fo-read-text s reader))))
           (let ((n (fo-read-u32 s reader)))
             (if (> n 4096) (progn (ci-error s "file-error" "invalid FASL arity") (progn0))
               (progn (fold (i 0 n) (dummy 0)
                 (when (ci-ok s) (push! record (iv-num (fo-read-u32 s reader)))) 0) (progn0)))))
          ((= kind "xc-layout")
           (let ((n (fo-read-u32 s reader)))
             (if (> n 7168) (progn (ci-error s "file-error" "invalid FASL layout arity") (progn0))
               (progn (fold (i 0 n) (dummy 0)
                         (when (ci-ok s) (push! record (node (fo-read-text s reader)))) 0) (progn0)))))
          ((ci-has " integer text char symbol bits path real complex package xc-float xc-complex " kind)
           (fold (i 0 (cond ((= kind "symbol") 3) ((= kind "xc-float") 2) ((= kind "xc-complex") 6) ((= kind "real") 4) ((= kind "complex") 8) (else 1))) (dummy 0)
             (when (ci-ok s) (push! record (node (fo-read-text s reader)))) 0) (progn0))
          (else (progn0)))
        record))))
(defun fo-read-record ((s node) (reader node)) node
  (fo-read-record-with-kinds s reader (fo-kinds)))
(defun fo-decode-state ((s node) (octets node) (defer-layouts bool)) node
  (if (> (size octets) 16777216) (ci-error s "file-error" "FASL byte limit")
    (let* ((reader (two "reader" octets (iv-num 0))) (magic (fo-read-text s reader)) (n (fo-read-u32 s reader))
           (table (node "graph")) (kinds (fo-kinds)))
      (if (or (not (ci-ok s)) (/= magic "LPCG1") (= n 0) (> n (fo-object-limit)))
        (ci-error s "file-error" "invalid FASL object table header")
        (progn
          (fold (i 0 n) (dummy 0) (when (ci-ok s) (push! table (fo-read-record-with-kinds s reader kinds))) 0)
          (if (and (ci-ok s) (= (pos (at reader 1)) (size octets))) (fo-thaw-state s table defer-layouts)
            (ci-error s "file-error" "truncated or trailing FASL bytes")))))))

(defun fo-decode ((s node) (octets node)) node
  (let ((state (fo-decode-state s octets false)))
    (if (ci-ok s) (at (at state 1) 0) (ci-nil))))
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
           (ir (cu-file-body s forms)))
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
  (if (= (tag form) "load-component")
    (and (= (size form) 1) (= (tag (at form 0)) "unit"))
  (if (/= (tag form) "compiled-entry") true
    (and (= (size form) 4) (= (tag (at form 0)) "sym")
         (= (tag (at form 1)) "function") (= (size (at form 1)) 3)
         (same-node? (at form 0) (at (at form 1) 0))
         (not (found (at (at form 1) 2))) (= (tag (at form 2)) "args")
         (= (tag (at form 3)) "code-bytes")
         (/= (tag (fp-machine-unpack (at form 3))) "invalid-code")))))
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
             (state (fo-decode-state s (at data 1) true))
             (records (if (ci-ok s) (at (at state 1) 0) (ci-nil))) (out (node "code")))
        (if (or (not (ci-ok s)) (/= (tag records) "code")
                (not (fo-package-list-equal? names (fo-package-list s records)))
                (not (fold (i 0 (size records)) (ok true) (and ok (fo-compiled-entry? (at records i))))))
          (ci-error s "file-error" "invalid FASL file records")
          (progn
            (if (> (pos (at state 5)) 0)
                (let ((root (at (at state 0) 0)))
                  (fold (i 1 (size root)) (unused 0)
                    (push! out (two "deferred-fasl-entry" state (at root i))) 0) (progn0))
                (each records (lambda ((form node)) unit
                  (when (ci-ok s) (push! out (fo-file-thaw-entry s form)))))) (ci-nil)))
        (if (ci-ok s) out (progn (fo-rollback-packages s created) (ci-nil)))))))
