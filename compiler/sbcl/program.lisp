; Closed-world entry point for programs using the converted runtime.
; The program cannot supply Lispect identifiers or raw Lispect fragments.
; Only DEFUNs with fixed parameters and supported expressions are accepted.
(defun sc-program-defs ((image str)) node
  (let ((defs (node "")) (id (iv-num 0)) (offset (iv-num 0)))
    (each (sc-units) (lambda ((unit node)) unit
      (fold (i 1 (size unit)) (n 0)
        (let ((name (get unit i)) (label (cat "sb-target-" (tag id))))
          (move offset (cc-find image (cat4 "; " (head unit) "  " (cat4 name "\n(defun " label " ")) (pos offset)))
          (push! defs (two name (node label) (node (head unit))))
          (move id (+ 1 (pos id))) 0)) (progn0))) defs))
(defun sc-reduction ((expr node)) node
  (cond ((iv-arity expr "setq" 2) (two "reduction" (at expr 1) (at expr 2)))
        ((and (or (= (head expr) "let") (= (head expr) "let*")) (= (size expr) 3))
         (let ((step (sc-reduction (at expr 2))))
           (each (at expr 1) (lambda ((v node)) unit
             (require (/= (head v) (get step 0)) "program: shadowed reduction variable")))
           (two "reduction" (at step 0) (iv-bin (head expr) (at expr 1) (at step 1)))))
        (else (fail "program: expected SETQ in reduction"))))
(defun sc-user-loop ((ctx node) (env node) (x node)) str
  (require (and (= (size x) 3) (group? (at x 1)) (= (size (at x 1)) 3)
                (group? (at x 2))) "program: DOTIMES needs a single SETQ reduction")
  (let* ((spec (at x 1)) (step (sc-reduction (at x 2))) (key (get step 0)) (var (head spec))
         (id (sc-var env key)) (inner (copy env)) (i (sc-fresh ctx)) (acc (sc-fresh ctx))
         (stop (sc-expr ctx env (at spec 1) "")))
    (require (and (= (get spec 2) key) (/= var key) (= (size (lookup env key)) 1)
                  (not (dt-uses (at step 1) "setq")) (not (dt-uses (at step 1) "setf"))
                  (not (dt-uses (at step 1) "decf"))) "program: invalid reduction")
    (push! inner (two var (node (dialect-call "iv-num" i)) (node "direct")))
    (push! inner (two key (node acc) (node "direct")))
    (let* ((initial (dialect-binary "at" id "0"))
           (next (sc-expr ctx inner (at step 1) ""))
           (bound (dialect-binary "sp-loop-bound" "s" stop))
           (loop-code (dialect-call "fold" (cat4 (dialect-call i (cat "0 " bound)) " "
                        (dialect-call acc initial) (cat " " (dialect-if "(ci-ok s)" next acc))))))
      (dialect-binary "dl-store" id loop-code))))
; Reuse the interval analysis for calls whose literal arguments prove
; every intermediate fits. Other calls use the boxed ABI of the image.
(defun sc-specialize ((ctx node) (form node)) str
  (let* ((types (at ctx 2)) (standard (dt-infer types (node "") form))
         (v (if (found standard) standard (sr-specialize ctx form))))
    (cond ((= (tag v) "i64") (dialect-call "iv-num" (repl-text (at v 0))))
          ((= (tag v) "bool") (dialect-call "dl-bool" (repl-text (at v 0))))
          (else (sc-call ctx (head form) (sc-args ctx (node "") form ""))))))
(defun sc-program ((image str) (source str) (library bool)) unit
  (let* ((end (cc-find image "\n(cp-main)" 0)) (defs (sc-program-defs image))
         (typed (node "")) (user (node ""))
         (ctx (add (two "program" (iv-num 0) defs) (dt-context user typed "common-lisp"))) (body (node "")) (functions (node ""))
         (forms (read-many source (one "0" (node "common-lisp")) 0 (node "("))))
    (let* ((cursor (iv-num (+ 1 (cc-find image "\n(defun sp-unicode ()" 0))))
           (data (read-one image cursor 0)))
      (push! ctx (at (at (at (at (at data 4) 2) 1) 1) 0)))
    (require (= (skip image (+ end (bytes "\n(cp-main)"))) (bytes image)) "unexpected image tail")
    (each forms (lambda ((x node)) unit
      (when (= (head x) "defun")
        (require (and (> (size x) 3) (group? (at x 2))) "program: invalid DEFUN")
        (let ((name (dialect-name (at x 1))) (params (node "")))
          (require (not (found (lookup defs name))) (cat "program: duplicate function " name))
          (each (at x 2) (lambda ((p node)) unit
            (require (and (not (group? p)) (not (found (lookup params (dialect-name p))))) "program: fixed, unique parameters required")
            (put params (tag p))))
          (let ((id (node (cat "sb-user-" (decimal (size defs))))))
            (push! user (add (two name id (iv-num (size params))) x))
            (push! defs (two name id (node "user"))))))))
    (each forms (lambda ((x node)) unit
      (if (= (head x) "defun") (put functions (sc-form ctx x))
        (let ((expr (sc-expr ctx (node "") x "")))
          (put body (if library
            (dialect-call (dialect-binary "=" "index" (decimal (size body))) expr)
            (dialect-binary "when" "(ci-ok s)" expr)))))))
    (print (slice image 0 end))
    (print "(defun sb-native-revappend ((xs list) (tail list)) list
              (if (endp xs) tail (sb-native-revappend (cdr xs) (cons (car xs) tail))))")
    (each typed (lambda ((fn node)) unit (print (repl-text fn))))
    (print (join functions "\n"))
    (if library
      (print (cat3 "(defun sb-program-call ((s node) (index i64)) node (cond\n"
                   (join body "\n") "\n (else (ci-bad s \"invalid entry index\"))))"))
      (print (cat3 "(let ((s (ci-image))) (cf-init s)\n" (join body "\n")
        "\n (unless (ci-ok s) (error (ci-show (at (at s 5) 1) true 0))))")))))
