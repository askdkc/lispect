; Lispect text reserves zero for the C string terminator. Encode a null
; character with modified UTF-8, so length and cursor motion see one scalar.
(defun ca-alphabet () node
  (let* ((parts (fold (i 1 256) (v (node ""))
             (add v (node (cat4 "\\" (decimal (/ i 64)) (decimal (rem (/ i 8) 8)) (decimal (rem i 8)))))))
         (r (run-process (one "/usr/bin/printf" (node (join parts ""))) "")) (b (get r 0)))
    (require (= (bytes b) 255) "byte alphabet unavailable")
    (fold (i 0 255) (vs (one "" (node (cat (slice b 191 192) (slice b 127 128)))))
      (add vs (node (slice b i (+ i 1)))))))
(defun ca-byte ((b i64)) i64 (if (>= b 97) (- b 87) (- b 48)))
(defun ca-source ((s node) (path str)) str
  (when (and (/= (get s 51) "") (= path (get s 51))) (cp-retry-source s path))
  (let ((out (node "")))
    (if (sb-read-table-raw path (at s 19) out) (join out "")
      (progn (ci-io-error s "file-error" path (cp-path path)) ""))))
 ; All public character codes are bounded by the Unicode code space.
(defun ca-code-limit () i64 1114112)
(defun ca-valid-code? ((v node)) bool
  (and (dl-number? v) (not (dl-neg? (tag v))) (< (dl-cmp v (iv-num (ca-code-limit))) 0)))
(defun ca-char-scalar ((s node) (v node)) node
  (let ((a (at s 19)))
    (if (not (integer? (tag v))) (ci-type-error s "code-char")
      (let ((n (pos v)))
        (cond ((or (< n 0) (>= n (ca-code-limit)) (and (>= n 55296) (<= n 57343))) (ci-nil))
              ((< n 128) (one "char" (at a n)))
              (else
                (let ((z (get a (+ 128 (rem n 64)))) (y (get a (+ 128 (rem (/ n 64) 64)))))
                  (one "char" (node (cond ((< n 2048) (cat (get a (+ 192 (/ n 64))) z))
                                          ((< n 65536) (cat3 (get a (+ 224 (/ n 4096))) y z))
                                          (else (cat4 (get a (+ 240 (/ n 262144))) (get a (+ 128 (rem (/ n 4096) 64))) y z))))))))))))
 ; CODE-CHAR's public argument contract is distinct from internal
; character lookup (NAME-CHAR can legitimately have no name match).
(defun ca-char ((s node) (v node)) node
  (if (ca-valid-code? v) (ca-char-scalar s v)
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node "code-char")) v)
           (dl-pair (ci-intern (ci-package s "cl") "integer")
                    (ci-two (iv-num 0) (iv-num (- (ca-code-limit) 1))))))))
(defun ca-text ((s node) (items node)) node
  (let ((out (node "")))
    (each items (lambda ((c node)) unit
      (if (= (tag c) "char") (push! out (at c 0)) (progn (ci-type-error s "expected character") (progn0)))))
    (dl-text (join out ""))))
(defun ca-convert ((s node) (kind str) (v node)) node
  (cond ((ci-has " string simple-string base-string simple-base-string character base-char " kind) (ca-text s v))
        ((= kind "list") (dl-suffix v 0))
        ((sa-numeric-kind? kind)
         (let ((storage (sa-numeric-storage s kind v)))
           (if (ci-ok s) (two "array" (one "vector" (iv-num (size v))) storage) (ci-nil))))
        ((= kind "nil") (if (= (size v) 0) (two "array" (one "vector" (iv-num 0)) (node "nil-data")) (ci-type-error s "NIL array element")))
        ((or (= kind "bit-vector") (= kind "bit"))
         (if (fold (i 0 (size v)) (ok true) (and ok (or (= (get v i) "1") (= (get v i) "0"))))
           (sb-bits-raw v) (ci-type-error s "expected bit")))
        (else (dl-vector v))))
(defun ca-flatten ((s node) (shape node) (level i64) (item node) (data node) (infer bool)) unit
  (if (= level (size shape)) (push! data item)
    (let ((xs (cf-sequence s item)))
      (when (and infer (= (get shape level) "-1")) (set-at! shape level (iv-num (size xs))))
      (if (/= (pos (at shape level)) (size xs))
        (progn (ci-type-error s "inconsistent array dimensions") (progn0))
        (each xs (lambda ((x node)) unit (ca-flatten s shape (+ 1 level) x data infer)))))))
