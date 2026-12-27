; SBCL src/compiler/meta-vmdef.lisp PARSE-VOP-OPERAND-TYPES and
; src/compiler/vmdef.lisp TEMPLATE-TYPE-SPECIFIER. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun vp-alias ((aliases node) (name node)) node
  (fold (i 0 (size aliases)) (v (missing))
    (let ((pair (at aliases i)))
      (if (and (not (found v)) (se-eq name (ci-car pair))) (ci-cdr pair) v))))
(defun vp-or-type ((s node) (aliases node) (spec node) (depth i64)) node
  (let ((items (ci-pack s (ci-cdr spec))) (all (node "types")))
    (each items (lambda ((name node)) unit
      (when (ci-ok s)
        (if (not (dl-kind name "symbolp")) (progn (ci-bad s "invalid primitive type name") (progn0))
          (let ((alias (vp-alias aliases name)))
            (if (not (found alias)) (push! all name)
              (let ((other (vp-parse-type s aliases alias false (+ depth 1))))
                (if (/= (ci-kw (ci-car other)) "or") (progn (ci-bad s "expected :or primitive alias") (progn0))
                  (each (ci-pack s (ci-cdr other)) (lambda ((x node)) unit (push! all x)))))))))))
    ; REMOVE-DUPLICATES keeps the final occurrence by default.
    (let ((unique (fold (i 0 (size all)) (tail (ci-nil))
                    (let ((x (at all (- (- (size all) 1) i))))
                      (if (vp-member? tail x) tail (dl-pair x tail))))))
      (dl-pair (ci-car spec) unique))))
(defun vp-parse-type ((s node) (aliases node) (spec node) (arg bool) (depth i64)) node
  (cond ((> depth (+ 1 (size aliases))) (ci-bad s "circular primitive alias"))
        ((= (ci-key spec) "*") spec)
        ((dl-kind spec "symbolp")
         (let ((alias (vp-alias aliases spec)))
           (if (found alias) (vp-parse-type s aliases alias arg (+ depth 1))
             (ci-two (ci-keyword s "or") spec))))
        ((= (ci-kw (ci-car spec)) "or") (vp-or-type s aliases spec depth))
        ((and arg (= (ci-kw (ci-car spec)) "constant")
              (ci-pair (ci-cdr spec)) (ci-null (ci-cdr (ci-cdr spec)))) spec)
        (else (ci-bad s "invalid VOP operand type"))))
(defun vp-parse-types ((s node) (aliases node) (specs node) (arg bool)) node
  (let ((out (node "types")))
    (each specs (lambda ((spec node)) unit
      (when (ci-ok s) (push! out (vp-parse-type s aliases spec arg 0)))))
    (dl-suffix out 0)))
(defun vp-conditional? ((types node)) bool (= (ci-kw (sd-first types)) "conditional"))
(defun vp-restriction ((s node) (cl (fn (str) node)) (constant node) (spec node)) node
  (cond ((= (ci-key spec) "*") (node "t"))
        ((= (ci-kw (ci-car spec)) "constant") (ci-two constant (ci-cdr spec)))
        ((= (ci-kw (ci-car spec)) "or")
         (let ((types (ci-pack s (ci-cdr spec))) (out (node "types")))
           (each types (lambda ((type node)) unit
             (if (and (= (tag type) "struct") (= (get type 0) "sb-c::primitive-type") (= (size type) 4))
               (push! out (at type 3)) (progn (ci-type-error s "primitive type") (progn0)))))
           (dl-pair (funcall cl "or") (dl-suffix out 0))))
        (else (ci-bad s "invalid template type"))))
(defun vp-restrictions ((s node) (cl (fn (str) node)) (constant node) (specs node) (more node)) node
  (let ((out (node "types")))
    (each (ci-pack s specs) (lambda ((spec node)) unit (push! out (vp-restriction s cl constant spec))))
    (unless (ci-null more)
      (push! out (funcall cl "&rest")) (push! out (vp-restriction s cl constant more)))
    out))
(defun vp-function-type ((s node) (cl (fn (str) node)) (constant node) (args node) (more-args node)
                         (results node) (more-results node)) node
  (let* ((params (vp-restrictions s cl constant args more-args))
         (vals (if (vp-conditional? results) (one "types" (funcall cl "boolean"))
                 (vp-restrictions s cl constant results more-results))))
    (when (ci-null more-results) (push! vals (funcall cl "&optional")))
    (dl-pair (funcall cl "function") (ci-two (dl-suffix params 0)
      (dl-pair (funcall cl "values") (dl-suffix vals 0))))))
