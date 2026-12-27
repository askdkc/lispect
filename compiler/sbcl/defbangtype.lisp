; SBCL src/code/defbangtype.lisp and early-globaldb.lisp SFUNCTION.
; CMUCL, Carnegie Mellon University, public domain. See COPYING, CREDITS.
(defun bt-form ((cl (fn (str) node)) (xc node) (delayed node) (args node)
                (host bool) (collecting bool)) node
  (let* ((local (dl-pair (funcall cl "deftype") args)) (target (dl-pair xc args))
         (queue (if collecting (dl-pair (funcall cl "push")
                              (ci-two (ci-two (funcall cl "quote") target) delayed)) target)))
    (dl-pair (funcall cl "progn") (if host (ci-two local queue) (ci-one local)))))
(defun bt-values-type ((s node) (cl (fn (str) node)) (ty node)) node
  (let ((optional (funcall cl "&optional")) (values-sym (funcall cl "values")))
    (cond ((= (ci-key ty) "*") ty)
          ((/= (ci-key (ci-car ty)) "values") (dl-pair values-sym (ci-two ty optional)))
          (else
            (let* ((types (ci-pack s (ci-cdr ty)))
                   (marked (fold (i 0 (size types)) (yes false)
                             (or yes (ci-has " &optional &rest &key &aux &allow-other-keys &whole &body &environment " (ci-key (at types i)))))))
              (if marked ty (dl-pair values-sym (dl-suffix (add types optional) 0))))))))
