; SBCL 2.6.11 src/code/specializable-array.lisp.
; Derived from CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. Host array identity and target specialization
; remain separate, even if Lispect can use the specialized layout itself.
(defun xa-kind ((spec node)) str
  (let ((kind (ca-raw-element-kind spec)) (name (ci-name spec)))
    (cond ((= name "base-char") "base-char")
          ((or (= name "character") (= name "bit") (= name "fixnum") (= name "t")
               (= name "single-float") (= name "double-float")) name)
          ((and (ci-pair spec) (ci-pair (ci-cdr spec)) (ci-null (ci-cdr (ci-cdr spec))))
           (let ((head (ci-key (ci-car spec))) (arg (ci-first spec 1)))
             (cond ((and (sa-byte-type? kind) (integer? (tag arg))
                         (= (sa-byte-width kind) (pos arg))
                         (or (= head "signed-byte") (= head "unsigned-byte"))) kind)
                   ((and (= head "complex") (sa-complex-kind? kind)
                         (ci-has " single-float double-float " (ci-key arg))) kind)
                   ((and (= head "unsigned-byte") (= (tag arg) "1")) "bit")
                   ((and (= head "signed-byte") (= (tag arg) "63")) "fixnum")
                   (else ""))))
          (else ""))))
(defun xa-widetag ((kind str)) i64
  (cond ((= kind "bit") 141) ((= kind "t") 137) ((= kind "base-char") 225)
        ((= kind "character") 229) (else (sa-data-tag kind))))
; UBN-ARRAY-FROM-OCTETS reads the most significant octet first. This
; deliberately differs from little-endian FASL instruction operands.
(defun xa-octets ((s node) (bytes0 node) (n i64)) node
  (if (or (<= n 0) (/= (rem (size bytes0) n) 0))
    (ci-error s "error" "incomplete array element")
    (let ((items (node "vector")))
      (fold (i 0 (/ (size bytes0) n)) (unused 0)
        (when (ci-ok s)
          (let ((v (fold (j 0 n) (value "0")
                   (let ((octet (at bytes0 (+ (* i n) j))))
                     (if (and (integer? (tag octet)) (>= (pos octet) 0) (< (pos octet) 256))
                       (dl-combine (tag octet) value 256)
                       (progn (ci-type-error s "expected octet") value))))))
            (when (ci-ok s) (push! items (node v))))) 0)
      (if (ci-ok s) items (ci-nil)))))
(defun xa-array-spec ((s node) (contents node)) node
  (if (not (and (ci-pair contents) (ci-pair (ci-cdr contents))))
    (ci-bad s "expected dimensions, type and initial contents")
    (add (two "array-spec" (ci-car contents) (ci-first contents 1)) (ci-cdr (ci-cdr contents)))))
; Rebuild the buckets so removed keys stop keeping host arrays alive.
; Keep the original table object and retained specialization pairs.
(defun xa-clear ((table node)) unit
  (let ((buckets (at table 0)) (count (iv-num 0)))
    (fold (i 0 (size buckets)) (k 0)
      (let ((out (node "")))
        (each (at buckets i) (lambda ((entry node)) unit
          (when (and (found (at entry 0)) (dl-truth (ci-cdr (at entry 0))))
            (push! out entry) (move count (+ 1 (pos count))))))
        (set-at! buckets i out)) 0)
    (set-at! table 1 count)))
