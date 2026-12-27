; Port of SBCL src/code/primordial-extensions.lisp. See COPYING and CREDITS.
; Package-owned primitives share the ordinary function and macro tables.
(defun pe-functions ((s node) (home str) (family str) (names str)) unit
  (let ((pkg (ci-package s home)))
    (each (read-all names) (lambda ((name node)) unit
      (ci-put (at s 18) (ci-key (ci-export-name pkg (tag name))) (one family name)) (progn0)))))
(defun pe-macros ((s node) (home str) (family str) (names str)) unit
  (let ((pkg (ci-package s home)))
    (each (read-all names) (lambda ((name node)) unit
      (let* ((key (ci-key (ci-export-name pkg (tag name)))) (hook (cat "%expand:" key)))
        (ci-put (at s 2) key (one "macro-hook" (one "builtin" (node hook))))
        (ci-put (at s 18) hook (one family name)) (progn0))))))
(defun pe-install ((s node)) unit
  (pe-functions s "sb-int" "primordial" "proper-list-p proper-list-of-length-p singleton-p ensure-list
    recons memq assq hash-cons sane-package gensymify make-gensym-list symbolicate symbolicate!
    package-symbolicate keywordicate gensymify*")
  (pe-macros s "sb-int" "primordial-expand" "dx-flet dx-let named-let awhen acond with-unique-names defenum defconstant-eqx")
  (pe-macros s "sb-kernel" "primordial-expand" "wrap-if")
  (ci-put (at s 18) "sb-impl::xsubtract" (one "primordial" (node "xsubtract")))
  (ci-put (at s 18) "sb-impl::%defconstant-eqx-value" (one "primordial" (node "%defconstant-eqx-value")))
  (let ((pkg (ci-package s "sb-int")))
    (ci-export-name pkg "it")
    (ci-define-symbol-macro s (ci-export-name pkg "*cl-package*") (ci-package s "common-lisp"))
    (ci-define-symbol-macro s (ci-export-name pkg "*keyword-package*") (ci-package s "keyword"))
    (progn0)))
(defun pe-sane-package ((s node)) node
  (let ((pkg (ci-var s "*package*")))
    (if (and (= (tag pkg) "pkg") (cf-package-live? s pkg)) pkg
      (progn (ci-store s (missing) "*package*" (ci-package s "cl-user"))
             (ci-wrong s "*package*" pkg "package")))))
(defun pe-concat ((s node) (op str) (args node)) node
  (let* ((explicit (or (= op "package-symbolicate") (= op "symbolicate!")))
         (pkg (cond (explicit (cf-package-designator s (ci-arg args 0)))
                    ((= op "keywordicate") (ci-package s "keyword"))
                    ((= op "gensymify*") (missing))
                    (else (pe-sane-package s))))
         (parts (node "text")))
    (fold (i (if explicit 1 0) (size args)) (k 0)
      (let ((x (at args i)))
        (when (ci-ok s) (put parts (if (dl-number? x) (tag x) (get (sp-text s x) 0)))) 0))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and explicit (= (size args) 0)) (ci-bad s op))
          ((found pkg) (cs-intern pkg (join parts "") true))
          (else (cf-make-symbol s (dl-text (join parts "")))))))
(defun pe-hash-cons ((s node) (table node) (x node)) node
  (if (or (not (ci-pair x)) (not (ci-budget s))) x
    (let ((old (cf-hash-value s table x)))
      (if (found old) old
        (let* ((a (pe-hash-cons s table (ci-car x))) (d (pe-hash-cons s table (ci-cdr x)))
               (fresh (dl-pair a d)))
          (cf-hash-set s table x fresh) fresh)))))
(defun pe-symbols ((s node) (count node) (name node)) node
  (if (not (integer? (tag count))) (ci-type-error s "make-gensym-list")
    (let ((stem (if (ci-null name) "G" (get (sp-text s name) 0))) (items (node "args")) (i (iv-num 0)))
      (while (and (< (pos i) (pos count)) (ci-budget s))
        (push! items (cf-gensym-counter s stem)) (move i (+ 1 (pos i))))
      (dl-suffix items 0))))
(defun pe-eqx-value ((s node) (env node) (key node) (value node) (eqx node)) node
  (let ((old (ci-var s (ci-key key))))
    (if (and (found old) (dl-truth (dl-primary (ce-call s env eqx (two "args" old value)))))
      old value)))