(defun cf-literal-array ((s node) (prefix str) (v node)) node
  ; SBCL SHARP-A accepts #A(dimensions element-type . contents)
  ; for the readable representation of specialized arrays.
  (cond ((= prefix "")
         (if (and (ci-pair v) (ci-pair (ci-cdr v)))
           (ca-make s "make-array"
             (add (add (add (two "args" (ci-car v) (ci-keyword s "initial-contents")) (ci-cdr (ci-cdr v)))
                       (ci-keyword s "element-type")) (ci-first v 1)))
           (ci-error s "reader-error" "expected #A(dimensions element-type . contents)")))
        ((and (integer? prefix) (< (integer prefix) 64))
    (let ((shape (fold (i 0 (integer prefix)) (dims (node "vector")) (add dims (iv-num -1)))) (data (node "vector")))
      (ca-flatten s shape 0 v data true)
      (fold (i 0 (size shape)) (k 0) (when (= (get shape i) "-1") (set-at! shape i (iv-num 0))) 0)
      (if (= (size shape) 1) data (two "array" shape data))))
        (else (ci-unsupported s "array rank"))))
; Managed arrays retain shape, storage, optional live base and offset,
; fill pointer and adjustability. Ordinary arrays keep two-field storage.
(defun ca-view? ((x node)) bool
  (and (= (tag x) "array") (>= (size x) 4)))
(defun ca-displaced? ((x node)) bool (and (ca-view? x) (not (ci-null (at x 2)))))
(defun ca-adjustable? ((x node)) bool (and (ca-view? x) (dl-truth (at x 5))))
(defun ca-vector-view? ((x node)) bool
  (and (= (tag x) "array") (= (size (at x 0)) 1)))
(defun ca-view-fill? ((x node)) bool
  (and (ca-vector-view? x) (= (size x) 6) (not (ci-null (at x 4)))))
(defun ca-view-length ((x node)) node
  (if (ca-view-fill? x) (at x 4) (at (at x 0) 0)))
(defun ca-total ((x node)) i64
  (let ((shape (cq-shape x)))
    (fold (i 0 (size shape)) (n 1) (* n (pos (at shape i))))))
(defun ca-index-error ((s node) (op str) (index node) (limit i64)) node
  (ci-exit s "error" (node "type-error")
    (add (add (two "condition" (node "type-error") (node op)) index)
         (dl-pair (ci-intern (ci-package s "cl") "integer")
                  (ci-two (iv-num 0) (iv-num (- limit 1)))))))
(defun ca-address ((s node) (x node) (index node)) node
  (if (not (ca-subscript? index (iv-num (ca-total x))))
    (ca-index-error s "array index" index (ca-total x))
    (let ((base (dl-box x)) (offset (iv-num (pos index))))
      (while (and (ci-ok s) (ca-displaced? (at base 0)) (ci-budget s))
        (move offset (+ (pos offset) (pos (at (at base 0) 3))))
        (dl-store base (at (at base 0) 2)))
      (if (and (ci-ok s) (< (pos offset) (ca-total (at base 0)))) (two "array-address" (at base 0) offset)
        (if (ci-ok s) (ci-type-error s "displaced bounds") (ci-nil))))))
(defun ca-linear-read ((s node) (x node) (index node)) node
  (let ((address (ca-address s x index)))
    (if (not (ci-ok s)) (ci-nil)
      (let ((base (at address 0)) (i (at address 1)))
        (cond ((= (cq-element base) "nil") (ci-type-error s "NIL array has no elements"))
              ((sa-numeric-kind? (cq-element base)) (sa-read-packed (at base 1) (pos i)))
              ((or (sh-pointer? base) (= (tag base) "array")) (at (at base 1) (pos i)))
              ((= (tag base) "text") (cf-string-index s base i))
              (else (at base (pos i))))))))
(defun ca-linear-write ((s node) (x node) (index node) (v node)) node
  (let ((address (ca-address s x index)))
    (if (not (ci-ok s)) (ci-nil)
      (let ((base (at address 0)) (i (at address 1)))
        (cond ((= (cq-element base) "nil") (ci-wrong s "NIL array element" v "nil"))
              ((sh-buffer? base) (sh-put-char s base i v))
              ((= (tag base) "text") (ca-store-string s base i v))
              (else (let ((data (if (or (sh-pointer? base) (= (tag base) "array")) (at base 1) base)))
                      (cond ((= (cq-element base) "bit") (ca-store-bit s data i v))
                            ((and (= (cq-element base) "character") (/= (tag v) "char")) (ci-wrong s "character element" v "character"))
                            ((and (sa-numeric-kind? (tag data)) (not (sa-element-fits? (tag data) v)))
                             (ci-exit s "error" (node "type-error")
                               (add (add (two "condition" (node "type-error") (node "array element")) v)
                                    (ca-element-form s (tag data)))))
                            ((sa-numeric-kind? (tag data)) (sa-write-packed data (pos i) v))
                            (else (ca-store-index s data i v))))))))))
(defun ca-array-snapshot ((s node) (x node)) node
  (fold (i 0 (ca-total x)) (v (node "vector")) (add v (ca-linear-read s x (iv-num i)))))
