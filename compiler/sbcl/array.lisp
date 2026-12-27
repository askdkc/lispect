; SBCL 2.6.11 src/code/array.lisp. CMUCL public domain. See COPYING
; and CREDITS. A shape holds physical dimensions, not the fill pointer.
(defun sa-equal-shape ((a node) (b node)) bool
  (and (= (size a) (size b))
       (fold (i 0 (size a)) (ok true) (and ok (= (get a i) (get b i))))))
(defun sa-equal-dimensions-list ((shape node) (dims node)) bool
  (let ((p (dl-box dims)))
    (and (fold (i 0 (size shape)) (ok true)
           (and ok (ci-more p) (ci-eql (at shape i) (ci-pop p))))
         (ci-null (dl-load p)))))
(defun ca-subscript? ((index node) (limit node)) bool
  (and (sx-fixnum? index) (>= (pos index) 0) (< (pos index) (pos limit))))
; ARRAY-IN-BOUNDS-P visits axes from the left. An earlier out-of-range
; integer ends the search before any later subscript type check.
(defun sa-bounds ((s node) (shape node) (args node)) node
  (if (/= (size shape) (- (size args) 1)) (ci-error s "simple-error" "wrong number of subscripts")
    (dl-bool
      (fold (i 0 (size shape)) (ok true)
        (and ok (let ((x (at args (+ i 1))))
          (cond ((ca-subscript? x (at shape i)) true)
                ((dl-number? x) false)
                (else (ci-type-error s "array-in-bounds-p") false))))))))
; %ARRAY-ROW-MAJOR-INDEX walks from the last dimension to the first.
; On failure keep the offending axis for the image's condition builder.
(defun sa-row-major ((shape node) (args node)) node
  (let* ((rank (size shape)) (axis (iv-num rank)) (chunk (iv-num 1)) (offset (iv-num 0)))
    (while (and (> (pos axis) 0)
                (ca-subscript? (at args (pos axis)) (at shape (- (pos axis) 1))))
      (move offset (+ (pos offset) (* (pos chunk) (pos (at args (pos axis))))))
      (move axis (- (pos axis) 1))
      (move chunk (* (pos chunk) (pos (at shape (pos axis))))))
    (if (= (pos axis) 0) offset (one "invalid-axis" (iv-num (- (pos axis) 1))))))

; %INTEGER-VECTOR-WIDETAG-AND-N-BITS-SHIFT uses the ascending ARM64
; element widths of src/compiler/generic/vm-array.lisp. These are the
; declared value widths. A 7-bit element occupies an 8-bit lane.
(defun sa-unsigned-width ((bits i64)) i64
  (cond ((<= bits 1) 1) ((<= bits 2) 2) ((<= bits 4) 4) ((<= bits 7) 7)
        ((<= bits 8) 8) ((<= bits 15) 15) ((<= bits 16) 16) ((<= bits 31) 31)
        ((<= bits 32) 32) ((<= bits 62) 62) ((<= bits 63) 63) (else 64)))
(defun sa-signed-width ((bits i64)) i64
  (cond ((<= bits 8) 8) ((<= bits 16) 16) ((<= bits 32) 32) ((<= bits 63) 63) (else 64)))
(defun sa-byte-kind ((signed bool) (bits i64)) str
  (cond ((or (< bits 1) (> bits 64)) "t")
        ((and (not signed) (= bits 1)) "bit")
        ((and signed (= (sa-signed-width bits) 63)) "fixnum")
        (else (cat3 (if signed "(signed-byte " "(unsigned-byte ")
                    (decimal (if signed (sa-signed-width bits) (sa-unsigned-width bits))) ")"))))
(defun sa-byte-type? ((kind str)) bool
  (or (begins kind "(signed-byte ") (begins kind "(unsigned-byte ")))
(defun sa-byte-width ((kind str)) i64
  (integer (slice kind (if (begins kind "(signed") 13 15) (- (bytes kind) 1))))
(defun sa-numeric-kind? ((kind str)) bool
  (or (sa-complex-kind? kind) (= kind "fixnum") (= kind "single-float") (= kind "double-float") (sa-byte-type? kind)))
; Intersect integer ranges before upgrading to a storage class. A signed
; width includes the sign bit. Darwin ARM64 fixnums have 62 value bits.
; See src/code/type.lisp TYPE-INTERSECTION and src/code/cross-misc.lisp
; UPGRADED-ARRAY-ELEMENT-TYPE. Do not upgrade the operands independently.
(defun sa-byte-intersection ((parts node)) str
  (let ((p (dl-box parts)) (unsigned (node "")) (width (iv-num 65)))
    (while (and (ci-more p) (>= (pos width) 0))
      (let* ((type (ci-pop p)) (head0 (ci-key (ci-car type))) (bits (ci-first type 1)))
        (cond ((= (ci-key type) "fixnum") (move width (dt-min (pos width) 62)))
              ((and (ci-has " signed-byte unsigned-byte " head0)
                    (ci-null (ci-cdr (ci-cdr type))) (integer? (tag bits)) (> (pos bits) 0))
               (when (= head0 "unsigned-byte") (set-tag! unsigned "yes"))
               (move width (dt-min (pos width) (- (pos bits) (if (= head0 "signed-byte") 1 0)))))
              (else (move width -1)))))
    (if (or (not (ci-null (dl-load p))) (< (pos width) 0)) "t"
      (sa-byte-kind (not (found unsigned)) (if (found unsigned) (dt-max 1 (pos width)) (+ 1 (pos width)))))))
