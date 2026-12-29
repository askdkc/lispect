;;; library-forms.el --- Check expanded lexical expressions -*- lexical-binding: t; -*-

;; Use the bootstrap reader and macro expander's actual result.  Never
;; replay a library's top-level forms in a native overlay.
(defun lispect-name-p (s)
  (and (symbolp s) (eq s (intern-soft (symbol-name s)))
       (let ((name (symbol-name s)))
         (or (memq s '(1+ 1-))
             (and (string-match-p
                   "\\`\\(?:[[:alpha:]_+*/<>=~%$@!^{}-]\\|[0-9]+[a-df-zA-DF-Z_-]\\|\\.[a-zA-Z_]\\)[[:alnum:]₀-₉′\u0304_+*/<>=~%:.$?^@!&{}-]*\\'"
                   name)
                  (equal name (prin1-to-string s)))))))

(defun lispect-binding-p (s env)
  ;; Parameters must still be lexical. Dynamic lets carry an explicit
  ;; declaration so their kind survives dump relocation.
  (and (lispect-name-p s) (not (memq s '(nil t)))
       (not (special-variable-p s)) (not (memq s env))))

(defvar lispect--specials nil)
(defvar lispect--functions nil)
(defvar lispect--normal-calls nil)
(defvar lispect--local-id 0)
(defvar lispect--reserved nil)
(defvar lispect--inline-getters nil)
(defvar lispect--converted nil)
(defvar lispect--declared nil)
(defvar lispect--has-declaration nil)
(defvar lispect--inline-names nil)
(defvar lispect--catch-tags nil)
(defvar lispect--closed-count 0)
(defvar lispect--constant-lambdas (make-hash-table :test #'eq :weakness 'key))
(defvar lispect--function-pairs nil)

(defun lispect--getter-p (name)
  ;; A defsubst such as gv-deref may exist only during bootstrap.
  ;; Match the exact closed accessor body, evaluating its operand once.
  (and lispect--inline-getters (symbolp name)
       (eq (get name 'byte-optimizer) 'byte-compile-inline-expand)
       (let ((fn (symbol-function name)))
         (and (interpreted-function-p fn)
              (length= (aref fn 0) 1)
              (equal (aref fn 1) (list (list 'funcall (list 'car (car (aref fn 0))))))))))

(defun lispect--rename-local (s)
  ;; The byte compiler gives loop temporaries uninterned names. Assign
  ;; deterministic, non-special names that cannot shadow user variables.
  (let (candidate)
    (while (or (null candidate) (special-variable-p candidate)
               (memq candidate lispect--reserved))
      (setq candidate (intern (format "lispect--generated-%d" lispect--local-id))
            lispect--local-id (1+ lispect--local-id)))
    (cons s candidate)))

(defun lispect--normalize-let (x bindings)
  ;; A parallel let evaluates all initializers in the enclosing scope.
  ;; A serial let* evaluates each inside the new declaration scope.
  (let* ((serial (eq (car x) 'let*))
         (clauses (cadr x))
         (values (unless serial
                   (mapcar (lambda (b)
                             (and (consp b) (lispect--normalize (cadr b) bindings)))
                           clauses)))
         (lispect--declared lispect--declared)
         (inner bindings) normalized)
    (dolist (clause clauses)
      (unless (or (symbolp clause) (and (proper-list-p clause) (<= 1 (length clause) 2)))
        (throw 'lispect--collision nil))
      (let* ((s (if (consp clause) (car clause) clause))
             (value (if serial
                        (and (consp clause) (lispect--normalize (cadr clause) inner))
                      (pop values)))
             (pair (when (and (symbolp s) (not (eq s (intern-soft (symbol-name s)))))
                     (lispect--rename-local s)))
             (name (if pair (cdr pair) s)))
        (when (and (symbolp s) (string-prefix-p "lispect--generated-" (symbol-name s)))
          (throw 'lispect--collision nil))
        (push (cond ((memq s lispect--declared) (list name value :lispect-dynamic))
                    ((consp clause) (list name value))
                    (t name))
              normalized)
        (when pair (push pair inner))))
    (cons (car x) (cons (nreverse normalized)
                        (mapcar (lambda (e) (lispect--normalize e inner)) (cddr x))))))

(defun lispect--normalize-handler (x bindings)
  ;; A generated error variable shadows only the handler bodies.
  (let* ((var (cadr x))
         (pair (when (and var (symbolp var) (not (eq var (intern-soft (symbol-name var)))))
                 (lispect--rename-local var)))
         (inner (if pair (cons pair bindings) bindings))
         (body (lispect--normalize (nth 2 x) bindings)))
    (append (list 'condition-case (if pair (cdr pair) var) body)
            (mapcar (lambda (handler)
                      (let ((lispect--declared lispect--declared))
                        (if (not (consp handler)) handler
                          (cons (car handler)
                                (mapcar (lambda (e) (lispect--normalize e inner))
                                        (cdr handler))))))
                    (nthcdr 3 x)))))

(defun lispect--predicate-tree-p (expr arg)
  ;; A derived type test may read its parameter, never an enclosing
  ;; binding. The ordinary expression checker still validates each call.
  (or (eq expr arg) (fixnump expr)
      (and (eq (car-safe expr) 'quote) (length= expr 2) (fixnump (cadr expr)))
      (and (consp expr) (proper-list-p expr) (lispect-name-p (car expr))
           (or (memq (car expr) '(and or))
               (not (special-form-p (car expr))))
           (seq-every-p (lambda (e) (lispect--predicate-tree-p e arg)) (cdr expr)))))

(defun lispect--unary-predicate (fn)
  ;; cl-typep can embed the actual predicate object. Only translate
  ;; closed unary tests at their call site, where identity cannot escape.
  (cond
   ((and (interpreted-function-p fn)
         (proper-list-p (aref fn 0)) (length= (aref fn 0) 1)
         (lispect-binding-p (car (aref fn 0)) nil)
         (seq-every-p #'symbolp (aref fn 2))
         (length= (aref fn 1) 2)
         (equal (car (aref fn 1)) (cons 'ignore (aref fn 0)))
         (lispect--predicate-tree-p (cadr (aref fn 1)) (car (aref fn 0))))
    (list 'internal-make-closure (aref fn 0) nil nil (cadr (aref fn 1))))
   ((and (byte-code-function-p fn) (eq (aref fn 0) 257)
         (length= (aref fn 2) 1) (lispect-name-p (aref (aref fn 2) 0))
         (equal (aref fn 1) (unibyte-string byte-constant (1+ byte-stack-ref)
                                            (1+ byte-call) byte-return)))
    ;; Exact sequence: push the sole callee, copy argument 0, call, return.
    (list 'function (aref (aref fn 2) 0)))
   ((and (byte-code-function-p fn) (eq (aref fn 0) 257)
         (length= (aref fn 2) 2) (seq-every-p #'fixnump (aref fn 2))
         ;; Both failed tests jump straight to the return at byte 14.
         (equal (aref fn 1)
                (unibyte-string byte-dup byte-integerp byte-goto-if-nil-else-pop 14 0
                                byte-dup byte-constant byte-geq byte-goto-if-nil-else-pop 14 0
                                byte-dup (1+ byte-constant) byte-leq byte-return)))
    (let ((limits (aref fn 2)))
      `(internal-make-closure (x) nil nil
         (and (integerp x) (>= x ,(aref limits 0)) (<= x ,(aref limits 1))))))))

(defun lispect--function-pair (pair)
  ;; A quoted getter/setter pair must be shared by all invocations.
  ;; Never guess the source of a byte-code function from its name.
  (let ((seen (assq pair lispect--function-pairs)))
    (if seen (or (cdr seen) (throw 'lispect--collision nil))
      (let* ((getter (car pair)) (setter (cdr pair))
             (read-fn (gethash getter lispect--constant-lambdas))
             (write-fn (gethash setter lispect--constant-lambdas)))
        (when (and write-fn (or read-fn (and getter (lispect-name-p getter))))
          (let ((entry (cons pair nil)) (id lispect--local-id))
            (setq lispect--local-id (1+ id))
            (push entry lispect--function-pairs)
            (setcdr entry
                    (list :lispect-function-pair id
                          (if read-fn
                              (lispect--normalize
                               (list 'function (byte-run-strip-symbol-positions read-fn)) nil)
                            (list 'function getter))
                          (lispect--normalize
                           (list 'function (byte-run-strip-symbol-positions write-fn)) nil)))))))))

(defun lispect--mutable-slots (doc captures)
  ;; OClosure puts public slots first, in declaration order. Mutable
  ;; slots are boxed by cconv and must stay visible to external writers.
  (when (and (eq (car-safe doc) 'quote) (symbolp (cadr doc)) (cadr doc))
    (let ((class (and (fboundp 'oclosure--class-p) (cl--find-class (cadr doc))))
          (i 0) slots)
      (unless (and class (oclosure--class-p class)) (throw 'lispect--collision nil))
      (dolist (slot (oclosure--class-slots class))
        (when (oclosure--slot-mutable-p slot)
          (unless (eq (nth i captures) (cl--slot-descriptor-name slot))
            (throw 'lispect--collision nil))
          (push i slots))
        (setq i (1+ i)))
      (nreverse slots))))

(defun lispect--slot-access (x slots)
  ;; The public Emacs environment holds (name . value) cells. Redirect
  ;; only direct cconv box operations. Reject escaping or nested boxes.
  (cond
   ((or (not (consp x)) (memq (car x) '(quote function))) x)
   ((eq (car x) 'internal-make-closure) (throw 'lispect--collision nil))
   ((and (eq (car x) 'internal-get-closed-var) (memq (cadr x) slots))
    (throw 'lispect--collision nil))
   ((and (memq (car x) '(car-safe setcar))
         (eq (car-safe (cadr x)) 'internal-get-closed-var)
         (memq (cadadr x) slots))
    (cons (if (eq (car x) 'setcar) 'setcdr 'cdr-safe)
          (cons (cadr x) (mapcar (lambda (e) (lispect--slot-access e slots)) (cddr x)))))
   (t (mapcar (lambda (e) (lispect--slot-access e slots)) x))))

(defun lispect--normalize (x bindings)
  (cond
   ((symbolp x)
    (when (string-prefix-p "lispect--generated-" (symbol-name x))
      (throw 'lispect--collision nil))
    (or (cdr (assq x bindings)) x))
   ;; A macro may also return the catch tag as a value or bind it
   ;; to throw-on-input. Share it only within this converted definition.
   ((and lispect--converted (eq (car-safe x) 'quote) (length= x 2)
         (assq (cadr x) lispect--catch-tags))
    (cdr (assq (cadr x) lispect--catch-tags)))
   ((and lispect--converted (eq (car-safe x) 'quote) (length= x 2)
         (consp (cadr x)) (byte-code-function-p (cdadr x)))
    (or (lispect--function-pair (cadr x)) x))
   ((or (not (consp x)) (eq (car x) 'quote) (not (proper-list-p x))) x)
   ((and lispect--converted (byte-code-function-p (car x))
         (assq (car x) lispect--inline-names))
    ;; The optimizer replaces the callee with a compiled object. Recover
    ;; only the exact object the compiler associated with this source call.
    (cons (cdr (assq (car x) lispect--inline-names))
          (mapcar (lambda (arg) (lispect--normalize arg bindings)) (cdr x))))
   ((and lispect--converted
         (or (and (eq (car x) 'funcall) (length= x 3)
                  (eq (car-safe (cadr x)) 'function) (length= (cadr x) 2)
                  (closurep (cadadr x)))
             (and (closurep (car x)) (length= x 2))))
    (let* ((direct (closurep (car x)))
           (pred (lispect--unary-predicate (if direct (car x) (cadadr x)))))
      (if pred
          (list 'funcall pred (lispect--normalize (if direct (cadr x) (nth 2 x)) bindings))
        x)))
   ((and lispect--converted (eq (car x) 'inline))
    (cons 'progn (mapcar (lambda (e) (lispect--normalize e bindings)) (cdr x))))
   ((and (eq (car x) 'function) (length= x 2)
         (eq (car-safe (cadr x)) 'lambda) (proper-list-p (cadr x)))
    ;; After cconv a plain lambda has no free variables. Before cconv
    ;; (in the bootstrap dump), keep the surrounding lexical environment.
    (let* ((fn (cadr x))
           (normalized (lispect--normalize-function (cadr fn) (or (cddr fn) (list nil))
                                                    (unless lispect--converted bindings)))
           (args (car normalized)) (body (cdr normalized)))
      (if lispect--converted
          (let ((doc (and (cdr body) (stringp (car body)) (pop body))))
            (when (cadr fn) (setq doc (help-add-fundoc-usage doc (cadr fn))))
            (append (list 'internal-make-closure args nil doc) body))
        (list 'function (cons 'lambda (cons args body))))))
   ((eq (car x) 'function) x)
   ((and lispect--converted (eq (car x) 'internal-make-closure)
         (>= (length x) 4) (proper-list-p (nth 2 x)))
    ;; The capture expressions belong to the parent, the body gets
    ;; its own indexed environment. Never substitute across that edge.
    (let* ((captures (mapcar (lambda (e) (lispect--normalize e bindings)) (nth 2 x)))
           (doc (lispect--normalize (nth 3 x) bindings))
           (slots (lispect--mutable-slots doc captures))
           (body (or (nthcdr 4 x) (list nil)))
           (body (if slots (mapcar (lambda (e) (lispect--slot-access e slots)) body) body))
           (literal (and (cdr body) (stringp (car body)) (pop body)))
           (normalized (lispect--normalize-function (cadr x) body nil)))
      (when (and literal (not doc))
        (setq doc (if (cadr x) (help-add-fundoc-usage literal (cadr x)) literal)))
      ;; The compact forwarding form advertises (0 . many). Only use it
      ;; for a real rest-only lambda. Callers such as Org choose how many
      ;; arguments to supply from func-arity, even without documentation.
      (append (list (car x) (car normalized) captures
                    (and (or doc (and captures (not (eq (car-safe (car normalized)) '&rest))))
                         (list :lispect-doc doc slots))) (cdr normalized))))
   ((and lispect--converted (eq (car x) 'catch)
         (eq (car-safe (cadr x)) 'quote) (length= (cadr x) 2)
         (symbolp (cadadr x)) (not (eq (cadadr x) (intern-soft (symbol-name (cadadr x))))))
    ;; Assign the slot before descending into callbacks. Equal names
    ;; need separate slots when the original objects were distinct.
    (let ((tag (cadadr x)))
      (unless (assq tag lispect--catch-tags)
        (push (cons tag (list :lispect-catch-tag lispect--local-id (symbol-name tag)))
              lispect--catch-tags)
        (setq lispect--local-id (1+ lispect--local-id)))
      (cons 'catch (mapcar (lambda (e) (lispect--normalize e bindings)) (cdr x)))))
   ;; The byte compiler folds integerp on a quoted literal. Such dead
   ;; branches can refer to functions defined later in the source file.
   ((and lispect--converted (eq (car x) 'if) (>= (length x) 3)
         (eq (car-safe (cadr x)) 'integerp) (length= (cadr x) 2)
         (eq (car-safe (cadadr x)) 'quote) (length= (cadadr x) 2))
    (lispect--normalize (if (integerp (cadr (cadadr x))) (nth 2 x)
                          (cons 'progn (nthcdr 3 x))) bindings))
   ((and lispect--converted (eq (car x) 'macroexp--funcall-if-compiled)
         (length= x 2) (or (eq (car-safe (cadr x)) 'quote) (closurep (cadr x))))
    ;; The byte compiler already ran this diagnostic and emitted nil.
    nil)
   ((and lispect--converted
         (or (eq (car x) 'with-no-warnings)
             (and (eq (car x) 'internal--with-suppressed-warnings)
                  (eq (car-safe (cadr x)) 'quote))))
    (let ((body (if (eq (car x) 'with-no-warnings) (cdr x) (cddr x))))
      (cons 'progn (mapcar (lambda (e) (lispect--normalize e bindings)) body))))
   ((and lispect--converted (memq (car x) '(defvar defconst))
         (<= (if (eq (car x) 'defvar) 2 3) (length x) 4)
         (lispect-variable-p (cadr x)))
    (let ((name (list 'quote (cadr x))))
      (setq lispect--has-declaration t)
      (push (cadr x) lispect--declared)
      (if (null (cddr x)) name
        (let ((init (lispect--normalize (nth 2 x) bindings))
              (doc (lispect--normalize (nth 3 x) bindings)))
          (if (eq (car x) 'defconst)
              (list 'defconst-1 name init doc)
            (list 'defvar-1 name (list 'if (list 'boundp name) nil init) doc))))))
   ((and lispect--converted (eq (car x) 'condition-case) (>= (length x) 3))
    (lispect--normalize-handler x bindings))
   ((eq (car x) 'cond)
    (cons 'cond (mapcar (lambda (clause)
                          (if (proper-list-p clause)
                              (mapcar (lambda (e) (lispect--normalize e bindings)) clause)
                            clause))
                        (cdr x))))
   ((and (length= x 2) (lispect--getter-p (car x)))
    (list 'funcall (list 'car (lispect--normalize (cadr x) bindings))))
   ((and (memq (car x) '(let let*)) (proper-list-p (cadr x)))
    (lispect--normalize-let x bindings))
   (t (mapcar (lambda (e) (lispect--normalize e bindings)) x))))

(defun lispect--normalize-function (args body bindings)
  ;; cl-defun and generated constructors often use an uninterned &rest
  ;; argument. Keep the original symbol for lookup, never its printed name.
  (unless (proper-list-p args) (throw 'lispect--collision nil))
  (let ((lispect--declared lispect--declared) params)
    (dolist (arg args)
      (when (and (symbolp arg) (not (memq arg lispect--reserved))
                 (string-prefix-p "lispect--generated-" (symbol-name arg)))
        (throw 'lispect--collision nil))
      (when (and (symbolp arg) (not (eq arg (intern-soft (symbol-name arg)))))
        (push (lispect--rename-local arg) bindings))
      (push (or (cdr (assq arg bindings)) arg) params))
    (cons (nreverse params)
          (mapcar (lambda (x) (lispect--normalize x bindings)) body))))

(defun lispect-normalize-function (args body env)
  (let ((lispect--local-id 0) (lispect--function-pairs nil) (lispect--declared nil) (lispect--catch-tags nil) (lispect--reserved (append args env)))
    (or (catch 'lispect--collision
          (lispect--normalize-function args body nil))
        (cons args body))))

(defun lispect-normalize-body (body args env)
  (cdr (lispect-normalize-function args body env)))

(defun lispect-variable-p (s)
  (and (not (memq s '(nil t)))
       (or (lispect-name-p s)
           (and lispect--converted (lispect-escaped-name-p s)))))

(defun lispect-local-p (s env)
  (when (lispect-variable-p s)
    (when (and (or (special-variable-p s) (memq s env)) (not (memq s lispect--specials)))
      (push s lispect--specials))
    t))

(defun lispect-with-specials (body)
  (if lispect--specials
      (cons (list 'declare (cons 'lispect-special (reverse lispect--specials))) body)
    body))

(defun lispect-quoted-symbol-p (s)
  ;; Quoted expressions in macro bodies can contain backquote, comma,
  ;; character syntax and lambda-list markers. Preserve reader escapes.
  (and (symbolp s) (eq s (intern-soft (symbol-name s)))
       (string-match-p "\\`[ -~…]+\\'" (symbol-name s))
       (not (string-match-p "\\`[+-]?[0-9]+\\'" (symbol-name s)))
       (condition-case nil
           (let* ((token (prin1-to-string s)) (parsed (read-from-string token)))
             (and (eq (car parsed) s) (= (cdr parsed) (length token))))
         (error nil))))

(defun lispect-escaped-name-p (s)
  ;; The capture format uses the printed spelling in both the original
  ;; defalias and the native relocation. Require an actual reader escape.
  (and (lispect-quoted-symbol-p s)
       (let ((token (prin1-to-string s)))
         (and (string-search "\\" token)
              (or (eq (aref token 0) ?\\)
                  (string-match-p "\\`[a-zA-Z]" token))))))

(defun lispect--unibyte-literal-p (s)
  ;; The intermediate UTF-8 file must only see octal escapes for raw
  ;; bytes. Require both the byte values and the representation to survive.
  (let* ((print-escape-newlines t) (print-escape-control-characters t)
         (text (prin1-to-string s)))
    (and (string-match-p "\\`[[:ascii:]]*\\'" text)
         (let ((decoded (read text)))
           (and (not (multibyte-string-p decoded)) (equal s decoded))))))

(defun lispect--text-literal-p (s parents)
  ;; Walk property values before printing. In particular, a property
  ;; can refer back to its string, or contain a live keymap or function.
  (and (not (memq s parents)) (< (length parents) 120)
       (let ((pos 0) (valid t))
         (while (and valid (< pos (length s)))
           (setq valid (lispect-literal-p (text-properties-at pos s) (cons s parents))
                 pos (next-property-change pos s (length s))))
         valid)
       (let ((print-escape-newlines t) (print-escape-control-characters t)
             (print-length nil) (print-level nil))
         (condition-case nil
             (equal-including-properties s (read (prin1-to-string s)))
           (error nil)))))

(defun lispect-literal-p (x &optional parents quoted)
  ;; Vectors and dotted pairs are read into the ELN relocation pool.
  ;; Cyclic objects and objects with opaque printer syntax stay in Emacs.
  (or (fixnump x)
      (and (floatp x) (or (= x x) (equal (prin1-to-string x) "0.0e+NaN")))
      (and (bool-vector-p x)
           (let ((print-escape-newlines t) (print-escape-control-characters t)
                 (print-length nil) (print-level nil))
             (equal x (read (prin1-to-string x)))))
      (lispect-name-p x) (keywordp x)
      (and (or parents quoted) (lispect-quoted-symbol-p x))
      (and (stringp x)
           (or (equal-including-properties x (substring-no-properties x))
               (and lispect--converted (lispect--text-literal-p x parents)))
           (or (multibyte-string-p x) (lispect--unibyte-literal-p x)))
      (and (or (vectorp x) (consp x)) (not (memq x parents))
           (< (length parents) 120)
           (let ((inner (cons x parents)))
             (if (or (vectorp x) (proper-list-p x))
                 (seq-every-p (lambda (v) (lispect-literal-p v inner)) x)
               (and (lispect-literal-p (car x) inner)
                    (lispect-literal-p (cdr x) inner)))))))

(defun lispect-arguments-p (args env)
  ;; Wide fixed signatures share the vector ABI with &rest. Keep
  ;; the positional count within the byte compiler's argument field.
  (and (proper-list-p args)
       (let ((rest (memq '&rest args)))
         (and (if rest (= (length rest) 2)
                (<= (- (length args) (if (memq '&optional args) 1 0)) 127))
              (seq-every-p (lambda (s) (or (memq s '(&optional &rest))
                                           (lispect-binding-p s env)
                                           ;; byte-compile-make-lambda-lexenv places
                                           ;; every converted parameter on the stack.
                                           (and lispect--converted (lispect-name-p s)
                                                (not (memq s '(nil t)))))) args)))))

(defun lispect-signature (fn)
  (let ((spec (interactive-form fn)) (modes (command-modes fn)))
    (when (and (or (null spec)
                   (and (eq (car spec) 'interactive)
                        (or (null (cadr spec)) (consp (cadr spec))
                            (and (stringp (cadr spec)) (lispect-literal-p (cadr spec))))))
               (proper-list-p modes) (seq-every-p #'lispect-name-p modes))
      (list (func-arity fn)
            (if (consp (cadr spec)) '(interactive :lispect-computed) spec)
            modes))))

(defun lispect-command-form (signature spec env)
  ;; Use the expanded argument expression, not the byte-coded object
  ;; in the compiler output. Preserve the literal spec and mode list.
  (let ((expected (nth 1 signature)) (modes (nth 2 signature)))
    (cond
     ((not (eq (cadr expected) :lispect-computed))
      (when (equal (if (equal spec '(interactive)) '(interactive nil) spec)
                   (append expected modes))
        (append expected modes)))
     ((and (consp (cadr spec)) (equal (cddr spec) modes))
      (let ((expr (car (lispect-normalize-body (list (cadr spec)) nil env))))
        (when (lispect-expr-p expr env)
          (append (list 'interactive (list 'lispect--compute-args expr)) modes)))))))

(defun lispect-expr-p (x env)
  (let ((check (lambda (e) (lispect-expr-p e env))))
    (cond
     ((atom x) (or (lispect-literal-p x) (and lispect--converted (lispect-escaped-name-p x))))
     ((not (proper-list-p x)) nil)
     ((and (eq (car x) 'function) (eq (car-safe (cadr x)) 'lambda))
      (let ((fn (cadr x)))
        (and (= 2 (length x)) (proper-list-p fn) (cddr fn)
             (lispect-arguments-p (cadr fn) env)
             (seq-every-p check (cddr fn)))))
     ((eq (car x) :lispect-function-pair)
      (and lispect--converted (length= x 4) (natnump (cadr x))
           (seq-every-p
            (lambda (part)
              (and (or (and (eq (car-safe part) 'function) (lispect-name-p (cadr part)))
                       (and (eq (car-safe part) 'internal-make-closure) (null (nth 2 part))))
                   (funcall check part)))
            (cddr x))))
     ((eq (car x) :lispect-catch-tag)
      (and lispect--converted (length= x 3) (natnump (cadr x))
           (stringp (nth 2 x)) (lispect-literal-p (nth 2 x))))
     ((eq (car x) 'internal-get-closed-var)
      (and lispect--converted (= (length x) 2) (natnump (cadr x))
           (< (cadr x) lispect--closed-count)))
     ((eq (car x) 'internal-make-closure)
      (let* ((captures (nth 2 x)) (body (nthcdr 4 x))
             (spec (when (eq (car-safe (car body)) 'interactive) (pop body))))
        (and lispect--converted (>= (length x) 5)
             (or (null (nth 3 x))
                 (and (null captures) (stringp (nth 3 x)) (lispect-literal-p (nth 3 x)))
                 (and (eq (car-safe (nth 3 x)) :lispect-doc) (length= (nth 3 x) 3)
                      (funcall check (cadr (nth 3 x)))
                      (seq-every-p (lambda (i) (and (natnump i) (< i (length captures))))
                                   (nth 2 (nth 3 x)))))
             (lispect-arguments-p (cadr x) env)
             (proper-list-p captures) (<= (length captures) 128)
             (seq-every-p check captures)
             ;; A command spec runs before parameter binding. Capturing
             ;; specs with free variables have a separate cconv wrapper.
             (or (not spec)
                 (and (proper-list-p spec) (<= (length spec) 2)
                      (or (null (cadr spec))
                          (and (stringp (cadr spec)) (lispect-literal-p (cadr spec)))
                          (and (consp (cadr spec))
                               (let ((lispect--closed-count 0))
                                 (funcall check (cadr spec)))))))
             (let ((lispect--closed-count (length captures)))
               (seq-every-p check body)))))
     ((memq (car x) '(quote function))
      (and (= 2 (length x)) (lispect-literal-p (cadr x) nil t)
           (or (eq (car x) 'quote) (symbolp (cadr x)))))
     ((or (memq (car x) '(let let*))
          (and lispect--converted (memq (car x) '(:lispect-dlet :lispect-dlet*))))
      (and (proper-list-p (cadr x))
           (seq-every-p
            (lambda (b)
              (if (symbolp b) (lispect-local-p b env)
                (and (proper-list-p b)
                     (if (and lispect--converted (length= b 3) (eq (nth 2 b) :lispect-dynamic))
                         (lispect-variable-p (car b))
                       (and (<= 1 (length b) 2) (lispect-local-p (car b) env)))
                     (funcall check (cadr b)))))
            (cadr x))
           (seq-every-p check (cddr x))))
     ((eq (car x) 'condition-case)
      (and (>= (length x) 3)
           (or (null (nth 1 x)) (lispect-binding-p (nth 1 x) env))
           (funcall check (nth 2 x))
           (let ((success nil))
             (seq-every-p
              (lambda (handler)
                (and (consp handler) (proper-list-p handler)
                     (let ((tag (car handler)))
                       (cond ((eq tag :success) (and (not success) (setq success t)))
                             ((consp tag) (and (proper-list-p tag) (seq-every-p #'lispect-name-p tag)))
                             (t (and tag (lispect-name-p tag)))))
                     (seq-every-p check (cdr handler))))
              (nthcdr 3 x)))))
     ((eq (car x) 'setq)
      (let ((pairs (cdr x)))
        (while (and (consp (cdr pairs))
                    (lispect-variable-p (car pairs))
                    (funcall check (cadr pairs)))
          (setq pairs (cddr pairs)))
        (null pairs)))
     ((eq (car x) 'cond)
      (seq-every-p (lambda (branch)
                     (and (consp branch) (proper-list-p branch)
                          (seq-every-p check branch))) (cdr x)))
     ((or (memq (car x) '(if and or progn prog1 while catch unwind-protect save-excursion save-current-buffer save-restriction))
          (and (or (lispect-name-p (car x))
                   (and lispect--converted (lispect-escaped-name-p (car x))))
               (not (special-form-p (car x)))
               (or (memq (car x) lispect--normal-calls)
                   (byte-code-function-p (cdr (assq (car x) lispect--functions)))
                   (and (fboundp (car x)) (not (macrop (car x)))
                        (not (autoloadp (symbol-function (car x))))))))
      (seq-every-p check (cdr x))))))