; Read-only access: ordinary arrays already own stable row-major storage.
; View inputs require a snapshot because their backing range can overlap.
(defun ca-array-values ((s node) (x node)) node
  (cond ((or (ca-displaced? x) (= (cq-element x) "nil") (sa-numeric-kind? (cq-element x))) (ca-array-snapshot s x))
        ((or (sh-pointer? x) (= (tag x) "array")) (at x 1))
        ((= (tag x) "text") (cf-sequence s x))
        (else x)))
(defun ca-view-sequence ((s node) (x node)) node
  (fold (i 0 (pos (ca-view-length x))) (out (node (if (= (cq-element x) "bit") "bits" "vector")))
    (add out (ca-linear-read s x (iv-num i)))))
; Keep constructor, TYPEP and ARRAY-ELEMENT-TYPE in agreement.
(defun ca-raw-element-kind ((type node)) str
  (let ((name (ci-name type)))
    (cond ((= name "nil") "nil") ((= name "bit") "bit")
          ((ci-has " character base-char standard-char " name) "character")
          (else (sa-upgrade-number type)))))
 ; The cross compiler's SB-XC float types name boxed target-number
; structures. They are distinct from COMMON-LISP float types even when
; their print names coincide. Host array storage must retain the objects.
(defun ca-target-float-symbol? ((v node)) bool
  (and (= (tag v) "sym") (= (get v 2) "sb-xc")
       (ci-has " single-float double-float short-float long-float " (ci-name v))))
(defun ca-target-float-type? ((type node)) bool
  (or (ca-target-float-symbol? type)
      (and (ci-pair type) (= (ci-name (ci-car type)) "complex")
           (ci-pair (ci-cdr type)) (ci-null (ci-cdr (ci-cdr type)))
           (ca-target-float-symbol? (ci-first type 1)))))
; A user DEFTYPE can expand to a specialized array element type.
; Use the same bounded expander as TYPEP before storage selection, while
; retaining the host/target floating point distinction of the cross compiler.
(defun ca-element-kind ((s node) (type node)) str
  (let ((current (dl-box type)) (kind (node "")))
    (while (and (ci-ok s) (not (found kind)))
      (let ((ty (dl-load current)))
        (if (ca-target-float-type? ty)
          (set-tag! kind "t")
          (let ((expander (cf-defined-type-expander s ty)))
            (cond ((not (found expander))
                   (set-tag! kind (ca-raw-element-kind ty)))
                  ((and (ci-budget s) (ci-eval-depth-allowed? s))
                   (dl-store current (cf-type-chain-step s ty expander)) (progn0))
                  (else
                   (when (ci-ok s)
                     (ci-unsupported s "recursive array element type expansion limit") (progn0))
                   (set-tag! kind "t")))))))
    (if (found kind) (tag kind) "t")))
(defun ca-element-form ((s node) (kind str)) node
  (cond ((sa-byte-type? kind)
         (ci-two (ci-cl-symbol s (if (begins kind "(signed") "signed-byte" "unsigned-byte"))
                 (iv-num (sa-byte-width kind))))
        ((sa-complex-kind? kind)
         (ci-two (ci-cl-symbol s "complex")
                 (ci-cl-symbol s (if (= kind "(complex single-float)") "single-float" "double-float"))))
        (else (ci-cl-symbol s kind))))
(defun ca-element-storage ((s node) (kind str) (items node)) node
  (cond ((sa-numeric-kind? kind) (sa-numeric-storage s kind items))
        ((= kind "bit") (ca-convert s kind items))
        ((= kind "character")
         (if (fold (i 0 (size items)) (ok true) (and ok (= (tag (at items i)) "char")))
           (progn (set-tag! items "char-data") items)
           (ci-type-error s "expected character")))
        (else items)))
(defun ca-header ((shape node) (storage node) (base node) (off node) (fill node) (adjustable node)) node
  (add (add (add (add (two "array" shape storage) base) off) fill) adjustable))
(defun ca-managed-fill ((s node) (shape node) (fill node) (count i64)) node
  (let ((n (if (= (tag fill) "t") (iv-num count) fill)))
    (if (or (ci-null n) (and (= (size shape) 1) (integer? (tag n)) (<= 0 (pos n)) (<= (pos n) count)))
      n (ci-type-error s "fill pointer"))))
(defun ca-make-owned ((s node) (shape node) (kind str) (data node) (args node)) node
  (let* ((n (ca-managed-fill s shape (ci-opt args 1 "fill-pointer" (ci-nil)) (size data)))
         (storage (ca-element-storage s kind data)))
    (if (ci-ok s) (ca-header shape storage (ci-nil) (iv-num 0) n (ci-opt args 1 "adjustable" (ci-nil))) (ci-nil))))
