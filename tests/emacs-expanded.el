;;; emacs-expanded.el --- Check lexical identity after macro expansion -*- lexical-binding: t; -*-
;; Exercise advice before cl-lib has had a chance to load gv.
(require 'ert)
(require 'edebug)
(require 'cl-lib)
(load (expand-file-name "../emacs/library-forms.el" (file-name-directory load-file-name)) nil t t)

;; The helper belongs to files-x.el, which has not yet loaded. Its
;; defsubst body must run without installing any global definition.
(let ((helper 'connection-local-criteria-for-default-directory)
      (process-environment '("BLAH=blah" "BLAH2=blah2"))
      (command-line-max-length 35)
      (system-type 'gnu/linux))
  (cl-assert (not (fboundp helper)))
  (cl-assert (subr-native-elisp-p (symbol-function 'multiple-command-partition-arguments)))
  (cl-assert (equal (multiple-command-partition-arguments "cmd" '("foo" "bar" "bazzzzzz"))
                    '(("foo" "bar") ("bazzzzzz"))))
  (cl-assert (not (fboundp helper))))

(let* ((a (make-symbol "tail")) (b (make-symbol "tail"))
       (body `((let ((,a 4) (,b 7))
                 (let ((,a ,b) (,b ,a))
                   (let* ((,a (1+ ,a)) (,b (+ ,a ,b)))
                     (list ,a ,b tail lispect--generated-0))))))
       (params '(tail lispect--generated-0))
       (normalized (lispect-normalize-body body params nil)))
  ;; A source-level use of the private prefix disables renaming.
  (cl-assert (equal normalized body))
  (let* ((plain (cl-subst 'user-local 'lispect--generated-0 body))
         (form (lispect-normalize-body plain params nil))
         (env '((tail . 27) (user-local . 19) (lispect--generated-0 . 91))))
    (cl-assert (not (eq plain form)))
    (cl-assert (equal (eval (car plain) env) '(8 12 27 19)))
    (cl-assert (equal (eval (car (read (prin1-to-string form))) env) '(8 12 27 19)))
    (cl-assert (lispect-expr-p (car form) nil)))
  ;; Quoted symbols must not become references to temporary variables.
  (cl-assert (not (lispect-expr-p (car (lispect-normalize-body
                                        `((let ((,a 1)) ',a)) nil nil)) nil))))
(princ "Macro temporary identity, parallel binding and quoted symbol checks passed\n")
