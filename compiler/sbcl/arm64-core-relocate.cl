; SBCL 2.6.11 src/runtime/coreparse.c set_adjustment, calc_adjustment,
; inverse_adjust, adjust_word_at, adjust_pointers and the FDEFN and
; ARM64 SIMPLE-FUN self-pointer fixups in fix_space. See lispobj.h and
; symbol-tls.inc. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "LISPECT-CORE")

(defstruct adjustment start end delta)

(defun space-adjustment (entry base)
  (let* ((start (core-space-address entry))
         (bytes (core-space-bytes entry))
         (delta (- base start)))
    (unless (or (zerop bytes) (zerop delta))
      (when (= (core-space-id entry) static-core-space-id)
        (error "Static space cannot move on this target"))
      (assert (and (zerop (mod base sb-c:+backend-page-bytes+))
                   (<= 0 base (+ base bytes) (ash 1 64))))
      (make-adjustment :start start :end (+ start bytes) :delta delta))))

; Ranges are pushed in load order so later adjustments take precedence.
(defun adjust-word (ranges word)
  (dolist (r ranges word)
    (when (and (<= (adjustment-start r) word) (< word (adjustment-end r)))
      (return (+ word (adjustment-delta r))))))

(defun inverse-adjust (ranges word)
  (dolist (r ranges word)
    (let ((original (- word (adjustment-delta r))))
      (when (and (<= (adjustment-start r) original) (< original (adjustment-end r)))
        (return original)))))

(defun adjust-word-at (ranges sap slot tagged)
  (let* ((offset (ash slot word-shift))
         (old (sb-fasl::sap-ref-64 sap offset)))
    (when (or (not tagged) (= (logand old 3) 3))
      (let ((new (adjust-word ranges old)))
        (unless (= old new)
          (setf (sb-fasl::sap-ref-64 sap offset) new))))))

(defun relocate-fdefn (ranges sap)
  (assert (= (logand (sb-fasl::sap-ref-64 sap 0) sb-vm:widetag-mask) sb-vm:fdefn-widetag))
  (adjust-word-at ranges sap sb-vm:fdefn-name-slot t)
  (adjust-word-at ranges sap sb-vm:fdefn-fun-slot t)
  (adjust-word-at ranges sap sb-vm:fdefn-raw-addr-slot nil))

(defun relocate-simple-fun-self (ranges sap)
  (assert (= (logand (sb-fasl::sap-ref-64 sap 0) sb-vm:widetag-mask)
             sb-vm:simple-fun-widetag))
  (let ((entry (+ (adjust-word ranges (sb-fasl::sap-int sap))
                  (ash sb-vm:simple-fun-insts-offset word-shift)))
        (offset (ash sb-vm:simple-fun-self-slot word-shift)))
    (unless (= (sb-fasl::sap-ref-64 sap offset) entry)
      (setf (sb-fasl::sap-ref-64 sap offset) entry))
    entry))