(defun ca-make-view ((s node) (shape node) (kind str) (base node) (off node) (count i64) (args node)) node
  (let* ((fill (ci-opt args 1 "fill-pointer" (ci-nil)))
         (n (if (= (tag fill) "t") (iv-num count) fill))
         (adjustable (ci-opt args 1 "adjustable" (ci-nil)))
         (element (if (= kind "base-char") "character" kind)))
    (if (and (cf-array? base) (integer? (tag off)) (>= (pos off) 0)
             (<= (pos off) (- (ca-total base) count)) (= element (cq-element base))
             (or (ci-null n) (and (= (size shape) 1) (integer? (tag n)) (<= 0 (pos n)) (<= (pos n) count))))
      (ca-header shape (node (cond ((sa-numeric-kind? element) element) ((= element "bit") "bits") ((= element "character") "char-data") ((= element "nil") "nil-data") (else "vector"))) base off n adjustable)
      (ci-type-error s "displaced array type or bounds"))))
(defun ca-view-set-fill ((s node) (x node) (n node)) node
  (if (and (ca-view-fill? x) (integer? (tag n)) (<= 0 (pos n)) (<= (pos n) (ca-total x)))
    (progn (set-at! x 4 n) n) (ci-type-error s "fill-pointer")))
; Both ARRAY limits are exclusive and share the currently supported allocation ceiling.
(defun ca-size-limit () i64 1000001)
(defun ca-extend-managed-vector ((s node) (v node) (extension node)) node
  (if (and (ca-adjustable? v) (integer? (tag extension)) (> (dl-cmp extension (iv-num 0)) 0)
           (<= (dl-cmp extension (iv-num (- (- (ca-size-limit) 1) (ca-total v)))) 0))
    (let ((dims (iv-num (+ (ca-total v) (pos extension)))))
      (cq-adjust s v dims (two "args" v dims)))
    (ci-error s "error" "vector cannot grow")))
(defun ca-view-push ((s node) (op str) (v node) (x node) (extension node)) node
  (let* ((n (ca-view-length v)) (i (pos n)))
    (if (and (= i (ca-total v)) (= op "vector-push")) (ci-nil)
      (progn
        (when (= i (ca-total v)) (ca-extend-managed-vector s v extension) (progn0))
        (when (ci-ok s) (ca-linear-write s v n x) (progn0))
        (when (ci-ok s) (ca-view-set-fill s v (iv-num (+ i 1))) (progn0))
        (if (ci-ok s) n (ci-nil))))))
; The missing-fill-pointer condition carries the original vector and
; the same compound expected type for managed and legacy storage.
(defun ca-fill-pointer-type-error ((s node) (op str) (v node)) node
  (let ((expected (dl-pair (ci-cl-symbol s "and")
                    (ci-two (ci-cl-symbol s "vector")
                      (ci-two (ci-cl-symbol s "satisfies") (ci-cl-symbol s "array-has-fill-pointer-p"))))))
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node op)) v) expected))))
(defun ca-view-vector-op ((s node) (op str) (x node) (y node) (args node)) node
  (let ((v (if (begins op "vector-push") y x)))
    (cond ((= op "array-has-fill-pointer-p") (dl-bool (ca-view-fill? v)))
          ((not (ca-view-fill? v)) (ca-fill-pointer-type-error s op v))
          ((= op "fill-pointer") (ca-view-length v))
          ((= op "vector-pop")
           (let ((i (pos (ca-view-length v))))
             (if (= i 0) (ci-error s "error" "pop from empty vector")
               (let ((old (ca-linear-read s v (iv-num (- i 1)))))
                 (ca-view-set-fill s v (iv-num (- i 1))) old))))
          (else (ca-view-push s op v x (if (= (size args) 3) (ci-arg args 2) (iv-num (dt-max 1 (ca-total v)))))))))
 ; A NIL array has a shape, but no inhabitable storage cells.
; Preserve the empty type and reject all explicit initial elements.
(defun ca-nil-make ((s node) (shape node) (base node) (off node) (count i64) (args node)) node
  (let* ((initial (ci-opt args 1 "initial-element" (missing)))
         (contents (ci-opt args 1 "initial-contents" (missing)))
         (fill (ci-opt args 1 "fill-pointer" (ci-nil)))
         (adjust (ci-opt args 1 "adjustable" (ci-nil))))
    (cond ((found initial) (ci-wrong s "NIL array initial element" initial "nil"))
          ((and (found contents) (> count 0)) (ci-type-error s "NIL array initial contents"))
          ((not (ci-null base)) (ca-make-view s shape "nil" base off count args))
          (else
            (when (found contents)
              (ca-flatten s shape 0 contents (node "vector") false))
            (let ((n (ca-managed-fill s shape fill count)))
              (if (not (ci-ok s)) (ci-nil)
                (if (or (not (ci-null n)) (dl-truth adjust))
                  (ca-header shape (node "nil-data") (ci-nil) (iv-num 0) n adjust)
                  (two "array" shape (node "nil-data")))))))))
 ; MAKE-STRING accepts one length, not an array dimension list. Other
