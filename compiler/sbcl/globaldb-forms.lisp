; SBCL src/compiler/{early-globaldb,globaldb}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; Expand DEFINE-INFO-TYPE into a host reservation and a cold initializer.
; The reservation is compile-time only. The validator and default are
; evaluated when the definition runs, never while parsing the macro.
(defun gd-checker-form ((cl (fn (str) node)) (type node) (var node)) node
  (if (= (tag type) "t") (ci-two (funcall cl "function") (funcall cl "identity"))
    (let* ((check (dl-pair (funcall cl "check-type") (ci-two var type)))
           (lambda-form (dl-pair (funcall cl "lambda") (dl-pair (ci-one var) (ci-two check var)))))
      (ci-two (funcall cl "function") lambda-form))))
(defun gd-definition-form ((cl (fn (str) node)) (internal (fn (str) node)) (impl (fn (str) node))
                           (host bool) (compile-key node) (id node) (category node) (kind node)
                           (type node) (check node) (validate node) (default node)) node
  (let* ((quote0 (funcall cl "quote")) (quoted (ci-two quote0 type))
         (args (add (add (add (two "args" id category) kind) quoted) check))
         (call (dl-pair (funcall impl "!%define-info-type") (dl-suffix (add (add args validate) default) 0)))
         (init (ci-two (funcall internal "!cold-init-forms") call)))
    (if (not host) init
      (let* ((place (dl-pair (funcall cl "aref") (ci-two (funcall impl "*info-types*") id)))
             (pair (dl-pair (funcall cl "cons") (ci-two category kind)))
             (reserve (dl-pair (funcall cl "setf") (ci-two place pair)))
             (when0 (dl-pair (funcall cl "eval-when") (ci-two (ci-one compile-key) reserve))))
        (dl-pair (funcall cl "progn") (ci-two when0 init))))))
(defun gd-delayed-update ((cl (fn (str) node)) (impl (fn (str) node)) (id node)
                          (name node) (value node) (initialize bool)) node
  (if initialize
    (let ((thunk (dl-pair (funcall cl "lambda") (ci-two (ci-nil) value))))
      (dl-pair (funcall impl "%get-info-value-initializing") (dl-pair id (ci-two name thunk))))
    (dl-pair (funcall impl "%atomic-set-info-value") (dl-pair name (ci-two id value)))))
