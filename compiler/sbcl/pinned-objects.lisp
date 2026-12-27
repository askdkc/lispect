; SBCL 2.6.11 src/compiler/generic/pinned-objects.lisp, precise ARM64.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun pn-let ((cl (fn (str) node)) (var node) (value node) (extent bool) (body node)) node
  (let ((decl (ci-two (funcall cl "declare") (ci-two (funcall cl "dynamic-extent") var))))
    (dl-pair (funcall cl "let") (dl-pair (ci-one (ci-two var value)) (if extent (dl-pair decl body) body)))))
(defun pn-objects ((cl (fn (str) node)) (pins node) (forms node) (body node)) node
  (let ((args (fold (i 0 (size forms)) (xs (ci-one pins))
                (dl-pair (at forms (- (- (size forms) 1) i)) xs))))
    (pn-let cl pins (dl-pair (funcall cl "list*") args) true body)))
(defun pn-iterator ((cl (fn (str) node)) (pins node) (name node) (cell node) (arg node) (body node)) node
  (let* ((quoted (funcall cl "quote"))
         (place (ci-two quoted cell)) (op (ci-two quoted (funcall cl "rplaca")))
         (expansion (dl-pair (funcall cl "list") (dl-pair op (ci-two place arg))))
         (macro0 (dl-pair name (ci-two (ci-one arg) expansion)))
         (inner (dl-pair (funcall cl "macrolet") (dl-pair (ci-one macro0) body))))
    (pn-let cl cell (dl-pair (funcall cl "cons") (ci-two (ci-nil) pins)) true
      (ci-one (pn-let cl pins cell false (ci-one inner))))))
(defun pn-code ((cl (fn (str) node)) (mask node) (body node)) node
  (pn-let cl mask (dl-pair (funcall cl "logior") (ci-two mask (iv-num 1))) false body))