; accepted keyword arguments must not leak into MAKE-ARRAY controls.
(defun ca-make-string ((s node) (args node)) node
  (if (= (size args) 0) (ci-bad s "make-string")
    (let ((n (ci-arg args 0)) (allowed (two "keys" (ci-keyword s "initial-element") (ci-keyword s "element-type"))))
      (ce-validate-key-tail s allowed false args 1)
      (cond ((not (ci-ok s)) (ci-nil))
            ((or (not (integer? (tag n))) (< (dl-cmp n (iv-num 0)) 0))
             (ci-wrong s "make-string size" n "unsigned-byte"))
            ((>= (dl-cmp n (iv-num (ca-size-limit))) 0) (ci-unsupported s "array size"))
            (else
              (let ((c (ci-opt args 1 "initial-element" (one "char" (node " ")))))
                (if (/= (tag c) "char") (ci-wrong s "make-string initial element" c "character")
                  (ca-convert s "character" (dl-make-vector n c)))))))))
(defun ca-make ((s node) (op str) (args node)) node
  (let* ((dims (ci-arg args 0)) (shape (if (dl-number? dims) (one "vector" dims) (dl-vector (ci-pack s dims))))
         (checked (if (>= (size shape) 64) (ci-error s "error" "array rank limit") shape))
         (count (fold (i 0 (size checked)) (n 1)
                  (let ((v (at shape i)))
                    (if (and (integer? (tag v)) (>= (pos v) 0) (< (pos v) (ca-size-limit)) (< (* n (pos v)) (ca-size-limit)))
                      (* n (pos v)) (progn (ci-unsupported s "array size") 0)))))
         (kind (if (= op "make-string") "character" (ca-element-kind s (ci-opt args 1 "element-type" (ci-yes)))))
         (base (ci-opt args 1 "displaced-to" (ci-nil))) (off (ci-opt args 1 "displaced-index-offset" (iv-num 0)))
         (initial (ci-opt args 1 "initial-element"
                    (cond ((or (= kind "character") (= kind "base-char")) (one "char" (node " ")))
                          ((= kind "bit") (iv-num 0)) ((sa-numeric-kind? kind) (sa-numeric-zero kind))
                          (else (ci-nil)))))
         (contents (ci-opt args 1 "initial-contents" (missing)))
         (data (cond ((or (not (ci-ok s)) (= kind "nil")) (node "vector"))
                     ((found contents) (let ((items (node "vector"))) (ca-flatten s shape 0 contents items false) items))
                     ((not (ci-null base)) (node "vector"))
                     ((sa-numeric-kind? kind) (missing))
                     (else (dl-make-vector (iv-num count) initial)))))
    (cond ((not (ci-ok s)) (ci-nil)) ((= op "make-list") (dl-suffix data 0))
          ((= kind "nil") (ca-nil-make s shape base off count args))
          ((not (ci-null base)) (ca-make-view s shape kind base off count args))
          ((sa-numeric-kind? kind) (sa-make-numeric s shape kind count data initial args))
          ((dl-truth (ci-opt args 1 "adjustable" (ci-nil)))
           (ca-make-owned s shape kind data args))
          ((/= (size shape) 1) (two "array" shape (ca-element-storage s kind data)))
          (else (let ((fill (ci-opt args 1 "fill-pointer" (ci-nil))))
                  (cond ((ci-null fill) (ca-convert s kind data))
                        ((or (= kind "character") (= kind "base-char"))
                         (sh-buffer s data fill (ci-opt args 1 "adjustable" (ci-nil))))
                        (else (sh-vector s data fill (ci-opt args 1 "adjustable" (ci-nil)) kind))))))))
; Array addressing is shared by reads and stores. Bounds are checked
; against each dimension before deriving the row-major linear index.
(defun ca-array-query ((s node) (op str) (args node)) node
  (let ((a (ci-arg args 0)))
    (cond ((= (size args) 0) (ci-bad s op))
          ((not (cf-array? a)) (ci-wrong s op a "array"))
          ((= op "array-in-bounds-p") (sa-bounds s (cq-shape a) args))
          ((= op "sb-kernel::array-dimensions-equal")
           (cond ((/= (size args) 2) (ci-bad s op))
                 ((not (cf-array? (at args 1))) (ci-wrong s op (at args 1) "array"))
                 (else (dl-bool (sa-equal-shape (cq-shape a) (cq-shape (at args 1)))))))
          ((= op "sb-kernel::array-dimensions-equal-list")
           (if (= (size args) 2) (dl-bool (sa-equal-dimensions-list (cq-shape a) (at args 1)))
             (ci-bad s op)))
          (else (ca-array-index s (cq-shape a) op args)))))
(defun ca-array-index ((s node) (shape node) (op str) (args node)) node
  (cond ((= op "row-major-aref") (if (= (size args) 2) (ci-arg args 1) (ci-bad s op)))
        ((/= (size shape) (- (size args) 1)) (ci-error s "simple-error" "wrong number of subscripts"))
        (else
         (let ((index (sa-row-major shape args)))
           (if (= (tag index) "invalid-axis")
             (let ((axis (pos (at index 0))))
               (ca-index-error s op (at args (+ axis 1)) (pos (at shape axis))))
             index)))))
