;;; library-loader.el --- Resolve compiled library functions -*- lexical-binding: t; -*-

(defvar lispect--library-units (make-hash-table :test #'eql))
(defvar lispect--loading nil)
(defvar lispect--pending-units nil)
(defvar lispect--inner-keys (make-hash-table :test #'eq))
(defvar lispect--inner-functions (make-hash-table :test #'equal))
(defvar lispect--preload-bindings nil)

(defun lispect--p (index)
  ;; A reload can follow fmakunbound or a user redefinition. Keep the
  ;; actual native function rooted independently of its current symbol.
  (let ((binding (aref lispect--preload-bindings index)))
    (if (consp binding) (cons 'macro (cdr binding)) binding)))

(defun lispect--collect (name fn)
  (unless (and lispect--loading (symbolp name) (native-comp-function-p fn))
    (error "Invalid Lispect library registration %s" name))
  (setcdr lispect--loading (cons fn (cdr lispect--loading))))

(defun lispect--fn (unit index)
  (let ((functions (gethash unit lispect--library-units)))
    (unless functions
      (when (assq unit lispect--pending-units)
        (error "Recursive Lispect unit load %s" unit))
      (let ((lispect--loading (list unit))
            (lispect--pending-units (cons (list unit) lispect--pending-units))
            (load-history load-history))
        (load (expand-file-name
               (format "../Frameworks/native-lisp/%s/lispect/lib-%d.eln"
                       comp-native-version-dir unit)
               invocation-directory) nil t t)
        (setq functions (vconcat (nreverse (cdr lispect--loading))))
        ;; A failed load must leave no callable closures or pinned subrs.
        ;; Each nested load commits only its own registrations.
        (unless (< -1 index (length functions))
          (error "Missing Lispect slot %s in unit %s" index unit))
        (dolist (entry (cdar lispect--pending-units))
          (puthash (car entry) (cdr entry) lispect--inner-keys)
          (puthash (cdr entry) (car entry) lispect--inner-functions))
        (puthash unit functions lispect--library-units)))
    (aref functions index)))

(defun lispect--macro (unit index)
  ;; Create a fresh macro pair at the original defalias, including on reload.
  (cons 'macro (lispect--fn unit index)))

;; Keep the call short enough to preserve absolute elc documentation offsets.
;; Resolve the slot first so the initializer runs in the caller's load context.
(defun lispect--i (unit index)
  (funcall (lispect--fn unit index)))

(defun lispect--b (unit index constants _depth)
  (funcall (lispect--fn unit index) constants))

;; The byte optimizer needs the original instructions of defsubst even
;; for native functions. Only supply them for the exact installed subr.
(defvar lispect--dump-inlines (make-hash-table :test #'eq))
(defvar lispect--library-inlines nil)

(defun lispect--remember-inlines ()
  (mapatoms
   (lambda (sym)
     (when (and (eq (get sym 'byte-optimizer) 'byte-compile-inline-expand)
                (byte-code-function-p (symbol-function sym)))
       (puthash sym (cons nil (symbol-function sym)) lispect--dump-inlines)))))

(defun lispect--bind-inlines ()
  (maphash (lambda (sym pair) (setcar pair (symbol-function sym)))
           lispect--dump-inlines))

(defun lispect--read-inlines ()
  (let ((table (make-hash-table :test #'eq))
        (path (expand-file-name
               (format "../Frameworks/native-lisp/%s/lispect/inline.dat" comp-native-version-dir)
               invocation-directory)))
    (with-temp-buffer
      (set-buffer-multibyte nil)
      (insert-file-contents-literally path)
      (let ((root (expand-file-name "../Resources/lisp/" invocation-directory)))
        (while (not (eobp))
          (let* ((owner (read (current-buffer)))
                 (load-file-name (expand-file-name owner root))
                 (row (read (current-buffer)))
                 (sym (cadr (nth 3 row))) (fn (nth 4 row)))
            (unless (and (eq (nth 2 row) 'defalias) (symbolp sym) (byte-code-function-p fn))
              (error "Invalid Lispect inline template"))
            (puthash sym (list (car row) (cadr row) fn) table))
          (skip-chars-forward " \t\n"))))
    table))

(defun lispect--compiler-function (name)
  (let* ((fn (symbol-function name)) (key (bare-symbol name))
         (pair (gethash key lispect--dump-inlines)))
    (cond ((not (native-comp-function-p fn)) fn)
          ((eq (car pair) fn) (cdr pair))
          (t
           (unless lispect--library-inlines
             (setq lispect--library-inlines (lispect--read-inlines)))
           (let* ((row (gethash key lispect--library-inlines))
                  (bank (and row (gethash (car row) lispect--library-units))))
             (if (and bank (eq fn (aref bank (cadr row)))) (nth 2 row) fn))))))

;; Emacs serializes compiler state into source for a subprocess. Store
;; only the unit number, native entry name and captures in a closure,
;; since the printed representation of a subr cannot be read back.
(defun lispect--collect-inner (fn)
  (unless (and (integerp (car lispect--loading)) (native-comp-function-p fn))
    (error "Invalid Lispect inner function"))
  (let ((key (cons (car lispect--loading) (subr-name fn)))
        (pending (car lispect--pending-units)))
    (if (eq (car pending) (car key))
        (setcdr pending (cons (cons fn key) (cdr pending)))
      ;; Dump generation registers directly, without an on-demand load.
      (progn
        (puthash fn key lispect--inner-keys)
        (puthash key fn lispect--inner-functions)))))

(defun lispect--resolve-inner (key)
  (let ((fn (gethash key lispect--inner-functions)))
    (unless fn
      ;; Dumped entries already exist at startup. A missing negative
      ;; key cannot name an on-demand file in the current installation.
      (when (< (car key) 0) (error "Unknown dumped Lispect closure %S" key))
      ;; A restored closure may be the first use of its unit.
      (lispect--fn (car key) 0)
      (setq fn (gethash key lispect--inner-functions)))
    (unless fn (error "Unknown Lispect closure %S" key))
    fn))

(defun lispect--invoke-native (state args)
  ;; Portable entry for a cold key, an oversized invocation, or a
  ;; bootstrap Emacs. The native dispatcher recognizes this exact form.
  (apply (lispect--resolve-inner (aref state 0))
         (append (substring state 1) args)))

(defun lispect--partial (fn &rest captures)
  (let ((key (gethash fn lispect--inner-keys)))
    (unless key (error "Unregistered Lispect closure"))
    (if (interactive-form fn)
        (apply #'lispect--documented fn nil '(&rest lispect--args) nil captures)
      (make-interpreted-closure
       '(&rest lispect--args)
       (list (list 'lispect--invoke-native
                   (list 'quote (vconcat (list key) captures)) 'lispect--args))
       '(t)))))

(defun lispect--invoke-command (state interactivep prefix positional tail)
  ;; Portable path for a restored key or a call outside the stack limits.
  ;; A mutable field is passed as a getter so even an OClosure copy
  ;; resolves the cell in its own environment, never the original one.
  (let ((i 1) (args prefix))
    (while args
      (let ((slot (aref state i)))
        (when slot
          (let ((cell (assq slot (aref (car args) 2))))
            (unless cell (error "Missing Lispect closure field %s" slot))
            (setcar args cell))))
      (setq args (cdr args) i (1+ i)))
    (apply (if interactivep #'funcall-interactively #'funcall)
           (lispect--resolve-inner (aref state 0)) (append prefix positional tail))))

(defun lispect--documented (fn doc args mutable &rest captures)
  ;; Store the layout in the body, but the values in the ordinary Emacs
  ;; environment. OClosure copies share code and replace the environment.
  (let ((key (gethash fn lispect--inner-keys))
        (spec (interactive-form fn))
        (state (make-vector (1+ (length captures)) nil))
        (i 0) (index 0) (parameters args) env prefix positional tail)
    (unless key (error "Unregistered Lispect closure"))
    ;; A six-slot initializer template carries the original doc reference
    ;; and interactive specification, including optional mode names.
    (when (eq mutable :lispect-command)
      (let ((raw (cdr doc)))
        (setq spec (if (vectorp raw)
                       (cons 'interactive (cons (aref raw 0) (aref raw 1)))
                     (list 'interactive raw))
              doc (car doc)
              mutable nil)))
    (aset state 0 key)
    (dolist (value captures)
      (let (name)
        (while (or (not name) (special-variable-p name) (memq name args))
          (setq name (intern (format "lispect--slot-%d" i)) i (1+ i)))
        (if (memq index mutable)
            (progn
              (aset state (1+ index) name)
              (push (cons name (car value)) env)
              (push (list 'function (list 'lambda nil name)) prefix))
          (push (cons name value) env)
          (push name prefix))
        (setq index (1+ index))))
    (while args
      (let ((arg (pop args)))
        (cond ((eq arg '&rest) (setq tail (pop args)))
              ((not (eq arg '&optional)) (push arg positional)))))
    (let ((call (list 'lispect--invoke-command (list 'quote state)
                      '(called-interactively-p 'any)
                      (cons 'list (nreverse prefix))
                      (cons 'list (nreverse positional)) tail)))
      (make-interpreted-closure parameters (list call) (nconc (nreverse env) '(t)) doc spec))))