(defun sa-upgrade-number ((type node)) str
  (let ((name (ci-name (if (ci-pair type) (ci-car type) type))))
    (cond ((and (= name "and") (ci-pair type)) (sa-byte-intersection (ci-cdr type)))
          ((and (= name "integer") (ci-pair type))
           (sa-interval-kind (ci-first type 1) (ci-first type 2)))
          ((and (= name "mod") (ci-pair type) (dl-number? (ci-first type 1))
                (> (dl-cmp (ci-first type 1) (iv-num 0)) 0))
           (sa-interval-kind (iv-num 0) (ci-one (ci-first type 1))))
          ((and (= name "complex") (ci-pair type)) (sa-complex-kind (ci-first type 1)))
          ((= name "fixnum") "fixnum")
          ((or (= name "single-float") (= name "short-float")) "single-float")
          ((or (= name "double-float") (= name "long-float")) "double-float")
          ((and (or (= name "unsigned-byte") (= name "signed-byte"))
                (ci-pair type) (ci-pair (ci-cdr type)) (ci-null (ci-cdr (ci-cdr type)))
                (integer? (tag (ci-first type 1))))
           (sa-byte-kind (= name "signed-byte") (pos (ci-first type 1))))
          (else "t"))))
(defun sa-numeric-zero ((kind str)) node
  (cond ((sa-complex-kind? kind)
         (let ((z (one (if (= kind "(complex single-float)") "single" "double") (iv-num 0))))
           (two "complex" z z)))
        ((= kind "single-float") (one "single" (iv-num 0)))
        ((= kind "double-float") (one "double" (iv-num 0)))
        (else (iv-num 0))))
(defun sa-element-fits? ((kind str) (v node)) bool
  (cond ((sa-complex-kind? kind)
         (let ((fmt (if (= kind "(complex single-float)") "single" "double")))
           (and (= (tag v) "complex") (= (get v 0) fmt) (= (get v 1) fmt))))
        ((= kind "single-float") (= (tag v) "single"))
        ((= kind "double-float") (= (tag v) "double"))
        ((= kind "fixnum") (sx-fixnum? v))
        ((not (dl-number? v)) false)
        (else (let* ((signed (begins kind "(signed")) (width (sa-byte-width kind))
                     (shift (if signed (- width 1) width)))
                (cond ((< shift 63)
                       (and (integer? (tag v)) (>= (pos v) (if signed (- (shl 1 shift)) 0))
                            (< (pos v) (shl 1 shift))))
                      (signed (integer? (tag v)))
                      (else (and (not (dl-neg? (tag v)))
                                 (< (dl-cmp v (node (if (= width 64) "18446744073709551616"
                                                        "9223372036854775808"))) 0))))))))
; VECTOR-LENGTH-IN-WORDS, including the NIL-vector sentinel.
(defun sa-vector-words ((length i64) (shift i64)) i64
  (cond ((= shift 63) 0)
        ((>= shift 6) (shl length (- shift 6)))
        (else (let ((per (shl 1 (- 6 shift)))) (/ (+ length (- per 1)) per)))))

; src/compiler/generic/vm-array.lisp, in the order of arm64.tags.
; Unsigned and signed fixnum arrays store tagged values. Other integer
; arrays store untagged two's complement, even for 63-bit elements.
(defun sa-integer-tag ((signed bool) (bits i64)) i64
  (if signed
    (cond ((= bits 8) 189) ((= bits 16) 193) ((= bits 32) 197)
          ((= bits 63) 201) ((= bits 64) 205) (else 0))
    (cond ((= bits 2) 145) ((= bits 4) 149) ((= bits 7) 153) ((= bits 8) 157)
          ((= bits 15) 161) ((= bits 16) 165) ((= bits 31) 169) ((= bits 32) 173)
          ((= bits 62) 177) ((= bits 63) 181) ((= bits 64) 185) (else 0))))
(defun sa-data-tag ((kind str)) i64
  (cond ((= kind "fixnum") 201) ((= kind "single-float") 209) ((= kind "double-float") 213)
        ((= kind "(complex single-float)") 217) ((= kind "(complex double-float)") 221)
        ((sa-byte-type? kind) (sa-integer-tag (begins kind "(signed") (sa-byte-width kind)))
        (else 0)))