(defun ca-store-index ((s node) (data node) (index node) (value node)) node
  (if (not (ci-ok s)) (ci-nil)
    (if (ca-subscript? index (iv-num (size data)))
      (progn (set-at! data (pos index) value) value)
      (ca-index-error s "index" index (size data)))))
(defun ca-store-bit ((s node) (data node) (index node) (value node)) node
  (if (or (= (tag value) "0") (= (tag value) "1"))
    (ca-store-index s data index value)
    (ci-wrong s "bit element" value "bit")))
(defun ca-store-string ((s node) (text node) (index node) (value node)) node
  (if (and (integer? (tag index)) (>= (pos index) 0)
           (< (pos index) (pos (dl-length text))) (= (tag value) "char"))
    (ca-replace s text index (iv-num (+ (pos index) 1)) value)
    (ci-type-error s "string element")))
(defun ca-store-array ((s node) (op str) (args node) (value node)) node
  (let* ((array (ci-arg args 0)) (index (ca-array-index s (at array 0) op args)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (= op "elt") (or (not (ca-vector-view? array)) (>= (pos index) (pos (ca-view-length array))))) (ci-type-error s "sequence index"))
          (else (ca-linear-write s array index value)))))
 ; A bit array has bit storage, regardless of its rank. A fill pointer
; is not part of array dimensions and does not limit these operations.
(defun ca-bit-array? ((x node)) bool
  (and (cf-array? x) (= (cq-element x) "bit")))
(defun ca-bit-access-index ((s node) (op str) (args node)) node
  (let* ((x (ci-arg args 0)) (simple (= op "sbit"))
         (expected (ci-two (ci-cl-symbol s (if simple "simple-array" "array")) (ci-cl-symbol s "bit"))))
    (cond ((= (size args) 0) (ci-bad s op))
          ((or (not (ca-bit-array? x)) (and simple (or (ca-view? x) (sh-pointer? x))))
           (ci-exit s "error" (node "type-error") (add (add (two "condition" (node "type-error") (node op)) x) expected)))
          (else (ca-array-index s (cq-shape x) op args)))))
(defun ca-bit-access-read ((s node) (op str) (args node)) node
  (let ((index (ca-bit-access-index s op args)))
    (if (ci-ok s) (ca-linear-read s (ci-arg args 0) index) (ci-nil))))
(defun ca-bit-access-write ((s node) (op str) (args node) (value node)) node
  (let ((index (ca-bit-access-index s op args)))
    (if (ci-ok s) (ca-linear-write s (ci-arg args 0) index value) (ci-nil))))
(defun ca-bit-shape? ((a node) (b node)) bool
  (and (ca-bit-array? b) (dl-vector-equal (cq-shape a) (cq-shape b))))
(defun ca-bit-operator ((op str) (x node) (y node)) node
  (let ((a (= (tag x) "1")) (b (= (tag y) "1")))
    (iv-num (if (cond ((= op "bit-and") (and a b))
                      ((= op "bit-andc1") (and (not a) b))
                      ((= op "bit-andc2") (and a (not b)))
                      ((= op "bit-eqv") (= a b))
                      ((= op "bit-ior") (or a b))
                      ((= op "bit-nand") (not (and a b)))
                      ((= op "bit-nor") (not (or a b)))
                      ((= op "bit-orc1") (or (not a) b))
                      ((= op "bit-orc2") (or a (not b)))
                      ((= op "bit-not") (not a))
                      (else (/= a b))) 1 0))))
(defun ca-bit-combine ((s node) (op str) (a node) (b node) (target node)) node
  (let* ((x (ca-array-values s a)) (y (ca-array-values s b))
         (values0 (fold (i 0 (size x)) (v (node "vector"))
                    (add v (ca-bit-operator op (at x i) (if (= op "bit-not") (ci-nil) (at y i)))))))
    (if (ci-null target)
      (let ((data (ca-convert s "bit" values0)))
        (if (= (size (cq-shape a)) 1) data (two "array" (cq-shape a) data)))
      (let ((out (if (= (tag target) "t") a target)))
        (fold (i 0 (size values0)) (n 0) (ca-linear-write s out (iv-num i) (at values0 i)) 0) out))))