(defun pe-call ((s node) (env node) (op str) (args node) (x node) (y node) (z node)) node
  (let ((n (size args)))
    (cond ((ci-has " symbolicate symbolicate! package-symbolicate keywordicate gensymify* " op)
           (pe-concat s op args))
          ((= op "sane-package") (if (= n 0) (pe-sane-package s) (ci-bad s op)))
          ((= op "make-gensym-list") (if (or (= n 1) (= n 2)) (pe-symbols s x y) (ci-bad s op)))
          ((= op "proper-list-of-length-p")
           (cond ((or (< n 2) (> n 3)) (ci-bad s op))
                 ((not (and (dl-number? y) (or (= n 2) (dl-number? z)))) (ci-type-error s op))
                 (else (dl-bool (pe-length-between? x y (if (= n 2) y z))))))
          ((= op "recons")
           (cond ((/= n 3) (ci-bad s op)) ((not (dl-kind x "listp")) (ci-type-error s op))
                 (else (pe-recons x y z))))
          ((= op "%defconstant-eqx-value") (if (= n 3) (pe-eqx-value s env x y z) (ci-bad s op)))
          ((= op "xsubtract") (if (= n 2) (sp-binary s "-" y x) (ci-bad s op)))
          ((or (= op "memq") (= op "assq")) (if (= n 2) (pe-search s x y (= op "assq")) (ci-bad s op)))
          ((/= n 1) (ci-bad s op))
          ((= op "proper-list-p") (dl-bool (>= (pe-length x -1) 0)))
          ((= op "singleton-p") (pe-singleton x))
          ((= op "ensure-list") (pe-ensure-list x))
          ((= op "gensymify") (cf-gensym-counter s (if (dl-kind x "symbolp") (cs-spelling x) "G")))
          (else (pe-hash-cons s (cf-hash-create s (node "args") "equal") x)))))

(defun pe-unique ((s node) (names node) (body node)) node
  (let ((bindings (node "vars")) (gensym (ci-cl-symbol s "gensym")))
    (each names (lambda ((sym node)) unit
      (if (not (dl-kind sym "symbolp")) (progn (ci-type-error s "with-unique-names") (progn0))
        (let* ((name (cs-spelling sym)) (stem (if (repl-contains name "-") (cat name "-") name)))
          (push! bindings (ci-two sym (ci-two gensym (dl-text stem))))))))
    (dl-pair (ci-cl-symbol s "let") (dl-pair (dl-suffix bindings 0) body))))
(defun pe-eqx-form ((s node) (args node)) node
  (let* ((name (at args 0)) (helper (ci-intern (ci-package s "sb-impl") "%defconstant-eqx-value"))
         (key (ci-two (ci-cl-symbol s "quote") name))
         (call (dl-pair helper (dl-pair key (ci-two (at args 1) (at args 2)))))
         (doc (if (and (= (size args) 4) (not (ci-null (at args 3)))) (ci-one (at args 3)) (ci-nil))))
    (dl-pair (ci-cl-symbol s "defconstant") (dl-pair name (dl-pair call doc)))))
(defun pe-wrap-if ((s node) (args node)) node
  (let* ((test (ci-gen s "condition")) (item (ci-gen s "form"))
         (binds (ci-two (ci-two test (at args 0)) (ci-two item (at args 2))))
         (yes (dl-pair (ci-cl-symbol s "append") (ci-two (at args 1) (ci-two (ci-cl-symbol s "list") item))))
         (expr (dl-pair (ci-cl-symbol s "if") (dl-pair test (ci-two yes item)))))
    (dl-pair (ci-cl-symbol s "let") (ci-two binds expr))))
(defun pe-expand ((s node) (op str) (form node)) node
  (let* ((args (ci-pack s (ci-cdr form))) (n (size args)) (a (ci-arg args 0))
         (cl (lambda ((name str)) node (ci-cl-symbol s name))) (it (ci-intern (ci-package s "sb-int") "it"))
         (body (ci-cdr (ci-cdr form))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= op "acond") (pe-acond cl it (ci-gen s "it") (ci-car form) (ci-cdr form)))
          ((= n 0) (ci-bad s op))
          ((= op "awhen") (pe-awhen cl it a body))
          ((= op "wrap-if") (if (= n 3) (pe-wrap-if s args) (ci-bad s op)))
          ((= op "defconstant-eqx") (if (or (= n 3) (= n 4)) (pe-eqx-form s args) (ci-bad s op)))
          ((= op "with-unique-names") (pe-unique s (ci-pack s a) body))
          ((= op "named-let") (if (< n 2) (ci-bad s op)
             (pe-named-let s cl a (ci-pack s (at args 1)) (ci-cdr body))))
          ((= op "defenum")
           (let* ((opts (ci-pack s a)) (start (ci-opt opts 0 "start" (iv-num 0)))
                  (step (ci-opt opts 0 "step" (iv-num 1))))
             (if (and (dl-number? start) (dl-number? step)) (pe-enum cl start step (ci-pack s body))
               (ci-type-error s "defenum start or step"))))
          (else (pe-dx cl (= op "dx-flet") (ci-pack s a) body)))))