(defun sa-signed-lane ((bits i64) (sign i64)) i64
  (- (logxor bits sign) sign))
(defun sa-encode-lane ((kind i64) (v node)) i64
  (cond ((or (= kind 177) (= kind 201)) (shl (pos v) 1))
        ((or (= kind 209) (= kind 213)) (cn-float-bits v))
        ((= kind 217) (cn-join-words (cn-float-bits (at v 1)) (cn-float-bits (at v 0))))
        (else (if (integer? (tag v)) (pos v) (cn-low-word v)))))
(defun sa-decode-lane ((kind i64) (bits i64)) node
  (cond ((or (= kind 177) (= kind 201)) (iv-num (shx-from-fixnum-bits bits)))
        ((= kind 185) (shx-unsigned-word bits))
        ((= kind 189) (iv-num (sa-signed-lane bits 128)))
        ((= kind 193) (iv-num (sa-signed-lane bits 32768)))
        ((= kind 197) (iv-num (sa-signed-lane bits 2147483648)))
        ((= kind 209) (cn-make-float "single" (sa-signed-lane bits 2147483648)))
        ((= kind 213) (cn-make-float "double" bits))
        ((= kind 217)
         (two "complex" (cn-make-float "single" (sa-signed-lane (logand bits 4294967295) 2147483648))
                        (cn-make-float "single" (cn-high-word bits))))
        (else (iv-num bits))))
(defun sa-emit-element ((kind i64) (i i64) (v node) (store (fn (i64 i64) unit))) unit
  (if (= kind 221)
    (progn (funcall store (* i 2) (cn-float-bits (at v 0)))
           (funcall store (+ (* i 2) 1) (cn-float-bits (at v 1))))
    (funcall store i (sa-encode-lane kind v))))
(defun sa-initialize ((s node) (kind str) (items node) (store (fn (i64 i64) unit))) unit
  (let ((widetag (sa-data-tag kind)))
    (fold (i 0 (size items)) (k 0)
      (when (ci-ok s)
        (let ((x (at items i)))
          (if (sa-element-fits? kind x) (sa-emit-element widetag i x store)
            (progn (ci-type-error s "numeric array element") (progn0))))) 0)
    (progn0)))

; INTEGER-INTERVAL-WIDETAG only needs lengths through N-WORD-BITS.
; An exclusive bound moves inward by one integer before upgrading.
(defun sa-bound-width ((v node)) i64
  (let ((mag (if (dl-neg? (tag v)) (dl-sub (dl-neg v) (iv-num 1)) v)))
    (cond ((integer? (tag mag)) (cn-word-length (pos mag)))
          ((< (dl-cmp mag (node "18446744073709551616")) 0) 64)
          (else 65))))
(defun sa-inclusive-bound ((v node) (lower bool)) node
  (cond ((dl-number? v) v)
        ((and (ci-pair v) (ci-null (ci-cdr v)) (dl-number? (ci-car v)))
         (dl-add (ci-car v) (iv-num (if lower 1 -1))))
        (else (ci-nil))))
(defun sa-interval-kind ((low node) (high node)) str
  (let ((a (sa-inclusive-bound low true)) (b (sa-inclusive-bound high false)))
    (cond ((or (ci-null a) (ci-null b)) "t")
          ((> (dl-cmp a b) 0) "nil")
          (else (let ((width (dt-max (sa-bound-width a) (sa-bound-width b))))
                  (if (dl-neg? (tag a)) (sa-byte-kind true (+ width 1))
                    (sa-byte-kind false (dt-max 1 width))))))))
(defun sa-complex-kind ((type node)) str
  (let ((name (ci-name type)))
    (cond ((or (= name "single-float") (= name "short-float")) "(complex single-float)")
          ((or (= name "double-float") (= name "long-float")) "(complex double-float)")
          (else "t"))))
(defun sa-complex-kind? ((kind str)) bool
  (or (= kind "(complex single-float)") (= kind "(complex double-float)")))

; Recover the declared type from a FOP-SPEC-VECTOR widetag. Several
; types have the same lane width, so deriving this from width loses data.
(defun sa-storage-kind ((kind i64)) str
  (cond ((= kind 209) "single-float") ((= kind 213) "double-float")
        ((= kind 217) "(complex single-float)") ((= kind 221) "(complex double-float)")
        ((= kind 201) "fixnum")
        ((= kind 177) "(unsigned-byte 62)") ((= kind 181) "(unsigned-byte 63)")
        ((or (= kind 153) (= kind 161) (= kind 169))
         (sa-byte-kind false (- (sb_lane_width kind) 1)))
        ((sb_lane_tag kind) (sa-byte-kind (>= kind 189) (sb_lane_width kind)))
        (else "")))

; Physical data behind a simple specialized array header.
(defun sa-raw-data ((vector node)) node (at (at vector 1) 0))
