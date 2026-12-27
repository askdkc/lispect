; SBCL 2.6.11 src/compiler/generic/vm-ir2tran.lisp and src/code/type-class.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun vv-header-inits ((slots node) (storage node) (n node) (dimensions node)) node
  (let ((out (node "args")))
    (fold (i 0 (- (size slots) 1)) (k 0)
      (let ((name (get (at slots i) 0)))
        (push! out (cond ((= name "data") storage)
                         ((ci-has " fill-pointer elements " name) n)
                         ((= name "displacement") (iv-num 0))
                         ((ci-has " displaced-p displaced-from " name) (ci-nil))
                         (else (error "unknown array header slot") (ci-nil))))) k)
    (fold (i 0 (size out)) (tail dimensions) (dl-pair (at out (- (- (size out) 1) i)) tail))))
(defun vv-zero? ((value node) (charp bool) (stack bool)) bool
  (and (not stack) (found value)
       (if charp (and (= (tag value) "char") (= (tag (dl-char-code value)) "0")) (= (tag value) "0"))))
(defun vv-template-name ((dx bool) (system bool)) str
  (cond (dx "allocate-vector-on-stack") (system "sys-allocate-vector-on-heap") (else "allocate-vector-on-heap")))
(defun vv-stack? ((name str) (count i64) (first node)) bool
  (cond ((= name "list") (> count 0)) ((= name "list*") (> count 1))
        ((= name "allocate-vector") (ci-has " 137 201 " (tag first)))
        ((= name "%make-structure-instance") (and (found first) (/= (ci-key first) "*")))
        (else (ci-has " %make-instance %make-funcallable-instance make-array-header* %listify-rest-args %make-complex unaligned-dx-cons " name))))
(defun vv-overflow? ((safety i64) (bounds node)) bool
  (and (/= safety 0)
       (not (and (found bounds) (bn-count? (at bounds 0) 8190) (bn-count? (at bounds 1) 8190)))))
(defun vv-elidable? ((writer str) (value node)) bool
  (cond ((= writer "allocate-vector-on-heap")
         (or (= (tag value) "0") (ci-has " safe-default unsafe-default " (ci-kw value))))
        ((ci-has " allocate-vector-on-stack allocate-vector-on-stack+msan-unpoison " writer)
         (= (ci-kw value) "unsafe-default"))
        (else false)))
(defun vv-specialized ((entries node) (ctype node)) node
  (fold (i 0 (size entries)) (v (ci-nil))
    (let ((item (at entries i)))
      (if (and (not (ci-null ctype)) (same-node? ctype (at item 2))) item v))))
(defun vv-element ((s node) (type node)) node
  (let ((name (ci-key (sd-first type))))
    (cond ((and (ir-kind? type "sb-kernel::array-type") (= (size type) 6))
           (vv-specialized (ci-var s "sb-vm::*specialized-array-element-type-properties*") (sd-value type 5)))
          ((= name "simple-vector") (saetp-find s (ci-yes)))
          ((= name "simple-bit-vector") (saetp-find s (ci-cl-symbol s "bit")))
          ((= name "simple-base-string") (saetp-find s (ci-cl-symbol s "base-char")))
          ((= name "sb-kernel::simple-character-string") (saetp-find s (ci-cl-symbol s "character")))
          ((ci-has " simple-array array vector " name) (saetp-find s (ci-first type 1)))
          (else (ci-nil)))))