(defun ca-bit-operation ((s node) (op str) (args node)) node
  (let* ((unary (= op "bit-not")) (required (if unary 1 2))
         (a (ci-arg args 0)) (b (if unary a (ci-arg args 1))) (target (ci-arg args required)))
    (cond ((or (< (size args) required) (> (size args) (+ required 1))) (ci-bad s op))
          ((not (ca-bit-array? a)) (ci-wrong s op a "array"))
          ((not (ca-bit-shape? a b)) (ci-wrong s op b "array"))
          ((and (not (ci-null target)) (/= (tag target) "t") (not (ca-bit-shape? a target)))
           (ci-wrong s op target "array"))
          ((and (bb-vector? a) (bb-vector? b) (or (ci-null target) (= (tag target) "t") (bb-vector? target)))
           (let ((out (cond ((ci-null target) (sb-bits-raw a)) ((= (tag target) "t") a) (else target))))
             (bb-combine op a b out (size a))))
          (else (ca-bit-combine s op a b target)))))
(defun ca-elt ((s node) (op str) (args node)) node
  (let ((x (ci-arg args 0)) (idx (ci-arg args 1)))
    (cond ((and (= op "elt") (/= (size args) 2)) (ci-bad s op))
          ((and (= op "elt") (not (cf-type s x (node "sequence")))) (ci-wrong s op x "sequence"))
          ((= (tag x) "array")
           (let ((index (ca-array-index s (at x 0) op args)))
             (cond ((not (ci-ok s)) (ci-nil))
                   ((and (= op "elt") (>= (pos index) (pos (ca-view-length x)))) (ca-index-error s "sequence index" idx (pos (ca-view-length x))))
                   (else (ca-linear-read s x index)))))
          ((/= (size args) 2) (ci-bad s op))
          ((and (sh-pointer? x) (/= op "elt")) (cf-index s (at x 1) idx))
          (else (cf-index s x idx)))))
; SBCL src/code/seq.lisp REPLACE: use both independent intervals.
; Snapshot the selected source before any destination write, including
; self-replacement and overlapping displaced vector views.
(defun ca-replace-bounds? ((start node) (stop node) (n i64)) bool
  (and (integer? (tag start)) (integer? (tag stop)) (<= 0 (pos start))
       (<= (pos start) (pos stop)) (<= (pos stop) n)))
(defun ca-replace-range ((s node) (x node) (i node) (end node) (v node)
                          (start2 node) (end2 node)) node
  (let* ((items (cf-sequence s x)) (stop (if (ci-null end) (iv-num (size items)) end))
         (source (if (= (tag v) "char") (one "" v) (cf-sequence s v)))
         (stop2 (if (ci-null end2) (iv-num (size source)) end2)))
    (if (and (ci-ok s) (ca-replace-bounds? i stop (size items))
             (ca-replace-bounds? start2 stop2 (size source)))
      (let* ((n (dt-min (- (pos stop2) (pos start2)) (- (pos stop) (pos i))))
             (src (fold (j 0 n) (snapshot (node "")) (add snapshot (at source (+ (pos start2) j))))))
        (fold (j 0 n) (k 0)
          (set-at! items (+ (pos i) j) (at src j)) 0)
        (cond ((ci-pair x)
               (let ((cur (dl-box (cf-nthcdr s i x))))
                 (fold (j 0 n) (dummy 0)
                   (when (and (ci-ok s) (ci-more cur))
                     (set-at! (at cur 0) 0 (at src j)) (ci-next cur)) 0)) (progn0))
              ((= (tag x) "fill-vector")
               (fold (j 0 n) (dummy 0)
                 (when (ci-ok s) (ca-linear-write s x (iv-num (+ (pos i) j)) (at src j)) (progn0)) 0) (progn0))
              ((ca-vector-view? x)
               (fold (j 0 n) (dummy 0)
                 (when (ci-ok s) (ca-linear-write s x (iv-num (+ (pos i) j)) (at src j)) (progn0)) 0) (progn0))
              ((= (tag x) "text") (let ((str (ca-text s items))) (when (ci-ok s) (sh-sync-string x items) (set-at! x 0 (at str 0)))) (progn0)) (else (progn0))) v)
      (ci-type-error s "sequence bounds"))))
(defun ca-replace ((s node) (x node) (i node) (end node) (v node)) node
  (ca-replace-range s x i end v (iv-num 0) (ci-nil)))
(defun ca-replace-call ((s node) (args node) (x node) (y node)) node
  (cond ((not (sp-valid s args "replace" 2 -1 "start1 end1 start2 end2")) (ci-nil))
        ((not (cf-type s x (node "sequence"))) (ci-wrong s "replace" x "sequence"))
        ((not (cf-type s y (node "sequence"))) (ci-wrong s "replace" y "sequence"))
        ((and (bb-vector? x) (bb-vector? y)) (bb-replace s args x y))
        (else
         (ca-replace-range s x (ci-opt args 2 "start1" (iv-num 0)) (ci-opt args 2 "end1" (ci-nil))
                           y (ci-opt args 2 "start2" (iv-num 0)) (ci-opt args 2 "end2" (ci-nil)))
         x)))
