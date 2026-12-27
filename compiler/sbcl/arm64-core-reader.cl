; SBCL 2.6.11 tools-for-build/editcore.lisp and src/runtime/coreparse.c
; LOAD_CORE_FILE and PROCESS_DIRECTORY through the GC page section.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defpackage "LISPECT-CORE"
  (:use "COMMON-LISP" "SB-COREFILE")
  (:import-from "SB-VM" "N-WORD-BYTES" "WORD-SHIFT")
  (:import-from "SB-INT" "AVER"))
(in-package "LISPECT-CORE")

; The native host stores target octets in a SMALLVEC. Use the existing
; aligned Genesis word reader over that same storage.
(defvar *header-view*)
(defun %vector-raw-bits (buffer index)
  (assert (eq buffer (svref (sb-fasl::bigvec-outer-vector *header-view*) 0)))
  (sb-fasl::bvref-word *header-view* (ash index word-shift)))

(load "obj/lispect/core-reader.cl")

(defstruct core-space id words offset address bytes)
(defstruct core-image offset spaces pages bytes-allocated next-header-word)

(defun check-build-id (header ptr len expected)
  (unless (and (>= len 4) (= (%vector-raw-bits header ptr) (sb-fasl::gc-strategy-id))
               (= (%vector-raw-bits header (+ ptr 1)) sb-vm::gencgc-card-table-index-nbits)
               (= (%vector-raw-bits header (+ ptr 3)) (length expected))
               (>= (* (- len 4) n-word-bytes) (length expected)))
    (error "Incompatible GC configuration or build ID length"))
  (let ((start (ash (+ ptr 4) word-shift)))
    (dotimes (i (length expected))
      (unless (= (aref header (+ start i)) (char-code (char expected i)))
        (error "Core build ID mismatch")))))

(defun data-offset (base page)
  (+ base (* (1+ page) sb-c:+backend-page-bytes+)))

(defun read-space-directory (header ptr len base file-size)
  (let ((spaces nil))
    (do-directory-entry ((index ptr len) header)
      (let ((offset (data-offset base data-page))
            (bytes (* npages sb-c:+backend-page-bytes+)))
        (unless (and (member id (list dynamic-core-space-id static-core-space-id read-only-core-space-id))
                     (not (find id spaces :key #'core-space-id))
                     (<= (* nwords n-word-bytes) bytes)
                     (<= (+ offset bytes) file-size))
          (error "Unsupported or invalid Darwin core space ~S" id))
        (when (and (= id static-core-space-id) (/= addr sb-vm:static-space-start))
          (error "Static space address mismatch"))
        (when (and (= id dynamic-core-space-id) (> bytes sb-vm::default-dynamic-space-size))
          (error "Dynamic space too small for core"))
        (push (make-core-space :id id :words nwords :offset offset
                               :address addr :bytes bytes) spaces)))
    (assert (= (length spaces) 3))
    (nreverse spaces)))

(defun read-core-pages (stream expected-build-id)
  (let* ((*header-view* (sb-fasl::make-bigvec sb-c:+backend-page-bytes+))
         (header (svref (sb-fasl::bigvec-outer-vector *header-view*) 0))
         (size (file-length stream))
         (spaces nil) (checked nil))
    (assert (= (length header) sb-c:+backend-page-bytes+))
    (unless (and (>= size (length header)) (file-position stream 0))
      (error "Short or unseekable core header"))
    (let ((base (read-core-header stream header)))
      (assert (<= (+ base (length header)) size))
      (do-core-header-entry ((id len ptr) header)
        (unless (<= 0 len (- (ash (length header) (- word-shift)) ptr))
          (error "Bad length of core record ~S" id))
        (ecase id
          (#.build-id-core-entry-type-code
           (assert (not checked))
           (check-build-id header ptr len expected-build-id)
           (setq checked t))
          (#.directory-core-entry-type-code
           (assert (and checked (null spaces)))
           (setq spaces (read-space-directory header ptr len base size)))
          (#.page-table-core-entry-type-code
           (assert (and spaces (= len 3)))
           (let* ((dynamic (find dynamic-core-space-id spaces :key #'core-space-id))
                  (count (%vector-raw-bits header ptr))
                  (bytes (%vector-raw-bits header (1+ ptr)))
                  (offset (data-offset base (%vector-raw-bits header (+ ptr 2)))))
             (multiple-value-bind (pages total)
                 (sb-fasl::lispect-read-core-ptes
                  stream offset count bytes
                  (ceiling (* (core-space-words dynamic) n-word-bytes) sb-vm:gencgc-page-bytes))
               (return-from read-core-pages
                 (make-core-image :offset base :spaces spaces :pages pages
                                  :bytes-allocated total :next-header-word (+ ptr len))))))))
      (error "Missing core page table"))))

; src/runtime/coreparse.c PROCESS_DIRECTORY. Map the uncompressed
; initial image into separate Genesis memory spaces in the Lispect host.
(defun read-core-space (stream entry)
  (let* ((length (core-space-bytes entry))
         (data (sb-fasl::make-bigvec length))
         (id (core-space-id entry)))
    (assert (file-position stream (core-space-offset entry)))
    (loop for start from 0 below length by sb-fasl::+smallvec-length+
          for n = (min (- length start) sb-fasl::+smallvec-length+)
          do (unless (= n (sb-fasl::read-into-bigvec data stream start n))
               (error "Short read in space ~D at byte ~D" id start)))
    (sb-fasl::make-gspace
     (ecase id (#.static-core-space-id :static) (#.dynamic-core-space-id :dynamic)
               (#.read-only-core-space-id :read-only))
     id (core-space-address entry) :free-word-index (core-space-words entry) :data data)))

(defun read-core-spaces (stream image)
  (let ((directory (core-image-spaces image)))
    (loop for (a . rest) on directory do
      (dolist (b rest)
        (dolist (key (list #'core-space-address #'core-space-offset))
          (let ((x (funcall key a)) (y (funcall key b)))
            (when (and (< x (+ y (core-space-bytes b)))
                       (< y (+ x (core-space-bytes a)))
                       (plusp (core-space-bytes a)) (plusp (core-space-bytes b)))
              (error "Overlapping core spaces ~D and ~D" (core-space-id a) (core-space-id b)))))))
    (mapcar (lambda (entry) (read-core-space stream entry)) directory)))

(defun core-sap (spaces address)
  (dolist (space spaces (error "Unmapped core address ~X" address))
    (let ((start (sb-fasl::gspace-byte-address space)))
      (when (<= start address
                (+ start (* (1- (sb-fasl::gspace-free-word-index space)) n-word-bytes)))
        (return (sb-fasl::make-model-sap address space))))))
