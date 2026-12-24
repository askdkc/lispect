; SBCL 2.6.11 src/code/defstruct.lisp STRUCTURE-CTOR-LAMBDA-PARTS.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Match slot names by spelling but preserve the actual symbol as the
; binding. A keyword alias belongs to the lambda list, not the slot name.
(defun sd-first ((arg node)) node (if (ci-pair arg) (ci-car arg) arg))
(defun sd-variable ((arg node) (mode str)) node
  (let ((first (sd-first arg)))
    (if (and (= mode "&key") (ci-pair first)) (ci-first first 1) first)))
(defun sd-defaults ((fields node)) node
  (let ((defaults (ci-table 31)))
    (each fields (lambda ((field node)) unit
      (ci-put defaults (ci-name (sd-first field)) (ci-first field 1)) (progn0)))
    defaults))
(defun sd-aux-names ((params node)) node
  (let ((aux (ci-table 7)) (seen (node "")))
    (each params (lambda ((arg node)) unit
      (cond ((= (ci-name arg) "&aux") (set-tag! seen "yes"))
            ((found seen) (ci-put aux (ci-name (sd-first arg)) arg) (progn0))
            (else (progn0)))))
    aux))
(defun sd-explicit-default? ((arg node)) bool
  (and (ci-pair arg) (ci-pair (ci-cdr arg))))
(defun sd-rewrite ((arg node) (var node) (defaults node) (aux node)) node
  (let ((init (ci-get defaults (ci-name var))))
    (if (or (sd-explicit-default? arg) (not (found init)) (ci-null init)
            (found (ci-get aux (ci-name var)))) arg
      (ci-two (sd-first arg) init))))
(defun sd-bind-param ((s node) (vars node) (var node)) unit
  (if (not (se-variable-name? var)) (progn (ci-bad s "invalid BOA parameter") (progn0))
    (progn (ci-put vars (ci-name var) var) (progn0))))
(defun sd-boa-param ((s node) (out node) (arg node) (mode str)
                     (vars node) (defaults node) (aux node)) unit
  (let ((var (sd-variable arg mode)))
    (sd-bind-param s vars var)
    (cond ((or (= mode "&optional") (= mode "&key"))
           (when (ci-pair (ci-cdr (ci-cdr arg)))
             (sd-bind-param s vars (ci-first arg 2)))
           (push! out (sd-rewrite arg var defaults aux)))
          ((= mode "&aux")
           (if (sd-explicit-default? arg) (push! out arg)
             (progn (ci-put vars (ci-name var) (node "skip-slot")) (progn0))))
          ((or (ci-pair arg) (= mode "after-rest")) (ci-bad s "invalid BOA lambda list") (progn0))
          (else (push! out arg)))))
(defun sd-boa-plan ((s node) (fields node) (params node)) node
  (let ((vars (ci-table 31)) (aux (sd-aux-names params)) (defaults (sd-defaults fields))
        (mode (node "required")) (out (node "params")))
    (each params (lambda ((arg node)) unit
      (when (ci-ok s)
        (let ((k (ci-name arg)))
          (cond ((and (not (ci-pair arg)) (begins k "&"))
                 (cond ((not (ci-has " &optional &rest &key &allow-other-keys &aux " k))
                        (ci-bad s "unknown BOA lambda-list keyword") (progn0))
                       ((= (tag mode) "&rest") (ci-bad s "missing BOA rest parameter") (progn0))
                       ((/= k "&allow-other-keys") (set-tag! mode k))
                       (else (progn0)))
                 (push! out arg))
                (else
                 (sd-boa-param s out arg (tag mode) vars defaults aux)
                 (when (= (tag mode) "&rest") (set-tag! mode "after-rest"))))))))
    (when (= (tag mode) "&rest") (ci-bad s "missing BOA rest parameter") (progn0))
    (two "ctor-plan" (dl-suffix out 0)
      (fold (i 0 (size fields)) (forms (node "forms"))
        (let* ((field (at fields i)) (v (ci-get vars (ci-name (sd-first field)))))
          (add forms (if (found v) v (ci-first field 1))))))))
