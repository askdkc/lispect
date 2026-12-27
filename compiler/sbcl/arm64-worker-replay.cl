; Resume only a contiguous prefix from the same loaded XC parent and
; target configuration. Each record describes a joined worker's final
; object. The caller verifies digests before submitting the retry.
; SBCL src/cold/compile-cold-sbcl.lisp MAKE-HOST-2 and COMPILE-FOR-EFFECT-ONLY.
; See compiler/sbcl/COPYING and CREDITS.
(in-package "SB-COLD")
(defun lispect-check-joined-object (row entry)
  (destructuring-bind (source object size) row
    (assert (string= source (stem-source-path (car entry))))
    (assert (string= object (stem-object-path (car entry) (cdr entry) :target-compile)))
    (with-open-file (s object :element-type '(unsigned-byte 8))
      (assert (and (plusp size) (= size (file-length s)))))))

(defun lispect-replay-joined-prefix (records)
  (let ((pending (get-stems-and-flags 2)) (done 0))
    (dolist (record records)
      (loop while (and pending (member :not-target (cdar pending))) do (pop pending))
      (assert pending)
      (let ((entry (pop pending)))
        (lispect-check-joined-object record entry)
        (let ((*compile-for-effect-only* t))
          (target-compile-stem (car entry) (cdr entry)))
        (format *error-output* "~&XC-REPLAYED ~D ~S~%" (incf done) (second record))))
    (cons 2 pending)))
