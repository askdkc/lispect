; SBCL 2.6.11 src/code/cold-init-helper-macros.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun hc-begin ((cl (fn (str) node)) (situations node) (var node)) node
  (let* ((bound (ci-two (funcall cl "boundp") (ci-two (funcall cl "quote") var)))
         (warn (ci-two (funcall cl "warn") (dl-text "discarding old *!COLD-INIT-FORMS* value")))
         (guard (dl-pair (funcall cl "when") (ci-two bound warn)))
         (clear (dl-pair (funcall cl "setq") (ci-two var (ci-nil)))))
    (dl-pair (funcall cl "eval-when") (dl-pair situations (ci-two guard clear)))))
(defun hc-collect ((cl (fn (str) node)) (compile-key node) (var node) (forms node) (target bool)) node
  (if (not target) (dl-pair (funcall cl "progn") (dl-suffix forms 0))
    (let ((body (node "forms")))
      (each forms (lambda ((form node)) unit
        (let ((q (ci-two (funcall cl "quote") form)))
          (push! body (dl-pair (funcall cl "push") (ci-two q var))))))
      (dl-pair (funcall cl "eval-when") (dl-pair (ci-one compile-key) (dl-suffix body 0))))))
(defun hc-defun ((cl (fn (str) node)) (situations node) (var node) (name node) (stack node)) node
  (let* ((end (ci-one (ci-one (funcall cl "values"))))
         (body (fold (i 0 (size stack)) (tail end) (dl-pair (at stack i) tail)))
         (definition (dl-pair (funcall cl "defun") (dl-pair name (dl-pair (ci-nil) body))))
         (remove (ci-two (funcall cl "makunbound") (ci-two (funcall cl "quote") var)))
         (clear (dl-pair (funcall cl "eval-when") (ci-two situations remove))))
    (dl-pair (funcall cl "progn") (ci-two definition clear))))
(defun hc-method ((cl (fn (str) node)) (name node) (save node) (class node)
                  (obj node) (env node) (key node) (method node)) node
  (let* ((params (dl-pair (ci-two obj class) (ci-two (funcall cl "&optional") env)))
         (call (cond ((ci-null method) (dl-pair save (dl-pair obj (ci-two key env))))
                     ((= (ci-kw method) "ignore-it") (dl-pair (funcall cl "values") (ci-two (ci-nil) (ci-nil))))
                     (else (dl-pair (funcall cl "funcall") (dl-pair method (ci-two obj env)))))))
    (dl-pair (funcall cl "defmethod") (dl-pair name (ci-two params call)))))
(defun hc-targets ((s node) (users node)) i64
  (let ((mask (fold (i 0 (size users)) (v 0)
                (let ((k (ci-kw (at users i))))
                  (cond ((= k "host") (logior v 1)) ((= k "xc") (logior v 2))
                        ((= k "target") (logior v 4)) (else (logior v 8)))))))
    (if (or (= mask 0) (> mask 7)) (progn (ci-bad s "invalid !set-load-form-method targets") 0) mask)))
