; SBCL 2.6.11 src/runtime/{gc-common.c,instance.inc,lispobj.h}
; and src/compiler/generic/vm-array.lisp. Darwin ARM64 GENCGC.
; CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "LISPECT-CORE")
(defparameter *array-kinds*
  (let ((table (make-array 256 :initial-element nil)))
    (map nil (lambda (row) (setf (aref table (sb-vm::saetp-typecode row)) row))
         sb-vm::*specialized-array-element-type-properties*)
    table))

(defun instance-length (header)
  (+ (logand (ash header (- sb-vm:instance-length-shift)) sb-vm:instance-length-mask)
     (logand (ash header -10) (ash header -9) 1)))

(defun mixed-size (sap header tag)
  (let ((kind (aref *array-kinds* tag))
        (payload (ash header (- sb-vm:n-widetag-bits))))
    (cond
      (kind
       (let* ((n (ash (sb-fasl::sap-ref-64 sap n-word-bytes) (- sb-vm:n-fixnum-tag-bits)))
              (bits (* (+ n (sb-vm::saetp-n-pad-elements kind)) (sb-vm::saetp-n-bits kind))))
         (sb-fasl::round-up (+ sb-vm:vector-data-offset (ceiling bits sb-vm:n-word-bits)) 2)))
      (t
       (case tag
         (#.sb-vm:instance-widetag (1+ (logior 1 (instance-length header))))
         (#.sb-vm:bignum-widetag (1+ (logior 1 (logand payload sb-bignum:maximum-bignum-length))))
         (#.sb-vm:filler-widetag (ash header -32))
         (#.sb-vm:weak-pointer-widetag
          (if (logbitp 8 header)
              (sb-fasl::round-up sb-vm:weak-pointer-size 2)
              (sb-fasl::round-up (+ sb-vm:vector-data-offset
                                    (ash (sb-fasl::sap-ref-64 sap n-word-bytes)
                                         (- sb-vm:n-fixnum-tag-bits))) 2)))
         ((#.sb-vm:closure-widetag #.sb-vm:funcallable-instance-widetag)
          (1+ (logior 1 (logand payload sb-vm:short-header-max-words))))
         ((#.sb-vm:ratio-widetag #.sb-vm:complex-rational-widetag #.sb-vm:value-cell-widetag)
          (1+ (logior 1 (logand payload #x7fffff))))
         ((#.sb-vm:double-float-widetag #.sb-vm:complex-single-float-widetag
           #.sb-vm:complex-double-float-widetag #.sb-vm:simd-pack-widetag #.sb-vm:sap-widetag)
          (1+ (logior 1 (logand payload 255))))
         ((#.sb-vm:simple-array-widetag #.sb-vm:complex-array-widetag
           #.sb-vm:complex-base-string-widetag #.sb-vm:complex-character-string-widetag
           #.sb-vm:complex-bit-vector-widetag #.sb-vm:complex-vector-widetag)
          (sb-fasl::round-up (+ sb-vm:array-dimensions-offset
                                (logand 255 (1+ (ash header (- sb-vm:array-rank-position))))) 2))
         (otherwise (error "Unhandled mixed tag ~X at ~X" tag (sb-fasl::sap-int sap))))))))

(defun map-mixed-objects (image spaces visit)
  (let* ((space (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
         (base (sb-fasl::gspace-byte-address space))
         (end (+ base (ash (sb-fasl::gspace-free-word-index space) word-shift)))
         (pages (core-image-pages image))
         (cursor base))
    (dotimes (i (length pages))
      (let ((page (aref pages i)))
        (when (and page (= 3 (logand 7 (sb-fasl::lispect-core-page-type page))))
          (let* ((start (+ base (* i sb-vm:gencgc-page-bytes)))
                 (limit (+ start (ash (sb-fasl::lispect-core-page-words-used page) word-shift))))
            (setq cursor (max cursor start))
            (loop while (< cursor limit) do
              (let* ((sap (sb-fasl::make-model-sap cursor space))
                     (header (sb-fasl::sap-ref-64 sap 0))
                     (tag (logand header sb-vm:widetag-mask))
                     (words (mixed-size sap header tag))
                     (next (+ cursor (ash words word-shift))))
                (unless (and (plusp words) (evenp words) (<= next end))
                  (error "Bad mixed object ~X at ~X, ~D words" header cursor words))
                (funcall visit sap tag words)
                (setq cursor next)))))))))

; GET_LAYOUT_BITMAP and BITMAP_LOGBITP. A signed high word provides
; the same extension past the last stored word as the C accessor.
(defun read-instance-bitmap (spaces layout)
  (let* ((sap (core-sap spaces (- layout sb-vm:instance-pointer-lowtag)))
         (header (sb-fasl::sap-ref-64 sap 0))
         (flags (sb-fasl::signed-sap-ref-64 sap (* 2 n-word-bytes)))
         (depth (ash flags (- -32 sb-vm:n-fixnum-tag-bits)))
         (extra (ceiling (max 0 (- depth sb-kernel::layout-id-vector-fixed-capacity)) 2))
         (fixed (+ (sb-kernel::type-dd-length sb-kernel::layout) extra))
         (length (instance-length header)))
    (assert (= (logand header sb-vm:widetag-mask) sb-vm:instance-widetag))
    (assert (> length fixed))
    (let ((bits (sb-fasl::signed-sap-ref-64 sap (ash length word-shift))))
      (loop for index downfrom (1- length) above fixed
            do (setq bits (logior (ash bits sb-vm:n-word-bits)
                                  (sb-fasl::sap-ref-64 sap (ash index word-shift)))))
      bits)))

(defun relocate-instance (spaces ranges sap words callable cache)
  (let* ((slot (if callable sb-vm::funcallable-instance-layout-slot 1))
         (layout (sb-fasl::sap-ref-64 sap (ash slot word-shift)))
         (bits (or (gethash layout cache)
                   (setf (gethash layout cache) (read-instance-bitmap spaces layout)))))
    (when callable (adjust-word-at ranges sap 1 nil))
    (adjust-word-at ranges sap slot nil)
    (loop for i from 1 below words
          when (and (/= i slot) (logbitp (1- i) bits))
          do (adjust-word-at ranges sap i t))))

; src/runtime/coreparse.c FIX_SPACE, SIMPLE_VECTOR_WIDETAG. A moved
; value does not invalidate a hash. A moved address-sensitive key does.
(defun relocate-hash-pairs (sap ranges)
  (let* ((data (sb-fasl::sap+ sap (ash sb-vm:vector-data-offset word-shift)))
         (length (ash (sb-fasl::sap-ref-64 sap n-word-bytes) (- sb-vm:n-fixnum-tag-bits)))
         (high (ash (sb-fasl::sap-ref-64 data 0) (- sb-vm:n-fixnum-tag-bits)))
         (end (* 2 (1+ high)))
         (rehash nil))
    (assert (and (>= length 5) (< end length)))
    (adjust-word-at ranges data (1- length) t)
    (loop for i from 2 below end by 2 do
      (let ((old (sb-fasl::sap-ref-64 data (ash i word-shift))))
        (when (and (= (logand old 3) 3) (/= old (adjust-word ranges old)))
          (setf (sb-fasl::sap-ref-64 data (ash i word-shift)) (adjust-word ranges old))
          (setq rehash t)))
      (adjust-word-at ranges data (1+ i) t))
    (when rehash
      (setf (sb-fasl::sap-ref-64 data n-word-bytes)
            (logior (sb-fasl::sap-ref-64 data n-word-bytes) (ash 1 sb-vm:n-fixnum-tag-bits))))))

(defun relocate-mixed-object (spaces ranges sap tag words cache)
  (cond
    ((or (= tag sb-vm:instance-widetag) (= tag sb-vm:funcallable-instance-widetag))
     (relocate-instance spaces ranges sap words (= tag sb-vm:funcallable-instance-widetag) cache))
    ((and (= tag sb-vm:simple-vector-widetag)
          (logtest (sb-fasl::sap-ref-64 sap 0)
                   (ash sb-vm:vector-addr-hashing-flag sb-vm:array-flags-position)))
     (relocate-hash-pairs sap ranges))
    ((or (and (aref *array-kinds* tag) (/= tag sb-vm:simple-vector-widetag))
         (member tag '(#.sb-vm:bignum-widetag #.sb-vm:double-float-widetag
                       #.sb-vm:complex-single-float-widetag #.sb-vm:complex-double-float-widetag
                       #.sb-vm:filler-widetag #.sb-vm:simd-pack-widetag #.sb-vm:sap-widetag))) nil)
    (t
     (when (= tag sb-vm:closure-widetag) (adjust-word-at ranges sap 1 nil))
     (loop for slot from 1 below words do (adjust-word-at ranges sap slot t)))))

(defun relocate-mixed-pages (image spaces ranges)
  (let ((cache (make-hash-table :test 'eql)) (objects 0))
    (map-mixed-objects image spaces
      (lambda (sap tag words)
        (relocate-mixed-object spaces ranges sap tag words cache)
        (incf objects)))
    (values objects (hash-table-count cache))))

; src/runtime/coreparse.c RELOCATE_HEAP and src/compiler/generic/genesis.lisp
; INITIALIZE-STATIC-SPACE. On ARM64 the symbol slots of NIL start one
; word before NIL as a cons. The other static bindings are visited by
; RELOCATE-STATIC-BINDINGS. Walk the remaining initial static objects.
(defun relocate-static-roots (spaces ranges)
  (let* ((static (find static-core-space-id spaces :key #'sb-fasl::gspace-identifier))
         (start (sb-fasl::gspace-byte-address static))
         (end (+ start (ash (sb-fasl::gspace-free-word-index static) word-shift)))
         (nil-sap (core-sap spaces (+ start sb-vm::nil-symbol-slots-offset)))
         (objects (+ start sb-vm::static-space-objects-offset))
         (cursor (+ objects (* (length sb-vm:+static-symbols+) sb-vm:symbol-size n-word-bytes)))
         (cache (make-hash-table :test 'eql)))
    (relocate-symbol ranges nil-sap)
    (setf (sb-fasl::sap-ref-64 nil-sap n-word-bytes) sb-vm:nil-value)
    (loop while (< cursor end) do
      (let* ((sap (core-sap spaces cursor))
             (header (sb-fasl::sap-ref-64 sap 0))
             (tag (logand header sb-vm:widetag-mask)))
        (cond
          ((= tag sb-vm:fdefn-widetag)
           (incf cursor (ash sb-vm:fdefn-size word-shift)))
          ((or (not (sb-fasl::is-other-immediate-lowtag header))
               (member tag '(#.sb-vm:character-widetag #.sb-vm:single-float-widetag
                             #.sb-vm:unbound-marker-widetag)))
           (adjust-word-at ranges sap 0 t)
           (adjust-word-at ranges sap 1 t)
           (incf cursor (ash sb-vm:cons-size word-shift)))
          (t
           (let ((words (mixed-size sap header tag)))
             (assert (and (plusp words) (<= (+ cursor (ash words word-shift)) end)))
             (relocate-mixed-object spaces ranges sap tag words cache)
             (incf cursor (ash words word-shift)))))))
    (assert (= cursor end))))

(defun relocate-initial-dynamic-space (image spaces new-base)
  (let* ((entry (find dynamic-core-space-id (core-image-spaces image) :key #'core-space-id))
         (change (space-adjustment entry new-base))
         (ranges (when change (list change)))
         (components 0) (functions 0))
    (dolist (other (core-image-spaces image))
      (unless (or (eq entry other)
                  (<= (+ new-base (core-space-bytes entry)) (core-space-address other))
                  (<= (+ (core-space-address other) (core-space-bytes other)) new-base))
        (error "Dynamic space overlaps another core space")))
    (map nil (lambda (page)
               (when page
                 (unless (member (sb-fasl::lispect-core-page-type page) '(3 4 5 7 19 23))
                   (error "Unexpected initial GENCGC page type"))))
         (core-image-pages image))
    (relocate-static-roots spaces ranges)
    (multiple-value-bind (symbols cells) (relocate-core-bindings image spaces ranges)
      (let ((conses (relocate-list-pages image spaces ranges))
            (mixed (relocate-mixed-pages image spaces ranges)))
        (map-code-components image spaces
          (lambda (code)
            (incf components)
            (incf functions (relocate-code-component ranges code))))
        (list symbols cells conses mixed components functions)))))

; Expose the adjusted virtual base only after all old-address walks finish.
; Share the relocated bytes, without changing the file directory.
(defun restore-image-spaces (stream image new-base)
  (let* ((spaces (read-core-spaces stream image))
         (dynamic (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
         (stats (relocate-initial-dynamic-space image spaces new-base))
         (moved (sb-fasl::make-gspace :dynamic dynamic-core-space-id new-base
                  :free-word-index (sb-fasl::gspace-free-word-index dynamic)
                  :data (sb-fasl::gspace-data dynamic))))
    (values (substitute moved dynamic spaces) image stats)))

(defun restore-genesis-spaces (stream expected-build-id new-base)
  (restore-image-spaces stream (read-core-pages stream expected-build-id) new-base))
