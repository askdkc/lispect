;;; library-forms.el --- Check expanded lexical expressions -*- lexical-binding: t; -*-

;; Use the bootstrap reader and macro expander's actual result.  Never
;; replay a library's top-level forms in a native overlay.
(defun lispect-name-p (s)
  (and (symbolp s) (eq s (intern-soft (symbol-name s)))
       (string-match-p "\\`[a-zA-Z_+*/<>=~%-][a-zA-Z0-9_+*/<>=~%:.-]*\\'" (symbol-name s))))

(defun lispect-binding-p (s env)
  ;; Parameters must still be lexical. Dynamic lets carry an explicit
  ;; declaration so their kind survives dump relocation.
  (and (lispect-name-p s) (not (memq s '(nil t)))
       (not (special-variable-p s)) (not (memq s env))))

(defvar lispect--specials nil)
(defvar lispect--functions nil)

(defun lispect-local-p (s env)
  (when (and (lispect-name-p s) (not (memq s '(nil t))))
    (when (and (or (special-variable-p s) (memq s env)) (not (memq s lispect--specials)))
      (push s lispect--specials))
    t))

(defun lispect-with-specials (body)
  (if lispect--specials
      (cons (list 'declare (cons 'lispect-special (reverse lispect--specials))) body)
    body))

(defun lispect-literal-p (x)
  (or (fixnump x) (lispect-name-p x) (keywordp x)
      (and (stringp x) (equal-including-properties x (substring-no-properties x))
           (or (multibyte-string-p x) (string-match-p "\\`[[:ascii:]]*\\'" x)))
      (and (consp x) (proper-list-p x) (seq-every-p #'lispect-literal-p x))))

(defun lispect-arguments-p (args env)
  ;; The compiler uses the MANY calling convention for rest arguments.
  ;; Fixed-arity native subrs have at most eight positional arguments.
  (and (proper-list-p args)
       (let ((rest (memq '&rest args)))
         (and (if rest (= (length rest) 2)
                (<= (- (length args) (if (memq '&optional args) 1 0)) 8))
              (seq-every-p (lambda (s) (or (memq s '(&optional &rest))
                                           (lispect-binding-p s env))) args)))))

(defun lispect-signature (fn)
  ;; Preserve the command modes as well as the interactive prompt. An
  ;; evaluated spec may contain a closure or bytecode and needs its own
  ;; lowering, so only copy constant interactive specifications here.
  (let ((spec (interactive-form fn)) (modes (command-modes fn)))
    (when (and (or (null spec)
                   (and (eq (car spec) 'interactive)
                        (or (null (cadr spec))
                            (and (stringp (cadr spec)) (lispect-literal-p (cadr spec))))))
               (proper-list-p modes) (seq-every-p #'lispect-name-p modes))
      (list (func-arity fn) spec modes))))

(defun lispect-command-form (signature)
  (append (nth 1 signature) (nth 2 signature)))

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
              (if (symbolp b) (lispect-local-p b env)
                (and (proper-list-p b) (<= 1 (length b) 2)
                     (lispect-local-p (car b) env) (funcall check (cadr b)))))
            (cadr x))
           (seq-every-p check (cddr x))))
     ((eq (car x) 'setq)
      (let ((pairs (cdr x)))
        (while (and (consp (cdr pairs))
                    (lispect-name-p (car pairs)) (not (memq (car pairs) '(t nil)))
                    (funcall check (cadr pairs)))
          (setq pairs (cddr pairs)))
        (null pairs)))
     ((eq (car x) 'cond)
      (seq-every-p (lambda (branch)
                     (and (consp branch) (proper-list-p branch)
                          (seq-every-p check branch))) (cdr x)))
     ((or (memq (car x) '(if and or progn prog1 while save-excursion save-current-buffer save-restriction))
          (and (lispect-name-p (car x))
               (not (special-form-p (car x)))
               (or (byte-code-function-p (cdr (assq (car x) lispect--functions)))
                   (and (fboundp (car x)) (not (macrop (car x)))
                        (not (autoloadp (symbol-function (car x))))))))
      (seq-every-p check (cdr x))))))
