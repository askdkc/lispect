;;; library-forms.el --- Check expanded lexical expressions -*- lexical-binding: t; -*-

;; Use the bootstrap reader and macro expander's actual result.  Never
;; replay a library's top-level forms in a native overlay.
(defun lispect-name-p (s)
  (and (symbolp s) (eq s (intern-soft (symbol-name s)))
       (string-match-p "\\`[a-zA-Z_+*/<>=~%-][a-zA-Z0-9_+*/<>=~%:.-]*\\'" (symbol-name s))))

(defun lispect-binding-p (s env)
  ;; A dynamic binding flag in an ELN's static storage does not survive
  ;; pdump.  Only admit lexical variables without an enclosing binding.
  (and (lispect-name-p s) (not (memq s '(nil t)))
       (not (special-variable-p s)) (not (memq s env))))

(defun lispect-literal-p (x)
  (or (fixnump x) (lispect-name-p x) (keywordp x)
      (and (stringp x) (equal-including-properties x (substring-no-properties x))
           (or (multibyte-string-p x) (string-match-p "\\`[[:ascii:]]*\\'" x)))
      (and (consp x) (proper-list-p x) (seq-every-p #'lispect-literal-p x))))

(defun lispect-expr-p (x env)
  (let ((check (lambda (e) (lispect-expr-p e env))))
    (cond
     ((atom x) (lispect-literal-p x))
     ((not (proper-list-p x)) nil)
     ((memq (car x) '(quote function))
      (and (= 2 (length x)) (lispect-literal-p (cadr x))
           (or (eq (car x) 'quote) (symbolp (cadr x)))))
     ((memq (car x) '(let let*))
      (and (proper-list-p (cadr x))
           (seq-every-p
            (lambda (b)
              (if (symbolp b) (lispect-binding-p b env)
                (and (proper-list-p b) (<= 1 (length b) 2)
                     (lispect-binding-p (car b) env) (funcall check (cadr b)))))
            (cadr x))
           (seq-every-p check (cddr x))))
     ((eq (car x) 'cond)
      (seq-every-p (lambda (branch)
                     (and (consp branch) (proper-list-p branch)
                          (seq-every-p check branch))) (cdr x)))
     ((or (memq (car x) '(if and or progn prog1))
          (and (lispect-name-p (car x))
               (fboundp (car x)) (not (macrop (car x)))
               (not (special-form-p (car x)))
               (not (autoloadp (symbol-function (car x))))))
      (seq-every-p check (cdr x))))))
