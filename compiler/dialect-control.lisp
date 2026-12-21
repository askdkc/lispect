; The lexical target of a block or tagbody is a fresh node per activation.
; Catch tags instead use EQL, so separately constructed tags may match.
(defun dc-control? ((x node)) bool
  (let ((op (head x)))
    (and (group? x) (/= op "quote")
      (or (= op "throw") (= op "return") (= op "return-from") (= op "catch")
          (= op "go") (= op "tagbody") (= op "block") (= op "unwind-protect")
          (= op "error") (= op "ignore-errors") (= op "handler-case") (= op "condition-case")
          (fold (i 0 (size x)) (yes false) (or yes (dc-control? (at x i))))))))
(defun dc-flow? ((env node)) bool (found (lookup env "#flow")))
(defun dc-flow ((env node)) str (dialect-binding env "#flow"))
(defun dc-guard ((env node) (expr str)) str
  (if (dc-flow? env) (dialect-if (dialect-call "dl-pending" (dc-flow env)) (dialect-nil) expr) expr))
(defun dc-protect ((ctx node) (env node) (x node)) str
  (require (> (size x) 1) "E_ARITY: expected protected form")
  (let ((state-cell (dc-flow env)) (id (dialect-fresh ctx)) (saved (dialect-fresh ctx)))
    (dialect-let id (dialect-many ctx env (at x 1))
      (dialect-let saved (dialect-binary "at" state-cell "0")
        (dialect-call "progn" (cat4 (dialect-binary "dl-store" state-cell (dialect-nil)) " "
          (dialect-body ctx env x 2)
          (cat " " (dialect-call "dl-restore-exit" (cat4 state-cell " " saved (cat " " id))))))))))
(defun dc-land ((ctx node) (env node) (x node)) str
  (require (> (size x) 1) "E_ARITY: missing control tag")
  (let* ((catching (= (head x) "catch")) (id (dialect-fresh ctx)) (inner (copy env))
         (tag-value (if catching (dialect-expr ctx env (at x 1)) "(node \"target\")")))
    (unless catching (push! inner (one (cat "#block:" (get x 1)) (node id))))
    (dialect-let id tag-value
      (dialect-call "dl-land" (cat4 (dc-flow env) " " id
        (cat (if catching " \"throw\" " " \"return\" ") (dialect-body ctx inner x 2)))))))
(defun dc-exit ((ctx node) (env node) (x node)) str
  (let* ((op (head x)) (throwing (= op "throw")) (named (= op "return-from"))
         (index (if (= op "return") 1 2)))
    (require (and (>= (size x) index) (<= (size x) (+ 1 index))
                  (or (not throwing) (not (dialect-cl? ctx)) (= (size x) 3))) "E_ARITY: invalid exit")
    (let ((key (if throwing (dialect-expr ctx env (at x 1))
                  (dialect-binding env (cat "#block:" (if named (get x 1) "nil")))))
          (value (if (> (size x) index) (dialect-many ctx env (at x index)) (dialect-nil))))
      (dialect-call "dl-raise" (cat4 (dc-flow env) " " key
        (cat3 " " value (if throwing " \"throw\"" " \"return\"")))))))
(defun dc-block-body ((ctx node) (env node) (x node) (start i64) (outer i64) (name str)) str
  (if (and (dialect-cl? ctx) (dc-flow? env))
    (let* ((id (dialect-fresh ctx)) (inner (add (copy env) (one (cat "#block:" name) (node id)))))
      (dialect-let id "(node \"target\")"
        (dialect-call "dl-land" (cat4 (dc-flow env) " " id (cat " \"return\" " (dc-scope ctx inner x start outer (missing)))))))
    (dc-scope ctx env x start outer (missing))))
(defun dc-tagbody ((ctx node) (env node) (x node)) str
  (let* ((token (dialect-fresh ctx)) (pc (dialect-fresh ctx)) (cell (dc-flow env)) (inner (copy env))
         (blocks (one "" (node "("))) (cases (node "")))
    (fold (i 1 (size x)) (k 0)
      (let ((form (at x i)))
        (if (group? form) (push! (at blocks (- (size blocks) 1)) form)
          (progn
            (push! inner (one (cat "#go:" (tag form)) (node token)))
            (push! inner (one (cat "#pc:" (tag form)) (iv-num (size blocks))))
            (push! blocks (node "(")))) 0))
    (fold (i 0 (size blocks)) (k 0)
      (put cases (cat4 "((= (integer (tag " pc (cat3 ")) " (decimal i) ") ")
                   (cat (dialect-body ctx inner (at blocks i) 0) ")"))) 0)
    (let* ((branch (dialect-call "cond" (cat (join cases " ") " (else (node \"nil\"))")))
           (test (cat4 "(and (not (dl-pending " cell ")) (< (integer (tag " (cat4 pc ")) " (decimal (size blocks)) "))")))
           (step (cat4 "(if (dl-exit-p " cell " \"go\" "
             (cat4 token (cat4 ") (set-tag! " pc " (tag (dl-take-exit " cell)
                    (cat4 "))) (set-tag! " pc " (decimal (+ 1 (integer (tag " pc) "))))))"))))
      (dialect-let token "(node \"label\")" (dialect-let pc "(node \"0\")"
        (dialect-binary "progn" (dialect-call "while" (cat4 test " " branch (cat " " step))) (dialect-nil)))))))
(defun dc-handler ((ctx node) (env node) (x node)) str
  (let* ((ignore (= (head x) "ignore-errors")) (el (= (head x) "condition-case"))
         (p (if el 2 1)) (cell (dc-flow env)) (v (dialect-fresh ctx)) (err (dialect-fresh ctx)))
    (require (> (size x) p) "E_ARITY: missing protected form")
    (let* ((body (if ignore (dialect-body ctx env x 1) (dialect-many ctx env (at x p))))
           (end (if ignore
                  (dialect-if (dialect-binary "dl-match-condition" cell "\"error\"")
                    (if (dialect-cl? ctx)
                      (dialect-binary "dl-append" "(dl-append (node \"values\") (node \"nil\"))"
                        (dialect-call "dl-take-exit" cell))
                      (dialect-binary "progn" (dialect-call "dl-take-exit" cell) (dialect-nil))) v) v)))
      (dialect-let v body
        (if ignore end
          (fold (i (+ p 1) (size x)) (rest end)
            (let* ((cl (at x (- (+ (size x) p) i))) (inner (copy env)))
              (require (and (group? cl) (>= (size cl) 2)
                       (or el (and (group? (at cl 1)) (<= (size (at cl 1)) 1)))) "E_SYNTAX: handler clause")
              (let ((param (if el (get x 1) (head (at cl 1)))))
                (when (and (/= param "") (/= param "nil")) (push! inner (one param (node err))))
                (dialect-if (dialect-binary "dl-match-condition" cell (dialect-literal (head cl)))
                  (dialect-let err (dialect-call "dl-box" (dialect-call "dl-take-exit" cell))
                    (dialect-body ctx inner cl (if el 1 2))) rest)))))))))