; gencgc-impl.h NEXT_OBJECT and PAGE_LIMIT on GENCGC code pages.
; Decode code headers, jump tables and function offsets with the
; original Genesis readers, using only the data restored from disk.
(defun map-code-components (image spaces visit)
  (let* ((space (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
         (base (sb-fasl::gspace-byte-address space))
         (pages (core-image-pages image))
         (previous-end base))
    (dotimes (i (length pages))
      (let ((page (aref pages i)))
        (when (and page (= (logand (sb-fasl::lispect-core-page-type page) 7) 7))
          (let* ((start (+ base (* i sb-vm:gencgc-page-bytes)))
                 (limit (+ start (ash (sb-fasl::lispect-core-page-words-used page) word-shift)))
                 (cursor (max previous-end start)))
            (loop while (< cursor limit) do
              (let* ((code (sb-fasl::make-descriptor (+ cursor sb-vm:other-pointer-lowtag) space))
                     (size (sb-fasl::code-object-size code)))
                (unless (and (= (sb-fasl::descriptor-widetag code) sb-vm:code-header-widetag)
                             (plusp size) (zerop (mod size (* 2 n-word-bytes)))
                             (<= (+ cursor size) (+ base (ash (sb-fasl::gspace-free-word-index space)
                                                              word-shift))))
                  (error "Invalid code object at ~X" cursor))
                (when (plusp (sb-fasl::code-header-bytes code)) (funcall visit code))
                (incf cursor size)))
            (setq previous-end cursor)))))))

(defun relocate-code-component (ranges code)
  (let* ((base (sb-fasl::descriptor-base-address code))
         (space (sb-fasl::descriptor-gspace code))
         (sap (sb-fasl::make-model-sap base space))
         (boxed (sb-fasl::code-header-words code))
         (jump (sb-fasl::code-jump-table-words code))
         (trailer (ash (sb-fasl::code-trailer-ref code -4) -16))
         (entries (if (zerop trailer) 0 (sb-fasl::code-n-entries code))))
    (assert (and (>= boxed 2)
                 (<= (+ (ash (+ boxed jump) word-shift) trailer)
                     (sb-fasl::code-object-size code))))
    (loop for slot from 2 below boxed do (adjust-word-at ranges sap slot t))
    (loop for i from 1 below jump do (adjust-word-at ranges sap (+ boxed i) nil))
    (dotimes (i entries)
      (let ((address (+ (sb-fasl::sap-int (sb-fasl::code-instructions code))
                        (sb-fasl::%code-fun-offset code i))))
        (assert (<= (+ address (ash sb-vm:simple-fun-insts-offset word-shift))
                    (- (+ base (sb-fasl::code-object-size code)) trailer)))
        (relocate-simple-fun-self ranges (sb-fasl::make-model-sap address space))))
    entries))

; GENCGC initial core allocation (Genesis DYNAMIC-SPACE-CLAIM-N-WORDS).
; The symbol region contains SYMBOLs, FDEFNs and empty card tails.
; Darwin ARM64 keeps NIL in fixed static space, so symhash_adjust is zero.
(defun relocate-symbol (ranges sap)
  (adjust-word-at ranges sap sb-vm:symbol-name-slot nil)
  (adjust-word-at ranges sap sb-vm:symbol-value-slot t)
  (adjust-word-at ranges sap sb-vm:symbol-info-slot t)
  (adjust-word-at ranges sap sb-vm:symbol-fdefn-slot t))

(defun map-symbol-page (space start words visit-symbol visit-cell)
  (let ((offset 0) (symbols 0) (cells 0))
    (loop while (< offset words) do
      (let* ((sap (sb-fasl::make-model-sap (+ start (ash offset word-shift)) space))
             (header (sb-fasl::sap-ref-64 sap 0)))
        (case (logand header sb-vm:widetag-mask)
          (#.sb-vm:symbol-widetag
           (incf offset sb-vm:symbol-size)
           (assert (<= offset words))
           (funcall visit-symbol sap header)
           (incf symbols))
          (#.sb-vm:fdefn-widetag
           (incf offset sb-vm:fdefn-size)
           (assert (<= offset words))
           (when visit-cell (funcall visit-cell sap))
           (incf cells))
          (otherwise
           (unless (and (zerop header) (zerop (sb-fasl::sap-ref-64 sap n-word-bytes)))
             (error "Unexpected object in initial symbol region at ~X" (sb-fasl::sap-int sap)))
           (incf offset 2)))))
    (values symbols cells)))

(defun map-symbol-pages (image spaces visit-symbol &optional visit-cell)
  (let ((space (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
        (pages (core-image-pages image))
        (symbols 0) (cells 0))
    (dotimes (i (length pages))
      (let ((page (aref pages i)))
        (when (and page (= (sb-fasl::lispect-core-page-type page) 4))
          (multiple-value-bind (n m)
              (map-symbol-page space
                (+ (sb-fasl::gspace-byte-address space) (* i sb-vm:gencgc-page-bytes))
                (sb-fasl::lispect-core-page-words-used page) visit-symbol visit-cell)
            (incf symbols n)
            (incf cells m)))))
    (list symbols cells)))

(defun relocate-symbol-pages (image spaces ranges)
  (map-symbol-pages image spaces
    (lambda (sap header) (declare (ignore header)) (relocate-symbol ranges sap))
    (lambda (sap) (relocate-fdefn ranges sap))))

; The ARM64 static offsets are relative to tagged NIL. STATIC-FUN-OFFSET
; names the raw slot instead of the start of the FDEFN.
(defun relocate-static-bindings (spaces ranges)
  (map nil (lambda (name)
             (let* ((tagged (+ sb-vm:nil-value (sb-vm:static-symbol-offset name)))
                    (sap (core-sap spaces (- tagged sb-vm:other-pointer-lowtag))))
               (assert (= (logand (sb-fasl::sap-ref-64 sap 0) sb-vm:widetag-mask)
                          sb-vm:symbol-widetag))
               (relocate-symbol ranges sap)))
       sb-vm:+static-symbols+)
  (map nil (lambda (name)
             (let* ((raw (+ sb-vm:nil-value (sb-vm:static-fun-offset name)))
                    (sap (core-sap spaces (- raw (ash sb-vm:fdefn-raw-addr-slot word-shift)))))
               (relocate-fdefn ranges sap)))
       sb-vm:+static-fdefns+))

(defun relocate-core-bindings (image spaces ranges)
  (relocate-static-bindings spaces ranges)
  (destructuring-bind (symbols cells) (relocate-symbol-pages image spaces ranges)
    (values (+ symbols (length sb-vm:+static-symbols+))
            (+ cells (length sb-vm:+static-fdefns+)))))

; FIX_SPACE handles both words of an unheadered object as tagged
; pointers. In the initial GENCGC heap a list page contains only conses.
(defun relocate-list-pages (image spaces ranges)
  (let ((space (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
        (pages (core-image-pages image)) (count 0))
    (dotimes (i (length pages))
      (let ((page (aref pages i)))
        (when (and page (= (sb-fasl::lispect-core-page-type page) 5))
          (let* ((start (+ (sb-fasl::gspace-byte-address space) (* i sb-vm:gencgc-page-bytes)))
                 (sap (sb-fasl::make-model-sap start space))
                 (words (sb-fasl::lispect-core-page-words-used page)))
            (assert (zerop (mod words sb-vm:cons-size)))
            (dotimes (slot words) (adjust-word-at ranges sap slot t))
            (incf count (/ words sb-vm:cons-size))))))
    count))
