; Cold host and target expansion share the same macro entry points.
(defun hc-install ((s node)) unit
  (pe-macros s "sb-int" "cold-macro" "!begin-collecting-cold-init-forms !cold-init-forms
      !defun-from-collected-cold-init-forms !set-load-form-method")
  (cf-register s "saving-slots" "make-load-form-saving-slots sb-xc::make-load-form-saving-slots")
  (ci-put (at s 12) "sb-kernel::*!cold-init-forms*" (ci-yes))
  (ci-global s "sb-pcl::*!deferred-methods*" (ci-nil)) (progn0))
(defun hc-load-method ((s node) (args node) (host bool)) node
  (let* ((class (ci-arg args 0)) (users (ci-pack s (ci-arg args 1))) (method (ci-arg args 2))
         (mask (hc-targets s users)) (custom (and (not (ci-null method)) (/= (ci-kw method) "ignore-it")))
         (cl (lambda ((name str)) node (ci-cl-symbol s name)))
         (obj (ci-gen s "obj")) (env (ci-gen s "env")) (key (ci-keyword s "environment"))
         (forms (node "methods")))
    (cond ((or (< (size args) 2) (> (size args) 3) (not (dl-kind class "symbolp"))
               (and custom (/= (logand mask 1) 0))) (ci-bad s "!set-load-form-method"))
          (else
            (when (and host (/= (logand mask 1) 0))
              (push! forms (hc-method cl (funcall cl "make-load-form") (funcall cl "make-load-form-saving-slots")
                                     class obj env key method)))
            (when (/= (logand mask (if host 2 4)) 0)
              (let ((pkg (ci-package s (if host "sb-xc" "common-lisp"))))
                (push! forms (hc-method cl (ci-intern pkg "make-load-form") (ci-intern pkg "make-load-form-saving-slots")
                                       class obj env key method))))
            (dl-pair (funcall cl "progn") (dl-suffix forms 0))))))
(defun hc-expand ((s node) (op str) (form node)) node
  (let* ((features (ci-pack s (ci-var s "*features*"))) (target (ss-feature? features "sb-xc"))
         (args (ci-pack s (ci-cdr form))) (cl (lambda ((name str)) node (ci-cl-symbol s name)))
         (var (ci-intern (ci-package s "sb-kernel") "*!cold-init-forms*"))
         (compile-key (ci-keyword s "compile-toplevel")) (situations (ci-two compile-key (ci-keyword s "execute"))))
    (cond ((= op "!set-load-form-method") (hc-load-method s args (ss-feature? features "sb-xc-host")))
          ((= op "!cold-init-forms") (hc-collect cl compile-key var args target))
          ((= op "!begin-collecting-cold-init-forms")
           (cond ((/= (size args) 0) (ci-bad s op)) (target (hc-begin cl situations var)) (else (ci-nil))))
          ((/= (size args) 1) (ci-bad s op))
          ((not target) (ci-nil))
          (else
            (let ((stack (ci-var s (ci-key var))))
              (if (ci-pair stack) (hc-defun cl situations var (at args 0) (ci-pack s stack))
                (ci-error s "error" "cold init has no collected forms")))))))
