;;; emacs-expanded.el --- Check lexical identity after macro expansion -*- lexical-binding: t; -*-
;; Exercise advice before cl-lib has had a chance to load gv.
(require 'ert)
(require 'edebug)
(require 'cl-lib)
(load (if (equal (car command-line-args-left) "--forms")
          (progn (pop command-line-args-left) (pop command-line-args-left))
        (expand-file-name "../emacs/library-forms.el" (file-name-directory load-file-name)))
      nil t t)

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

;; Reused spelling is not identity. Nested lambdas must not capture the
;; other argument, and quoted uninterned symbols cannot be serialized.
(let* ((x (make-symbol "arg")) (y (make-symbol "arg")) (z (make-symbol "arg"))
       (fn (lispect-normalize-function
            (list x '&rest y) `((function (lambda (,z) (list ,x ,y ,z arg)))) nil))
       (restored (read (prin1-to-string fn)))
       (closure (eval (cons 'lambda restored) '((arg . external)))))
  (cl-assert (not (eq (caar fn) (nth 2 (car fn)))))
  (cl-assert (equal (funcall (funcall closure 1 2 3) 4) '(1 (2 3) 4 external)))
  (cl-assert (not (lispect-expr-p `(quote ,x) nil)))
  (cl-assert (not (lispect-expr-p `(quote (foo ,x)) nil)))
  (cl-assert (lispect-expr-p '(quote (&optional 7bit | ^ $2)) nil))
  (cl-assert (not (lispect-quoted-symbol-p (intern "1")))))

;; A local defvar must not make an unrelated parameter special throughout
;; the function. Record only the individual bindings in the declaration scope.
(let* ((lispect--converted t)
       (lispect--specials nil)
       (original '((internal--with-suppressed-warnings '((lexical key))
                     (progn (defvar key) (let* ((key key)) key)))))
       (other '((internal--with-suppressed-warnings '((lexical key))
                  (progn (defvar key) (let* ((value key)) value))))))
  (cl-assert (equal (lispect-normalize-body original '(key) nil)
                    '((progn (progn (quote key) (let* ((key key :lispect-dynamic)) key))))))
  (cl-assert (null lispect--specials))
  (cl-assert (equal (lispect-normalize-body other '(key) nil)
                    '((progn (progn (quote key) (let* ((value key)) value))))))
  (cl-assert (equal (lispect-normalize-body
                     '((macroexp--funcall-if-compiled '(error "not run"))) nil nil)
                    '(nil))))

(let ((lispect--converted t) (s (copy-sequence "abc")))
  (put-text-property 0 1 'face 'bold s)
  (cl-assert (lispect-literal-p s))
  (put-text-property 1 2 'opaque (current-buffer) s)
  (cl-assert (not (lispect-literal-p s)))
  (put-text-property 1 2 'opaque s s)
  (cl-assert (not (lispect-literal-p s))))

;; Recognize the entire closed predicate, including both branch targets.
(require 'bytecomp)
(let* ((code (unibyte-string byte-dup byte-integerp byte-goto-if-nil-else-pop 14 0
                             byte-dup byte-constant byte-geq byte-goto-if-nil-else-pop 14 0
                             byte-dup (1+ byte-constant) byte-leq byte-return))
       (pred (make-byte-code 257 code [-4 9] 3))
       (other (copy-sequence code)))
  (cl-assert (equal (lispect--unary-predicate pred)
                    '(internal-make-closure (x) nil nil
                       (and (integerp x) (>= x -4) (<= x 9)))))
  (aset other 9 8)
  (cl-assert (not (lispect--unary-predicate (make-byte-code 257 other [-4 9] 3))))
  (cl-assert (not (lispect--unary-predicate (make-byte-code 257 code [nil 9] 3))))
  (let ((limit 10))
    (cl-assert (not (lispect--unary-predicate (lambda (x) (ignore x) (< x limit)))))))
