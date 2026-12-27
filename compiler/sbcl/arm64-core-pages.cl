; SBCL 2.6.11 src/runtime/coreparse.c gc_load_corefile_ptes through
; generation accounting, src/runtime/{core,gencgc-impl}.h. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Darwin ARM64 GENCGC. Preserve the runtime flags and byte offset,
; independent of the Genesis page's keyword and word-index representation.
(in-package "SB-FASL")
(defstruct lispect-core-page type words-used scan-offset generation)

(defun lispect-decode-core-pte (buffer offset page-index)
  (let* ((sso (bvref-64 buffer offset))
         (usage (bvref-16 buffer (+ offset sb-vm:n-word-bytes)))
         (flags (logior (logand sso 7) (if (oddp usage) 16 0)))
         (words (logandc2 usage 1))
         (distance (logandc2 sso 7)))
    (unless (zerop flags)
      (unless (and (member (logand flags 7) '(1 2 3 4 5 7))
                   (plusp words)
                   (<= (* words sb-vm:n-word-bytes) sb-vm:gencgc-page-bytes)
                   (<= distance (* page-index sb-vm:gencgc-page-bytes)))
        (error "Invalid core page ~D, sso=~X words=~X" page-index sso usage))
      (make-lispect-core-page :type flags :words-used words :scan-offset distance
                             :generation sb-vm:+pseudo-static-generation+))))

(defun lispect-read-core-ptes (stream offset count bytes next-free-page)
  (let* ((stride (+ sb-vm:n-word-bytes 2))
         (limit (floor 8192 stride)))
    (unless (and (= sb-vm:n-word-bytes 8) (zerop bitmap-bytes-per-page)
                 (= count next-free-page) (not (minusp count))
                 (= (round-up (* count stride) sb-vm:n-word-bytes) bytes)
                 (<= 0 offset (+ offset bytes) (file-length stream))
                 (file-position stream offset))
      (error "Invalid core page table at ~D" offset))
    (let ((pages (make-array count :initial-element nil))
          (buffer (make-bigvec 8192)) (allocated 0))
      (loop for first from 0 below count by limit
            for n = (min limit (- count first))
            for size = (* n stride)
            do (unless (= (read-into-bigvec buffer stream 0 size) size)
                 (error "Short core page table at page ~D" first))
               (dotimes (i n)
                 (let* ((index (+ first i))
                        (record (lispect-decode-core-pte buffer (* i stride) index)))
                   (when record
                     (setf (aref pages index) record)
                     (incf allocated (* sb-vm:n-word-bytes
                                        (lispect-core-page-words-used record)))))))
      (assert (<= allocated (* count sb-vm:gencgc-page-bytes)))
      (values pages allocated))))
