; SBCL src/code/specializable-array.lisp. Keep the target registry
; attached to this image so consecutive cross-host phases can prune it.
(defun xa-registry ((s node)) node (ci-var s "sb-kernel::*array-to-specialization*"))
(defun xa-install ((s node)) unit
  (let ((xc (ci-package s "sb-xc")) (kernel (ci-package s "sb-kernel")))
    (ci-global s "sb-kernel::*array-to-specialization*" (cf-hash-create s (node "args") "eq"))
    (ci-export-name xc "simple-vector")
    (each (read-all "make-array array-element-type") (lambda ((name node)) unit
      (ci-put (at s 18) (ci-key (ci-export-name xc (tag name))) (one "xc-array" name)) (progn0)))
    (ci-put (at s 18) (ci-key (ci-export-name kernel "%other-pointer-widetag"))
            (one "xc-array" (node "%other-pointer-widetag")))
    (each (read-all "target-specialized-array-p our-sharp-a-reader") (lambda ((name node)) unit
      (ci-put (at s 18) (ci-key (ci-intern kernel (tag name))) (one "xc-array" name)) (progn0)))
    (ci-put (at s 18) "sb-cold::clear-specialized-array-registry" (one "xc-array" (node "clear")))
    (ci-put (at s 18) "sb-impl::read-ub8-vector" (one "xc-array" (node "read-ub8-vector")))
    (ci-put (at s 18) "sb-impl::ubn-array-from-octets" (one "xc-array" (node "ubn-array-from-octets")))
    (progn0)))
(defun xa-lookup ((s node) (x node)) node
  (let ((h (xa-registry s)))
    (if (and (= (tag h) "hash") (cf-array? x)) (cf-hash-value s h x) (missing))))
(defun xa-element-type ((s node) (x node)) node
  (let ((entry (xa-lookup s x)))
    (cond ((found entry) (ci-car entry))
          ((sh-bit-vector? x) (ci-cl-symbol s "bit"))
          ((cf-string-object? x) (ci-cl-symbol s "base-char"))
          (else (ci-yes)))))
(defun xa-register ((s node) (array node) (kind str) (keep node)) node
  (when (and (ci-ok s) (/= kind "t"))
    (cf-hash-set s (xa-registry s) array (dl-pair (ca-element-form s kind) keep))
    (progn0))
  (if (ci-ok s) array (ci-nil)))
(defun xa-make ((s node) (dims node) (type node) (contents node) (init node) (keep node)) node
  (let ((kind (xa-kind type)))
    (if (= kind "") (ci-error s "error" "no matching specialized array element type")
      (let* ((args (add (two "args" dims (ci-keyword s "element-type")) (ca-element-form s kind)))
             (supplied (found contents)))
        (push! args (ci-keyword s (if supplied "initial-contents" "initial-element")))
        ; Unlike a rectangular integer vector, float and complex lanes
        ; cannot accept an integer zero. Preserve explicit initial-element
        ; validation, but construct the appropriate zero when omitted.
        (push! args (cond (supplied contents) ((found init) init)
                         ((sa-numeric-kind? kind) (sa-numeric-zero kind))
                         (else (iv-num 0))))
        (xa-register s (ca-make s "make-array" args) kind keep)))))
(defun xa-from-octets ((s node) (raw node) (type node) (stride node)) node
  (if (not (and (cf-type s raw (node "vector")) (sx-fixnum? stride) (> (pos stride) 0)))
    (ci-type-error s "ubn-array-from-octets")
    (let ((items (xa-octets s (cf-sequence s raw) (pos stride))))
      (if (ci-ok s) (xa-make s (iv-num (size items)) type items (iv-num 0) (ci-yes)) (ci-nil)))))
(defun xa-read-file ((s node) (path node)) node
  (let* ((kind "(unsigned-byte 8)") (type (ca-element-form s kind))
         (stream (sf-open s (add (two "args" path (ci-keyword s "element-type")) type))))
    (if (not (ci-ok s)) (ci-nil)
      (let ((octets (at stream 0)))
        (sf-close s stream false)
        (xa-register s (ca-convert s kind octets) kind (ci-yes))))))
(defun xa-sharp-a ((s node) (stream node) (rank node)) node
  (if (not (ci-null rank)) (ci-error s "reader-error" "unexpected cross array rank")
    (let* ((args (add (add (two "args" stream (ci-yes)) (ci-nil)) (ci-yes)))
           (contents (ct-io s "read" args stream (ci-yes)))
           (spec (xa-array-spec s contents)))
      (if (ci-ok s) (xa-make s (at spec 0) (at spec 1) (at spec 2) (iv-num 0) (ci-nil)) (ci-nil)))))
(defun xa-call ((s node) (op str) (args node) (x node) (y node) (z node)) node
  (cond ((= op "make-array")
         (if (sp-valid s args op 1 -1 "element-type initial-contents initial-element retain-specialization-for-after-xc-core")
           (xa-make s x (ci-opt args 1 "element-type" (ci-yes)) (ci-opt args 1 "initial-contents" (missing))
                    (ci-opt args 1 "initial-element" (missing))
                    (ci-opt args 1 "retain-specialization-for-after-xc-core" (ci-nil)))
           (ci-nil)))
        ((= op "clear") (if (= (size args) 0) (progn (xa-clear (xa-registry s)) (ci-nil)) (ci-bad s op)))
        ((= op "ubn-array-from-octets") (if (= (size args) 3) (xa-from-octets s x y z) (ci-bad s op)))
        ((= op "our-sharp-a-reader") (if (= (size args) 3) (xa-sharp-a s x z) (ci-bad s op)))
        ((/= (size args) 1) (ci-bad s op))
        ((= op "read-ub8-vector") (xa-read-file s x))
        ((= op "target-specialized-array-p") (dl-bool (found (xa-lookup s x))))
        ((= op "array-element-type")
         (if (cf-array? x) (xa-element-type s x) (ci-wrong s op x "array")))
        ((not (cf-array? x)) (iv-num (sb-kind-raw x)))
        (else (let ((spec (xa-lookup s x)))
                (iv-num (xa-widetag (if (found spec) (xa-kind (ci-car spec)) (cq-element x))))))))
