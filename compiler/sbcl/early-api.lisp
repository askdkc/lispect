; SB-INT exports from src/code/early-extensions.lisp.
(defun se-install ((s node)) unit
  (let ((pkg (ci-package s "sb-int")))
    (se-install-function-names s pkg)
    (each (read-all "and/type not/type") (lambda ((name node)) unit
      (let* ((key (ci-key (ci-export-name pkg (tag name)))) (hook (cat "%expand:" key)))
        (ci-put (at s 18) hook (one "type-expander" name))
        (ci-put (at s 2) key (one "macro-hook" (one "builtin" (node hook)))) (progn0))))
    (each (read-all "power-of-two-ceiling align-up list-of-length-at-least-p
                     sequence-of-length-at-least-p compound-object-p delq1 neq adjust-list
                     type-bound-number any/type every/type self-evaluating-p coalesce-tree-p list-elts-eq list-elements-eql")
      (lambda ((name node)) unit
        (let ((key (ci-key (ci-export-name pkg (tag name)))))
          (ci-put (at s 18) key (one "early-extension" name)) (progn0))))))
(defun se-length-predicate ((s node) (op str) (x node) (len node)) node
  (cond ((not (and (sx-fixnum? len) (>= (pos len) 0))) (ci-wrong s op len "unsigned-byte"))
        ((or (= op "list-of-length-at-least-p") (ci-null x) (ci-pair x))
         (dl-bool (se-list-at-least x (pos len))))
        ((not (cf-type s x (node "sequence"))) (ci-wrong s op x "sequence"))
        (else (dl-bool (>= (size (cf-sequence s x)) (pos len))))))
(defun se-type-function ((s node) (env node) (some bool) (op node) (thing node) (xs node)) node
  (if (not (cf-type s op (node "function"))) (ci-wrong s "type predicate" op "function")
    (se-type-fold s some xs (lambda ((v node)) node (ce-call s env op (two "args" thing v))))))
(defun se-arity ((op str)) i64
  (cond ((ci-has " power-of-two-ceiling compound-object-p type-bound-number self-evaluating-p coalesce-tree-p " op) 1)
        ((ci-has " adjust-list any/type every/type " op) 3) (else 2)))
(defun se-call ((s node) (env node) (op str) (n i64) (x node) (y node) (z node)) node
  (cond ((/= n (se-arity op)) (ci-bad s op))
        ((= op "power-of-two-ceiling")
         (if (and (sx-fixnum? x) (>= (pos x) 0)) (sx-integer (iv-num (se-power-ceiling (pos x))))
           (ci-wrong s op x "unsigned-byte")))
        ((= op "align-up")
         (if (and (dl-number? x) (dl-number? y)) (sx-integer (se-align-up x y)) (ci-type-error s op)))
        ((= op "type-bound-number") (se-type-bound x))
        ((= op "self-evaluating-p") (dl-bool (se-self-evaluating s x)))
        ((= op "compound-object-p")
         (dl-bool (or (ci-pair x) (ci-has " object struct condition class " (tag x))
                      (and (cf-array? x) (= (cq-element x) "t")))))
        ((= op "coalesce-tree-p") (dl-bool (se-coalesce? x)))
        ((= op "list-elts-eq") (dl-bool (se-list-equal s x y false)))
        ((= op "list-elements-eql") (dl-bool (se-list-equal s x y true)))
        ((= op "neq") (dl-bool (not (se-eq x y))))
        ((= op "delq1") (se-delq1 s x y))
        ((= op "adjust-list")
         (if (not (and (sx-fixnum? y) (>= (pos y) 0))) (ci-wrong s op y "unsigned-byte")
           (let ((items (ci-pack s x)))
             (if (ci-ok s) (se-adjust x items (pos y) z) (ci-nil)))))
        ((or (= op "any/type") (= op "every/type")) (se-type-function s env (= op "any/type") x y z))
        (else (se-length-predicate s op x y))))
(defun se-expand-type ((s node) (op str) (form node)) node
  (let* ((unary (= op "not/type")) (args (ci-pack s (ci-cdr form)))
         (cl (lambda ((name str)) node (ci-cl-symbol s name)))
         (left (ci-two (ci-gen s "val1") (ci-gen s "win1"))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((/= (size args) (if unary 1 2)) (ci-bad s op))
          (unary (se-not-type cl left (at args 0)))
          (else (se-and-type cl left (ci-two (ci-gen s "val2") (ci-gen s "win2"))
                             (at args 0) (at args 1))))))

(defun se-install-function-names ((s node) (pkg node)) unit
  (ci-export-name (ci-package s "sb-ext") "cas")
  (ci-export-name pkg "specialized-xep")
  (let* ((macro-name (ci-key (ci-export-name pkg "define-function-name-syntax")))
         (expand (ci-key (ci-intern pkg "%expand-fun-name-syntax")))
         (register (ci-key (ci-intern pkg "%define-fun-name-syntax"))))
    (ci-put (at s 2) macro-name (one "macro-hook" (one "builtin" (node expand))))
    (ci-put (at s 18) expand (one "function-name" (node "expand")))
    (ci-put (at s 18) register (one "function-name" (node "register"))))
  (each (read-all "valid-function-name-p legal-fun-name-p legal-fun-name-or-type-error
                   legal-variable-name-p legal-class-name-p extended-function-designator-p
                   fun-name-block-name looks-like-name-of-special-var-p")
    (lambda ((sym node)) unit
      (ci-put (at s 18) (ci-key (ci-export-name pkg (tag sym))) (one "function-name" sym)) (progn0))))
(defun se-expand-name-syntax ((s node) (form node)) node
  (let ((sym (ci-first form 1)) (vars (ci-first form 2)))
    (if (not (and (dl-kind sym "symbolp") (ci-pair vars) (ci-null (ci-cdr vars))
                  (se-variable-name? (ci-car vars))))
      (ci-bad s "define-function-name-syntax")
      (let ((checker (ci-intern (ci-var s "*package*") (cat3 "%check-" (ci-name sym) "-fun-name"))))
        (se-syntax-form (lambda ((name str)) node (ci-cl-symbol s name))
                        (ci-intern (ci-package s "sb-int") "%define-fun-name-syntax")
                        checker sym vars (ci-cdr (ci-cdr (ci-cdr form))))))))
(defun se-valid-name ((s node) (env node) (x node)) node
  (se-check-name x (lambda ((name node)) node
    (let* ((key (ci-key (ci-car name))) (check (ci-get (at s 48) key)))
      (cond ((found check) (ce-call s env check (one "args" name)))
            ((and (= key "sb-int::specialized-xep") (ci-pair (ci-cdr name)) (ci-budget s))
             (se-valid-name s env (ci-first name 1)))
            (else (ci-nil)))))))
(defun se-name-call ((s node) (env node) (op str) (n i64) (x node) (y node)) node
  (cond ((/= n (if (or (= op "register") (= op "expand")) 2 1)) (ci-bad s op))
        ((= op "expand") (se-expand-name-syntax s x))
        ((= op "register")
         (if (and (dl-kind x "symbolp") (cf-type s y (node "function")))
           (ci-put (at s 48) (ci-key x) y) (ci-type-error s op)))
        ((= op "legal-class-name-p") (dl-bool (dl-kind x "symbolp")))
        ((= op "legal-variable-name-p") (dl-bool (se-variable-name? x)))
        ((= op "looks-like-name-of-special-var-p")
         (dl-bool (and (= (tag x) "sym") (/= (get x 2) "") (se-special-spelling? (cs-spelling x)))))
        ((and (= op "extended-function-designator-p") (cf-type s x (node "function"))) (ci-yes))
        (else
          (let* ((packet (se-valid-name s env x)) (ok (dl-truth (dl-primary packet))))
            (cond ((= op "valid-function-name-p") packet)
                  ((= op "legal-fun-name-p") (dl-primary packet))
                  ((= op "extended-function-designator-p")
                   (dl-bool (and ok (not (sx-special? x)) (found (sx-defined s x)))))
                  ((not ok) (ci-type-error s op))
                  ((= op "fun-name-block-name") (ci-arg (dl-values packet) 1))
                  (else (ci-nil)))))))