; SBCL src/pcl/braid.lisp CLASS-OF uses the class of the object's layout.
; Lispect stores a model on an instance, a layout key on a structure,
; and the concrete condition type in field zero of a condition.
(defun ca-class-of ((s node) (x node)) node
  (let* ((kind (tag x)) (classes (at s 20)))
    (cond ((= kind "object") (at x 0))
          ((= kind "struct")
           (let ((model (ci-get classes (get x 0))))
             (if (found model) model (ci-error s "error" "unknown structure class"))))
          (else
           (let* ((name (cond ((dl-number? x) "integer") ((ci-null x) "null")
                              ((or (= kind "sym") (= kind "t")) "symbol")
                              ((= kind "text") "string")
                              ((= kind "class") (cf-metaclass-name s x))
                              (else (cf-builtin-type-name x))))
                  (model (ci-get classes name)))
             (if (found model) model (ci-put classes name (one "class" (node name)))))))))
(defun ca-standard-class-name? ((s node) (name str)) bool
  (and (found (ci-external (ci-package s "cl") name))
                   (or (cf-known-condition? name)
                       (ci-has " t array bit-vector broadcast-stream built-in-class character class complex concatenated-stream cons echo-stream file-stream float function generic-function hash-table integer list logical-pathname method method-combination null number package pathname random-state ratio rational readtable real restart sequence standard-class standard-generic-function standard-method standard-object stream string string-stream structure-class structure-object symbol synonym-stream two-way-stream vector " name))))
(defun ca-extra ((s node) (env node) (op str) (args node) (x node) (y node)) node
  (cond
    ((and (= op "coerce") (/= (size args) 2)) (ci-bad s op))
    ((and (= op "coerce") (or (cf-type s x y)
                              (and (= (tag y) "class") (same-node? (ca-class-of s x) y)))) x)
    ((and (= op "coerce") (= (ci-key y) "function"))
     (cond ((and (ci-pair x) (= (ci-key (ci-car x)) "lambda"))
            (sn-template s (missing) (ci-nil) (ci-cdr x)))
           ((or (dl-kind x "symbolp") (se-simple-writer? x))
            (sx-function-op s "fdefinition" (one "args" x)))
           (else (ci-wrong s op x "function"))))
    ((and (= op "coerce") (= (ci-key y) "character")) (cn-character-designator s x))
    ((and (= op "coerce") (= (ci-key y) "complex") (dl-real? x))
     (cn-complex s x (iv-num 0)))
    ((and (= op "coerce") (dl-real? x) (ci-has " float short-float single-float long-float double-float " (ci-name y)))
     (cn-fit s x (if (or (= (ci-name y) "long-float") (= (ci-name y) "double-float")) "double" "single")))
    ((and (= op "coerce") (dl-numeric? x)
          (ci-has " float single-float double-float " (cf-complex-restricted-kind y)))
     (let* ((part-type (cf-complex-restricted-kind y))
            (realpart (dl-realpart x)) (imagpart (dl-imagpart x))
            (kind (cond ((= part-type "double-float") "double")
                        ((= part-type "single-float") "single")
                        (else (dl-promote realpart imagpart))))
            (real (cn-fit s realpart kind)) (imag (cn-fit s imagpart kind)))
       (if (ci-ok s) (cn-complex s real imag) (ci-nil))))
    ((= op "coerce")
     (if (and (cq-result-type? y) (cf-type s x (node "sequence")))
       (cq-from-items s y (cf-sequence s x))
       (ci-exit s "error" (node "type-error") (add (add (two "condition" (node "type-error") (node op)) x) y))))
    ((= op "concatenate")
     (let ((items (node "args")))
       (fold (i 1 (size args)) (n 0)
         (each (cf-sequence s (at args i)) (lambda ((v node)) unit (push! items v))) 0)
       (if (= (size args) 0) (ci-bad s op) (cq-from-items s x items))))
    ((= op "read-from-string") (cr-string-input s args (cf-text-view s x) y))
    ((or (= op "integer-length") (= op "logcount"))
     (cond ((/= (size args) 1) (ci-bad s op))
           ((not (dl-number? x)) (ci-wrong s op x "integer"))
           (else (iv-num (sb-measure-raw (sx-integer x) (= op "integer-length"))))))
    ((= op "copy-readtable") (sh-copy-readtable s args))
    ((= op "proclaim") (if (= (size args) 1) (cs-proclaim s x) (ci-bad s op)))
    ((= op "class-of")
     (if (= (size args) 1) (ca-class-of s x) (ci-bad s op)))
    ((= op "find-class")
     (let* ((name (ci-key x)) (old (ci-get (at s 20) name)))
       (cond ((or (< (size args) 1) (> (size args) 3)) (ci-bad s "find-class"))
             ((not (dl-kind x "symbolp")) (ci-wrong s "find-class" x "symbol"))
             ((found old) old)
             ((ca-standard-class-name? s name)
                                (ci-put (at s 20) name (one "class" (node name))))
             ((and (> (size args) 1) (ci-null y)) (ci-nil))
             (else (ci-error s "error" (cat "unknown class " name))))))
    (else (ci-unsupported s op))))
