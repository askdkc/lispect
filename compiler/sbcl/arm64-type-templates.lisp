; SBCL 2.6.11 src/compiler/generic/type-vops.lisp, DEFINE-TYPE-VOP.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun tp64-home ((name str)) str
  (cond ((ci-has " < > characterp functionp listp complexp simple-string-p simple-vector-p simple-bit-vector-p stringp bit-vector-p vectorp arrayp numberp rationalp integerp floatp realp symbolp consp keywordp " name) "common-lisp")
        ((ci-has " unbound-marker-p single-float-p fixnump bignump ratiop double-float-p " name) "sb-int")
        ((ci-has " weak-pointer-p simd-pack-p " name) "sb-ext")
        ((= name "system-area-pointer-p") "sb-sys")
        ((ci-has " sign-extend-word-move sign-extend-fixnum-move touch-object op-not-type1-error op-not-type2-error type-check-error/c data-vector-set/simple-array-nil fixnump/s128 signed-byte-64-p/s128 unsigned-byte-64-p/s128 unsigned-byte-x-p >-integer-fixnum <-integer-fixnum >-fixnum-integer <-fixnum-integer <=-integer-fixnum >=-integer-fixnum <=-fixnum-integer >=-fixnum-integer load-instance-layout get-layout-id structure-typep* test-layout-id signed-byte-64-p-move-to-word unsigned-byte-64-p-move-to-word un/signed-byte-64-p-move-to-word fixnump/signed fixnump/unsigned load-other-pointer-widetag test-widetag signed-byte-64-p/unsigned " name) "sb-vm")
        (else "sb-kernel")))
(defun tp64-name ((s node) (name str)) node
  (let ((home (tp64-home name)))
    (cond ((begins name "sb-c::") (ci-intern (ci-package s "sb-c") (slice name 6 (bytes name))))
          ((= name "compute-old-nfp") (ci-export-name (ci-package s "sb-c") name))
          ((= name "alien-sap") (ci-export-name (ci-package s "sb-alien") name))
          ((begins name "sb-impl::") (ci-intern (ci-package s "sb-impl") (slice name 9 (bytes name))))
          ((= home "common-lisp") (ci-cl-symbol s name))
          ((= home "sb-vm") (ci-intern (ci-package s home) name))
          (else (ci-export-name (ci-package s home) name)))))
(defun tp64-default ((s node) (base node) (spec node)) unit
  (let* ((name (at spec 0)) (row (two "(" name (at spec 1))))
    (fold (i 2 (size base)) (k 0) (push! row (at base i)) k)
    (push! row (two "(" (node ":translate") name))
    (push! row (two "(" (node ":type-codes") (at spec 2)))
    (is64-template s row "type-generator")))
(defun tp64-properties ((s node) (predicates node)) unit
  (let* ((symbol (ci-cl-symbol s "symbolp")) (start (ci-two symbol (ci-one (iv-num 45))))
         (items (fold (i 0 (size predicates)) (props start)
                  (let* ((spec (at predicates i)) (codes (at spec 2)) (name (get spec 0)))
                    (if (and (tp64-other? codes) (found (ci-package s (tp64-home name))))
                      (dl-pair (tp64-name s name) (dl-pair (tp64-list (tp64-ranges codes)) props))
                      props)))))
    (sv-special s (ci-intern (ci-package s "sb-vm") "*other-pointer-type-vops*") items)))
(defun tp64-install ((s node) (system bool)) unit
  (let ((base (s64-type-base)) (overrides (node "names")) (predicates (s64-predicates)))
    (tp64-properties s predicates)
    (unless system
      (xm-private s "sb-vm" "conditional-move" "convert-conditional-move-p")
      (each (s64-generic-vops) (lambda ((row node)) unit
        (when (ci-ok s) (is64-template s row "generic-generator"))))
      (each (s64-conditional-moves) (lambda ((row node)) unit
        (when (ci-ok s) (is64-template s row "conditional-move-generator"))))
      (each (s64-type-vops) (lambda ((row node)) unit
        (put overrides (get row 0))
        (when (ci-ok s) (is64-template s row "type-generator")))))
    (each predicates (lambda ((spec node)) unit
      (let ((name (get spec 0)))
        (when (and (ci-ok s) (= system (= (tp64-home name) "sb-sys")) (not (found (lookup overrides name))))
          (tp64-default s base spec)))))))
