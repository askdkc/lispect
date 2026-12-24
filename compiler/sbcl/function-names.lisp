; SBCL 2.6.11 src/code/function-names.lisp, CMUCL public domain.
; See COPYING and CREDITS. The built-in SETF and CAS syntaxes share
; their checker. A successful check also returns the implicit block name.
(defun se-writer-head? ((sym node)) bool
  (and (dl-kind sym "symbolp") (or (= (ci-key sym) "setf") (= (ci-key sym) "sb-ext::cas"))))
(defun se-simple-writer? ((name node)) bool
  (and (ci-pair name) (se-writer-head? (ci-car name)) (ci-pair (ci-cdr name))
       (ci-null (ci-cdr (ci-cdr name))) (dl-kind (ci-first name 1) "symbolp")))
(defun se-name-result ((sym node)) node (two "values" (node "t") sym))
(defun se-check-name ((name node) (custom (fn (node) node))) node
  (cond ((dl-kind name "symbolp") (se-name-result name))
        ((not (and (ci-pair name) (dl-kind (ci-car name) "symbolp"))) (ci-nil))
        ((se-writer-head? (ci-car name))
         (let ((tail (ci-cdr name)) (inner (ci-first name 1)))
           (cond ((not (and (ci-pair tail) (ci-null (ci-cdr tail)))) (ci-nil))
                 ((dl-kind inner "symbolp") (se-name-result inner))
                 ((and (ci-pair inner) (not (se-writer-head? (ci-car inner)))
                       (dl-kind (ci-car inner) "symbolp"))
                  (funcall custom inner))
                 (else (ci-nil)))))
        (else (funcall custom name))))
(defun se-variable-name? ((x node)) bool
  (and (dl-kind x "symbolp") (not (ci-keyword? x)) (not (ci-null x))))
(defun se-special-spelling? ((name str)) bool
  (and (> (bytes name) 2) (= (byte-at name 0) 42) (= (byte-at name (- (bytes name) 1)) 42)))
; DEFINE-FUNCTION-NAME-SYNTAX expands to a named compiled checker and
; a registration. Construct the checker only once, at definition time.
(defun se-syntax-form ((cl (fn (str) node)) (register node) (checker node)
                       (symbol node) (vars node) (body node)) node
  (let ((definition (dl-pair (funcall cl "defun") (dl-pair checker (dl-pair vars body))))
        (install (dl-pair register (ci-two (ci-two (funcall cl "quote") symbol)
                                          (ci-two (funcall cl "function") checker)))))
    (dl-pair (funcall cl "progn") (ci-two definition install))))
