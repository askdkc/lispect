; Source-to-source compiler for SBCL runtime definitions. The input list
; specifies roots, not their implementations. All callees have to resolve to
; a selected definition or an explicit operation of the image ABI.
(defun sc-units () node
  (read-all "
    (code/list.lisp
      car cdr cadr cdar caar cddr caddr caadr caaar cdaar cddar cdddr cadar cdadr
      caaaar caaadr caaddr cadddr cddddr cdaaar cddaar cdddar caadar
      cadaar cadadr caddar cdaadr cdadar cdaddr cddadr
      cons rplaca rplacd endp first second third fourth fifth sixth seventh eighth ninth tenth rest
      list-length list %make-list make-list append2 copy-list-to copy-alist revappend nreconc
      dotted-nthcdr ldiff tailp acons pairlis butlast nbutlast)
    (code/funutils.lisp identity)
    (code/pred.lisp not streamp)
    (code/target-char.lisp char-code char-int code-char length-1-string-p symbol-with-length-1-name-p
                            standard-char-p %standard-char-p graphic-char-p digit-char-p digit-char
                            alpha-char-p alphanumericp both-case-p upper-case-p lower-case-p char-upcase char-downcase)
    (code/string.lisp char schar string< string> string<= string>= string= string/= string-lessp
                      string-greaterp string-not-lessp string-not-greaterp string-trim string-left-trim string-right-trim)
    (code/seq.lisp list-nreverse)
    (code/numbers.lisp + - * / conjugate numerator denominator 1+ 1- gcd lcm two-arg-lcm
      %ldb %mask-field %dpb %deposit-field byte byte-size byte-position ldb ldb-test mask-field dpb deposit-field)"))
(defun sc-path ((root str) (file str)) str (cat3 root "/" file))
(defun sc-read ((src str) (name str)) node
  (if (or (= name "+") (= name "*"))
    (let* ((posn (cc-find src "(macrolet ((define-arith " 0))
           (p (one (decimal posn) (node "common-lisp")))
           (group (read-one src p 0)) (macro (at (at group 1) 0)) (ctx (one "common-lisp" (iv-num 1000)))
           (form (fold (i 2 (size group)) (v (missing))
                   (if (= (get (at group i) 1) name) (at group i) v))))
      (require (found form) "missing arithmetic macro instantiation")
      (dx-macro ctx macro 0)
      (dx-expand ctx form 0))
    (sc-read-def src name)))
(defun sc-read-def ((src str) (name str)) node
  (let* ((prefix (cat3 "\n(defun " name " ")) (offset (+ 1 (cc-find src prefix 0)))
         (cursor (one (decimal offset) (node "common-lisp"))) (x (read-one src cursor 0)))
    (require (and (= (head x) "defun") (= (get x 1) name) (group? (at x 2))) (cat "invalid source definition " name))
    x))
(defun sc-exports ((root str)) node
  (let* ((file (sc-path root "cold/common-lisp-exports.lisp-expr")) (forms (read-all (read-file file)))
         (out (node "")))
    (require (= (size forms) 1) "invalid SBCL export list")
    (each (at forms 0) (lambda ((sym node)) unit
      (require (= (tag sym) "\"") "expected external symbol")
      (let ((name (lower (get sym 0))))
        (require (not (found (lookup out name))) (cat "duplicate external " name))
        (put out name))))
    out))
(defun sc-id ((ctx node) (name str)) str
  (let ((v (lookup (at ctx 1) name)))
    (require (found v) (cat "unresolved SBCL call: " name)) (get v 0)))
(defun sc-fresh ((ctx node)) str (dialect-fresh ctx))
(defun sc-var ((env node) (name str)) str
  (let ((x (lookup env name)))
    (require (found x) (cat "unbound SBCL variable: " name)) (get x 0)))
(defun sc-pair ((name str) (value str)) str (dialect-call name value))
(defun sc-bind ((ctx node) (env node) (bindings node) (name str) (v str)) str
  (let ((id (sc-fresh ctx)))
    (push! env (one name (node id))) (put bindings (sc-pair id (dialect-call "dl-box" v))) id))
(defun sc-let ((bindings node) (body str) (serial bool)) str
  (if (= (size bindings) 0) body
    (dialect-binary (if serial "let*" "let") (cat3 "(" (join bindings " ") ")") body)))
(defun sc-body ((ctx node) (env node) (x node) (start i64) (exit str)) str
  (let ((code (node "")))
    (fold (i start (size x)) (n 0)
      (let ((f (at x i)))
        (unless (or (= (head f) "declare") (and (= (size code) 0) (= (tag f) "\"") (< (+ 1 i) (size x))))
          (let ((v (sc-expr ctx env f exit)))
            (put code (if (or (= exit "") (= (size code) 0)) v
                        (dialect-if (dialect-binary "sp-running" "s" exit) v "(ci-nil)"))))) 0))
    (cond ((= (size code) 0) "(ci-nil)") ((= (size code) 1) (get code 0))
          (else (dialect-call "progn" (join code " "))))))
; Recognise a single carried value and a unit induction variable.
; Only lower loops without an executable body, mutable bounds or exits.
(defun sc-fold ((ctx node) (env node) (x node)) str
  (let* ((vars (at x 1)) (end (at x 2)) (test (at end 0)))
    (if (and (= (head x) "do") (= (size vars) 2) (= (size end) 2) (= (size test) 3)
             (fold (i 3 (size x)) (ok true) (and ok (= (head (at x i)) "declare"))))
      (let* ((rev (= (head test) "<=")) (counter (at vars (if rev 0 1))) (carry (at vars (if rev 1 0)))
             (k (head counter)) (name (head carry)) (limit (at test 2)))
        (if (and (= (size counter) 3) (= (size carry) 3)
                 (= (get test 1) k) (= (get end 1) name)
                 (iv-arity (at counter 2) (if rev "1-" "1+") 1) (= (get (at counter 2) 1) k)
                 (if rev (and (= (tag limit) "0") (iv-arity (at carry 2) "cons" 2)
                              (= (get (at carry 2) 2) name) (not (group? (at (at carry 2) 1)))
                              (/= (get (at carry 2) 1) k))
                   (and (= (head test) ">=") (iv-arity limit "length" 1) (integer? (get counter 1))
                        (or (= (head (at carry 2)) "two-arg-gcd") (= (head (at carry 2)) "two-arg-lcm")))))
          (let* ((index (sc-fresh ctx)) (acc (sc-fresh ctx)) (scope (copy env))
                 (start (if rev "0" (get counter 1)))
                 (upper (if rev (dialect-call "pos" (sc-expr ctx env (at counter 1) ""))
                            (dialect-call "size" (sc-expr ctx env (at limit 1) ""))))
                 (init (sc-expr ctx env (at carry 1) "")))
            (push! scope (two k (node (dialect-call "iv-num" index)) (node "direct")))
            (push! scope (two name (node acc) (node "direct")))
            (dialect-call "fold" (cat4 (dialect-call index (cat3 start " " upper)) " "
               (dialect-call acc init) (cat " " (sc-expr ctx scope (at carry 2) ""))))) ""))
      "")))
(defun sc-locals ((ctx node) (outer node) (x node) (exit str)) str
  (let* ((vars (at x 1)) (env (copy outer)) (bindings (node "")) (op (head x))
         (serial (or (= op "let*") (= op "do*"))) (iter (or (= op "do") (= op "do*"))))
    (each vars (lambda ((v node)) unit
      (require (and (group? v) (>= (size v) 2) (<= (size v) (if iter 3 2))) "invalid local")
      (sc-bind ctx env bindings (get v 0) (sc-expr ctx (if serial env outer) (at v 1) exit)) (progn0)))
    (if (not iter) (sc-let bindings (sc-body ctx env x 2 exit) serial)
      (let* ((done (sc-fresh ctx)) (end (at x 2)) (steps (node "")) (writes (node ""))
             (test (sc-test ctx env (at end 0) done)) (value (sc-body ctx env end 1 done))
             (body (sc-body ctx env x 3 done)) (active (dialect-binary "sp-running" "s" done)))
        ; DO computes every next value before changing any of the cells.
        (each vars (lambda ((v node)) unit
          (when (= (size v) 3)
            (let* ((next (sc-expr ctx env (at v 2) done)) (tmp (sc-fresh ctx)) (id (sc-var env (get v 0))))
              (unless serial (put steps (sc-pair tmp next)))
              (put writes (dialect-binary "dl-store" id (if serial next tmp)))))))
        (put writes "(ci-nil)")
        (let* ((step (sc-let steps (dialect-call "progn" (join writes " ")) false))
               (advance (dialect-binary "progn" body (dialect-if active step "(ci-nil)")))
               (iteration (dialect-if test (dialect-binary "sp-end" done value) advance)))
          (sc-let bindings
            (dialect-let done "(node \"\")"
              (dialect-binary "progn" (dialect-binary "while" (dialect-binary "and" active "(ci-budget s)") iteration)
                (dialect-binary "ci-arg" done "0"))) serial))))))
(defun sc-test ((ctx node) (env node) (x node) (exit str)) str
  (let ((op (head x)))
    (cond
      ((or (= op "atom") (= op "consp") (= op "not") (= op "null") (= op "endp"))
       (arity x 1)
       (let ((arg (sc-expr ctx env (at x 1) exit)))
         (cond ((= op "atom") (dialect-call "not" (dialect-call "ci-pair" arg)))
               ((= op "consp") (dialect-call "ci-pair" arg))
               ((= op "endp") (dialect-binary "sp-endp" "s" arg))
               (else (dialect-call "ci-null" arg)))))
      ((or (= op "eql") (= op "eq"))
       (arity x 2) (dialect-binary "ci-eql" (sc-expr ctx env (at x 1) exit) (sc-expr ctx env (at x 2) exit)))
      ((or (= op "and") (= op "or"))
       (fold (i 1 (size x)) (prev (if (= op "and") "true" "false"))
         (dialect-binary op prev (sc-test ctx env (at x i) exit))))
      (else (dialect-call "dl-truth" (sc-expr ctx env x exit))))))
(defun sc-cond ((ctx node) (env node) (x node) (exit str)) str
  (let* ((casep (= (head x) "case")) (key (sc-fresh ctx))
         (body (fold (i (if casep 2 1) (size x)) (rest "(ci-nil)")
                 (let* ((clause (at x (- (+ (size x) (if casep 1 0)) i))) (test (at clause 0))
                        (v (sc-body ctx env clause 1 exit)))
                   (require (> (size clause) 1) "single form cond clause")
                   (cond ((or (= (tag test) "t") (and casep (= (tag test) "otherwise"))) v)
                         (casep (dialect-if (dialect-binary "ci-eql" key (sc-expr ctx env test exit)) v rest))
                         (else (dialect-if (sc-test ctx env test exit) v rest)))))))
    (if casep (dialect-let key (sc-expr ctx env (at x 1) exit) body) body)))
(defun sc-args ((ctx node) (env node) (x node) (exit str)) node
  (fold (i 1 (size x)) (args (node "")) (add args (node (sc-expr ctx env (at x i) exit)))))
(defun sc-atom ((env node) (x node)) str
  (let ((name (tag x)))
    (cond ((or (= name "nil") (= name "t")) (dialect-call "node" (dialect-literal name)))
          ((= name "\"") (dialect-call "dl-text" (repl-text x)))
          ((= name "sb-vm:n-positive-fixnum-bits") "(iv-num 62)")
          ((begins name ":") (dialect-binary "ci-keyword" "s" (dialect-literal (slice name 1 (bytes name)))))
          ((= name "10.") "(iv-num 10)")
          ((begins name "#x") (dc-radix name))
          ((begins name "#\\") (dialect-binary "one" "\"char\"" (dialect-call "node" (dialect-literal (dc-character (slice name 2 (bytes name)))))))
          ((integer? name) (dialect-call "iv-num" name))
          (else (let ((v (sc-var env name))) (if (= (size (lookup env name)) 2) v (dialect-binary "at" v "0")))))))
(defun sc-expr ((ctx node) (env node) (x node) (exit str)) str
  (let ((op (head x)))
    (cond
      ((not (group? x)) (sc-atom env x))
      ((= (size x) 0) "(ci-nil)")
      ((= op "collect")
       (let* ((ps (at x 1)) (id (sc-fresh ctx)) (scope (copy env)))
         (require (and (= (size ps) 1) (= (size (at ps 0)) 1)) "unsupported collector")
         (push! scope (one (cat "collector:" (head (at ps 0))) (node id)))
         (dialect-let id "(node \"args\")" (sc-body ctx scope x 2 exit))))
      ((found (lookup env (cat "collector:" op)))
       (let ((id (sc-var env (cat "collector:" op))))
         (require (<= (size x) 2) "unsupported collector call")
         (if (= (size x) 1) (dialect-binary "dl-suffix" id "0")
           (dialect-binary "dl-append" id (sc-expr ctx env (at x 1) exit)))))
      ((and (= (tag ctx) "program") (= op "dotimes")) (sc-user-loop ctx env x))
      ((= op "with-case-info")
       (let* ((ps (at x 1)) (scope (copy env)) (id (sc-fresh ctx)) (code (sc-expr ctx env (at ps 0) exit))
              (fallback (if (= (size ps) 5) (sc-expr ctx env (at ps 4) exit) "(ci-nil)")))
         (require (or (= (size ps) 3) (and (= (size ps) 5) (= (get ps 3) ":miss-value"))) "unsupported case data")
         (push! scope (two (get ps 1) (node "(iv-num 0)") (node "direct")))
         (push! scope (two (get ps 2) (node id) (node "direct")))
         (dialect-let id (dialect-binary "sp-case-info" "s" code)
           (dialect-if (dialect-call "ci-null" id) fallback (sc-body ctx scope x 2 exit)))))
      ((= op "do-rest-arg")
       ; A reduction over the incoming argument vector can keep its
       ; accumulator in a Lispect fold. No &rest list is allocated.
       (let* ((spec (at x 1)) (var (at (at spec 0) 0)) (vs (sc-expr ctx env (at spec 1) exit))
              (update (at x 2)) (dest (get update 1)) (rhs (at update 2))
              (i (sc-fresh ctx)) (acc (sc-fresh ctx)) (scope (copy env)))
         (require (and (= (size x) 3) (= (size spec) 4)
                       (or (= (head update) "setq") (= (head update) "setf"))
                       (= (get spec 3) dest) (= (size rhs) 3) (= (get rhs 1) dest)
                       (= (get rhs 2) (tag var)) (integer? (get spec 2))) "unsupported rest iteration")
         (push! scope (two dest (node acc) (node "direct")))
         (push! scope (two (tag var) (node (dialect-binary "at" vs i)) (node "direct")))
         (dialect-call "fold"
           (cat4 (dialect-call i (cat3 (get spec 2) " " (dialect-call "size" vs))) " "
                 (dialect-call acc (sc-expr ctx env (at spec 3) exit))
                 (cat " " (sc-expr ctx scope rhs exit))))))
      ((and (= (tag ctx) "program") (group? x) (found (lookup (at (at ctx 2) 0) op))
            (fold (i 1 (size x)) (ok true) (and ok (integer? (get x i)))))
       (sc-specialize ctx x))
      ((= op "progn") (sc-body ctx env x 1 exit))
      ((= op "quote")
       (arity x 1) (if (= (size (at x 1)) 0)
          (if (group? (at x 1)) "(ci-nil)" (dialect-binary "cr-atom" "s" (dialect-literal (get x 1))))
          (error-str "unsupported quotation")))
      ((or (= op "let") (= op "let*") (= op "do") (= op "do*"))
       (let ((fast (if (= op "do") (sc-fold ctx env x) "")))
         (if (= fast "") (sc-locals ctx env x exit) fast)))
      ((or (= op "if") (= op "when") (= op "unless"))
       (let ((test (sc-test ctx env (at x 1) exit)))
         (if (= op "if")
           (dialect-if test (sc-expr ctx env (at x 2) exit) (sc-body ctx env x 3 exit))
           (dialect-if (if (= op "when") test (dialect-call "not" test)) (sc-body ctx env x 2 exit) "(ci-nil)"))))
      ((or (= op "case") (= op "cond")) (sc-cond ctx env x exit))
      ((or (= op "truly-the") (= op "the"))
       (let ((v (sc-expr ctx env (at x 2) exit)))
         (if (= op "truly-the") v (dialect-call "sp-check" (cat4 "s " v " " (dialect-literal (get x 1)))))))
      ((= op "typep") (arity x 2)
       (let ((ty (at (at x 2) 1)))
         (dialect-call "sp-typep" (cat4 "s " (sc-expr ctx env (at x 1) exit) " " (dialect-literal (repl-text ty))))))
      ((or (= op "and") (= op "or"))
       (fold (i 1 (size x)) (rest (if (= op "and") "(ci-yes)" "(ci-nil)"))
         (let* ((val (sc-expr ctx env (at x (- (size x) i)) exit)) (id (sc-fresh ctx)))
           (if (= i 1) val
             (dialect-let id val (dialect-if (dialect-call "dl-truth" id)
                (if (= op "and") rest id) (if (= op "and") id rest)))))))
      ((= op "return")
       (require (/= exit "") "return outside a local loop")
       (dialect-binary "sp-end" exit (sc-body ctx env x 1 exit)))
      ((or (= op "setf") (= op "setq") (= op "decf"))
       (arity x 2)
       (let* ((p (at x 1)) (v (sc-expr ctx env (at x 2) exit)))
         (cond ((iv-arity p "cdr" 1) (dialect-call "sp-setcdr" (cat4 "s " (sc-expr ctx env (at p 1) exit) " " v)))
               ((not (group? p))
                (let ((id (sc-var env (tag p))))
                  (dialect-binary "dl-store" id
                    (if (= op "decf") (dialect-binary "dl-sub" (dialect-binary "at" id "0") v) v))))
               (else (error-str "unsupported setf place")))))
      ((= op "multiple-value-bind")
       (let* ((values (sc-fresh ctx)) (scope (copy env)) (bindings (node "")) (ps (at x 1)))
         (fold (i 0 (size ps)) (k 0)
           (sc-bind ctx scope bindings (get ps i) (dialect-binary "ci-arg" values (decimal i))) 0)
         (dialect-let values (dialect-call "dl-values" (sc-expr ctx env (at x 2) exit))
           (sc-let bindings (sc-body ctx scope x 3 exit) false))))
      (else (sc-call ctx op (sc-args ctx env x exit))))))
(defun error-str ((msg str)) str (error msg) "")


(defun sc-call ((ctx node) (op str) (args node)) str
  (let* ((n (size args)) (x (if (> n 0) (get args 0) "")) (vs (join args " "))
         (a (cat "s " vs)) (str (dialect-literal op)))
    (cond
      ((and (= (tag ctx) "program") (= n 2) (or (= op "+") (= op "-") (= op "*") (= op "/")))
       (dialect-call "sp-binary" (cat4 "s " str " " vs)))
      ((and (= (tag ctx) "program") (found (lookup (at ctx 1) op)))
       (let ((entry (lookup (at ctx 1) op)))
         (require (not (begins op "%")) "program: internal SBCL routine")
         (dialect-call (get entry 0) (cat "s " (dc-pack args "args")))))
      ((and (= (tag ctx) "program")
            (or (= op "print") (= op "prin1") (= op "princ") (= op "terpri") (= op "reverse")
                (= op "nreverse") (= op "mod") (= op "rem") (= op "expt") (= op "vector") (= op "aref")))
       (dialect-call "sp-primitive" (cat4 "s " str " " (dc-pack args "args"))))
      ((dc-accessor? op)
       (require (= n 1) "accessor arity")
       (fold (i 2 (bytes op)) (v x)
         (dialect-call "sp-part" (cat3 "s " v (if (= (byte-at op (- (bytes op) i)) 97) " 0" " 1")))))
      ((or (= op "+") (= op "-") (= op "*") (= op "/"))
       (require (or (= n 1) (= n 2)) "primitive arithmetic arity")
       (dialect-call (if (= n 1) "sp-unary" "sp-binary") (cat4 "s " str " " vs)))
      ((= op "values") (dc-pack args "values"))
      ((= op "cons") (dialect-call "dl-pair" vs))
      ((= op "list") (if (= n 1) (dialect-call "ci-one" x) (dialect-binary "dl-suffix" (dc-pack args "args") "0")))
      ((= op "endp") (dialect-call "dl-bool" (dialect-call "sp-endp" a)))
      ((or (= op "rplaca") (= op "rplacd"))
       (dialect-call "sp-mutate" (cat a (if (= op "rplaca") " 0" " 1"))))
      ((= op "not") (dialect-call "dl-bool" (dialect-call "ci-null" x)))
      ((or (= op "eq") (= op "eql")) (dialect-call "dl-bool" (dialect-call "ci-eql" vs)))
      ((= op "consp") (dialect-call "dl-bool" (dialect-call "ci-pair" x)))
      ((= op "characterp") (dialect-call "dl-bool" (dialect-binary "=" (dialect-call "tag" x) "\"char\"")))
      ((= op "fast-&rest-nth") (dialect-call "sp-rest-ref" a))
      ((= op "length") (dialect-call "sp-length" a))
      ((= op "error") (dialect-call "ci-error" (cat "s \"simple-error\" " (dialect-call "cp-text" x))))
      ((= op "two-arg-gcd") (dialect-call "sp-gcd2" a))
      ((= op "fixnump") (dialect-call "dl-bool" (dialect-call "integer?" (dialect-call "tag" x))))
      ((= op "sb-bignum::ldb-bignum=>fixnum") (dialect-call "sp-load-field" a))
      ((= op "ucd-general-category") (dialect-call "sp-category" a))
      ((or (= op "char") (= op "schar")) (dialect-call "sp-char" a))
      ((= op "aref") (dialect-call "cf-index" a))
      ((= op "generic-string-trim") (dialect-call "sp-trim" a))
      ((and (begins op "string") (= (peek op (- (bytes op) 1)) 42))
       (dialect-call "sp-string-order" (cat4 "s " (dialect-literal (slice op 0 (- (bytes op) 1))) " " vs)))
      ((= op "ucd-decimal-digit") (dialect-call "sp-ucd-digit" a))
      ((= op "code-char") (dialect-call "ca-char" a))
      ((= op "char-code") (dialect-call "sp-char-code" a))
      ((or (= op "numerator") (= op "denominator"))
       (dialect-call "sp-fraction" (cat a (if (= op "numerator") " true" " false"))))
      ((or (= op "byte") (= op "byte-size") (= op "byte-position") (= op "ldb") (= op "ldb-test")
           (= op "mask-field") (= op "dpb") (= op "deposit-field"))
       (dialect-call "sp-byte-op" (cat4 "s " str " " (dc-pack args "args"))))
      ((or (= op "logior") (= op "logand") (= op "lognot")) (dialect-call "sp-logic" (cat4 "s " str " " (dc-pack args "args"))))
      ((or (= op "1-") (= op "1+")) (dialect-call "sp-inc" (cat a (if (= op "1-") " false" " true"))))
      ((or (= op ">") (= op "<") (= op ">=") (= op "<=") (= op "="))
       (dialect-call "sp-compare" (cat4 "s " str " " (dc-pack args "args"))))
      ((or (= op "ash") (= op "abs") (= op "plusp") (= op "minusp") (= op "zerop")
           (= op "complexp") (= op "complex") (= op "realpart") (= op "imagpart") (= op "truncate")
           (= op "symbol-name") (= op "copy-list") (= op "+") (= op "-") (= op "*"))
       (dialect-call "sp-primitive" (cat4 "s " str " " (dc-pack args "args"))))
      (else (dialect-call (sc-id ctx op) (cat "s " (dc-pack args "args")))))))
(defun sc-param ((ctx node) (env node) (bindings node) (name str) (value str) (source node)) unit
  (if (and (not (dt-uses source "do-rest-arg")) (or (dt-uses source "setq") (dt-uses source "decf") (dt-uses source "setf")))
    (progn (sc-bind ctx env bindings name value) (progn0))
    (let ((id (sc-fresh ctx)))
      (put bindings (sc-pair id value)) (push! env (two name (node id) (node "direct"))))))
(defun sc-form ((ctx node) (x node)) str
  (let* ((op (get x 1)) (ps (at x 2)) (env (node "")) (bindings (node ""))
         (required (iv-num 0)) (count (iv-num 0)) (mode (node "arg")) (keys (node "")))
    (each ps (lambda ((param node)) unit
      (let ((k (tag param)) (index (tag count)))
        (cond ((or (= k "&optional") (= k "&rest") (= k "&key")) (set-tag! mode k))
              ((= (tag mode) "&rest")
               (sc-param ctx env bindings k
                 (if (or (dt-uses x "do-rest-arg") (dt-uses x "fast-&rest-nth"))
                   (dialect-binary "sp-args" "args" index)
                   (dialect-binary "dl-suffix" "args" index)) x))
              ((= (tag mode) "&key")
               (let* ((name (if (group? param) (head param) k))
                      (default (if (group? param) (sc-expr ctx env (at param 1) "") "(ci-nil)")))
                 (put keys name)
                 (sc-param ctx env bindings name
                   (dialect-call "ci-opt" (cat4 "args " index " " (cat3 (dialect-literal name) " " default))) x)))
              (else
                (let* ((optional (= (tag mode) "&optional")) (name (if (group? param) (get param 0) k))
                       (raw (dialect-binary "at" "args" index))
                       (value (if optional
                         (dialect-if (dialect-binary "<" index "(size args)") raw
                           (if (group? param) (sc-expr ctx env (at param 1) "") "(ci-nil)")) raw)))
                  (unless optional (move required (+ 1 (pos required))))
                  (sc-param ctx env bindings name value x)
                  (move count (+ 1 (pos count)))))))))
    (let* ((tail (if (or (= (tag mode) "&rest") (= (tag mode) "&key")) "-1" (tag count)))
           (validate (or (> (size keys) 0) (= op "gcd") (= op "lcm") (= op "%make-list")
                         (= op "digit-char-p") (= op "digit-char")))
           (check (cat4 (if validate "(sp-valid s args " "(sp-arity s args ") (dialect-literal op) " "
                         (cat4 (tag required) " " tail
                            (if validate (cat3 " " (dialect-literal (join keys " ")) ")") ")"))))
           (body (if (and (= (size x) 6) (= (get x 4) "#."))
                    (let ((form (at x 5)))
                      ; The image has no SBCL VOPs. Select the portable branch.
                      (require (and (iv-arity form "if" 3) (= (head (at form 1)) "gethash")
                                    (= (get (at form 1) 2) "sb-c::*backend-template-names*")
                                    (iv-arity (at form 3) "quote" 1)) "unsupported read-time conditional")
                      (sc-expr ctx env (at (at form 3) 1) ""))
                    (sc-body ctx env x 3 ""))))
      (cat4 "(defun " (sc-id ctx op) " ((s node) (args node)) node\n  "
        (cat (dialect-if check (sc-let bindings body true) "(ci-nil)") ")\n")))))
; Generate a logarithmic index dispatch without dispatching on source strings.
(defun sc-switch ((defs node) (lo i64) (hi i64)) str
  (if (= (+ 1 lo) hi) (dialect-call (get (at defs lo) 0) "s args")
    (let ((mid (/ (+ lo hi) 2)))
      (dialect-if (dialect-binary "<" "id" (decimal mid))
        (sc-switch defs lo mid) (sc-switch defs mid hi)))))
(defun sc-mix ((root str)) str
  ; The unsigned 32-bit assignments in hopscotch_hmix truncate after
  ; each operation. Keys supplied by the Lispect image are untagged.
  (let* ((src (read-file (sc-path root "runtime/hopscotch.c")))
         (code (cc-between src "uint32_t hopscotch_hmix(uword_t key)" "}"))
         (p (cc-tokens code)) (bindings (node "")) (current (node "h0")))
    (each (cc-tokens "{ uint32_t h = key >> N_LOWTAG_BITS ;") (lambda ((x node)) unit (cc-expect p (tag x))))
    (put bindings "(h0 (logand key 4294967295))")
    (while (/= (cc-look p) "return")
      (cc-expect p "h")
      (let* ((op (cc-take p)) (id (cat "h" (decimal (size bindings)))) (v (tag current))
             (rhs (cond
               ((= op "^")
                (cc-expect p "=") (cc-expect p "h") (cc-expect p ">>")
                (dialect-binary "logxor" v (dialect-binary "shr" v (decimal (cc-number (cc-take p))))))
               ((= op "*")
                (cc-expect p "=")
                (dialect-binary "logand" (dialect-binary "*" v (decimal (cc-number (cc-take p)))) "4294967295"))
               (else (error-str "unsupported hash operation")))))
        (cc-expect p ";") (put bindings (sc-pair id rhs)) (set-tag! current id)))
    (cc-expect p "return") (cc-expect p "h") (cc-expect p ";")
    (require (= (cc-look p) "") "trailing hash operation")
    (cat3 "(defun sp-hmix ((key i64)) i64 " (sc-let bindings (tag current) true) ")")))
; Keep closures and macro definitions in the dynamic part of the image.
; Extract only the complete named form, preserving reader syntax. The
; compiler never executes #. or loads a host Common Lisp.
; Port SBCL's COMPILE entry point. BINDING* in this function binds
; the timing sample followed by the three results of compilation.
; Keep the actual compile decision, lexical conversion and name installation.
; Discard only the profiling sample. The image always supports interpreted
; functions and does not expose SBCL's arenas.
(defun sc-compile-entry ((text str)) str
  (let* ((a (cc-replace text "#+(or sb-eval sb-fasteval)" ""))
         (b (cc-replace a "sb-pcl::generic-function-p" "compiler-generic-p"))
         (src (cc-replace b "sb-vm:without-arena" "progn"))
         (x (read-one src (one "0" (node "common-lisp")) 0))
         (bind (at x 4)) (specs (at bind 1)) (target (at specs 1)))
    (require (and (= (size x) 5) (iv-arity bind "binding*" 3) (= (size specs) 2)
                  (= (head (at (at specs 0) 1)) "get-thread-virtual-time")
                  (= (head (at bind 2)) "accumulate-compiler-time")
                  (= (size (at target 0)) 3) (= (head (at bind 3)) "values"))
             "unrecognized SBCL COMPILE entry")
    (set-at! x 4 (add (iv-bin "multiple-value-bind" (at target 0) (at target 1)) (at bind 3)))
    (repl-text x)))
(defun sc-image-library ((root str)) str
  (let ((out (node "")))
    (each (read-all "
      (code/list.lisp defmacro apply-key satisfies-the-test nsublis-macro)
      (code/list.lisp defun tree-equal-test tree-equal-test-not tree-equal-eql tree-equal
                      subst-if subst-if-not nsubst nsubst-if nsubst-if-not nsublis)
      (code/funutils.lisp defun constantly complement)
      (compiler/main.lisp defun compile compile-file-pathname)")
      (lambda ((row node)) unit
        (let ((src (read-file (sc-path root (head row)))))
          (fold (i 2 (size row)) (unused 0)
            (let* ((prefix (cat4 "\n(" (get row 1) " " (cat (get row i) " ")))
                   (j (+ 1 (cc-find src prefix 0))) (p (one (decimal j) (node "common-lisp")))
                   (x (read-one src p 0)))
              (require (and (= (head x) (get row 1)) (= (get x 1) (get row i))) "bad image form")
              (let ((raw (slice src j (pos p))))
                (put out (if (= (get row i) "compile") (sc-compile-entry raw) raw))) 0)) (progn0))))
    (join out "\n")))

; Compile the destructuring signatures of SBCL's Common Lisp IR1
; translators. Read the lambda list alone: never evaluate reader code
; in the implementation bodies or activate a host Common Lisp image.
(defun sc-ir1-signature ((source str) (op str)) str
  (let* ((prefix (cat "\n(def-ir1-translator " op))
         (posn (+ (cc-find source prefix 0) (bytes prefix)))
         (cursor (one (decimal posn) (node "common-lisp")))
         (header (read-one source cursor 0)) (params (at header 0))
         (required (iv-num 0)) (maximum (iv-num 0)) (mode (node "required")))
    (require (and (delimiter (peek source posn)) (group? params)
                  (>= (size header) 4) (= (get header 1) "start") (= (get header 2) "next"))
             (cat "unknown IR1 convention " op))
    (each params (lambda ((param node)) unit
      (let ((name (tag param)))
        (cond ((= name "&whole") (set-tag! mode "whole"))
              ((= (tag mode) "whole") (set-tag! mode "required"))
              ((= name "&optional") (set-tag! mode "optional"))
              ((or (= name "&rest") (= name "&body")) (set-tag! mode "rest") (move maximum -1))
              ((= (tag mode) "rest") (set-tag! mode "done"))
              (else
               (require (and (not (begins name "&")) (/= (tag mode) "done")) "invalid IR1 parameters")
               (when (= (tag mode) "required") (move required (+ 1 (pos required))))
               (move maximum (+ 1 (pos maximum))))))))
    (cat4 "    ((= op " (dialect-literal op) ") "
      (cat (dialect-call "sn-arity" (cat4 "args " (tag required) " " (tag maximum))) ")"))))
(defun sc-ir1-emit ((root str)) unit
  (let ((rules (node "")))
    (each (read-all "
       (compiler/ir1-translators.lisp progn if block return-from tagbody go eval-when
         macrolet symbol-macrolet quote function let let* locally flet labels the setq
         throw catch unwind-protect multiple-value-call multiple-value-prog1)
       (compiler/ir2tran.lisp progv)
       (compiler/ltv.lisp load-time-value)")
      (lambda ((row node)) unit
        (let ((src (read-file (sc-path root (head row)))))
          (fold (i 1 (size row)) (unused 0)
            (put rules (sc-ir1-signature src (get row i))) 0) (progn0))))
    (require (= (size rules) 25) "incomplete Common Lisp special operator table")
    (print (cat3 "(defun sp-valid-operands ((op str) (args node)) bool\n  (cond\n"
                 (join rules "\n") "\n    (else true)))"))))

; Translate the actual string vectors used by SBCL FORMAT ~R. Retain
; NIL entries as empty strings, since the tens/ones selectors do not
; output anything for those indexes.
(defun sc-format-tables ((root str)) unit
  (let ((src (read-file (sc-path root "code/target-format.lisp"))))
    (each (read-all "(cardinal-ones .cardinal-ones. 10)
                     (cardinal-teens +cardinal-teens+ 10)
                     (cardinal-tens +cardinal-tens+ 10)
                     (cardinal-periods .cardinal-periods. 22)
                     (ordinal-ones .ordinal-ones. 10)
                     (ordinal-tens .ordinal-tens. 10)")
      (lambda ((row node)) unit
        (let* ((idx (cc-find src "#(" (cc-find src (get row 1) 0)))
               (literal (read-one src (one (decimal idx) (node "common-lisp")) 0))
               (data (at literal 1))
               (parts (node "")))
          (require (and (= (head literal) "vector-literal") (= (size data) (pos (at row 2))))
                   (cat "unexpected FORMAT table " (head row)))
          (fold (i 0 (size data)) (unused 0)
            (let* ((v (at data i)) (word (if (= (tag v) "nil") "" (get v 0))))
              (require (or (= (tag v) "nil") (= (tag v) "\"")) "invalid FORMAT word")
              (put parts (cat4 "((= n " (decimal i) ") " (cat (dialect-literal word) ")"))) 0))
          (print (cat4 "(defun sp-" (head row) " ((n i64)) str (cond "
                    (cat (join parts " ") " (else \"\")))"))))))))


; Decode BOOLE selectors from the source, rather than using their truth
; table bit patterns as external symbol values.
(defun sc-boole-names ((forms node)) node
  (let ((names (node "")))
    (each forms (lambda ((form node)) unit
      (when (and (= (head form) "defconstant") (begins (get form 1) "boole-"))
        (require (= (pos (at form 2)) (size names)) "non-contiguous BOOLE selectors")
        (put names (get form 1)))))
    (require (= (size names) 16) "incomplete BOOLE selectors") names))
(defun sc-host-identity ((root str)) unit
  (let* ((src (read-file (sc-path root "code/misc.lisp")))
         (type (sc-read-def src "lisp-implementation-type"))
         (version (sc-read-def src "lisp-implementation-version"))
         (identity (cc-between (read-file "compiler/lispect.lisp") "\"-V\")) (print \"lispect " "\")")))
    (require (and (= (get (at type 3) 0) "SBCL") (= (size (at version 2)) 0)
                  (= (head (at version (- (size version) 1))) "lisp-implementation-version"))
             "unsupported host identity definition")
    (print "(defun sp-implementation-type () str \"Lispect\")")
    (print (cat3 "(defun sp-implementation-version () str " (dialect-literal identity) ")"))))
(defun sc-early-constants ((root str)) unit
  (let* ((early (read-file (sc-path root "code/early-constants.lisp")))
         (start (cc-find early "'(" (cc-find early "(defconstant-eqx lambda-list-keywords" 0)))
         (keywords (at (read-one early (iv-num start) 0) 1))
         (clock (read-file (sc-path root "code/early-time.lisp")))
         (where (cc-find clock "#+64-bit" (cc-find clock "(defconstant internal-time-units-per-second" 0)))
         (ops (sc-boole-names (read-all early)))
         (epoch (read-one clock (iv-num (cc-find clock "(defconstant unix-to-universal-time " 0)) 0))
         (ticks (read-one clock (iv-num (+ where 8)) 0)) (keys (node "")))
    (each keywords (lambda ((key node)) unit (put keys (tag key))))
    (require (and (= (size keys) 9) (integer? (get epoch 2)) (integer? (tag ticks))
                  (> (pos ticks) 0) (= (rem 1000000000 (pos ticks)) 0)) "unknown early constants")
    (print (cat3 "(defun sp-epoch () i64 " (get epoch 2) ")"))
    (print (cat3 "(defun sp-boole-names () str " (dialect-literal (join ops " ")) ")"))
    (print (cat3 "(defun sp-lambda-keys () str " (dialect-literal (join keys " ")) ")"))
    (print (cat3 "(defun sp-ticks () i64 " (tag ticks) ")"))))
(defun sc-build ((root str) (units node)) unit
  (let* ((exports (sc-exports root)) (defs (node "")) (functions (node "")) (install (node ""))
         (ctx (two "compiler" (iv-num 0) defs)))
    (each units (lambda ((unit node)) unit
      (let ((file (head unit)))
        (fold (i 1 (size unit)) (n 0)
          (let ((name (get unit i)) (id (cat "sb-target-" (decimal (size defs)))))
            (require (not (found (lookup defs name))) (cat "duplicate definition " name))
            (push! defs (two name (node id) (node file))) 0)) (progn0))))
    (require (> (size defs) 0) "empty compilation unit")
    (each units (lambda ((unit node)) unit
      (let* ((file (head unit)) (src (read-file (sc-path root file))))
        (fold (i 1 (size unit)) (n 0)
          (let* ((name (get unit i)) (def (sc-read src name)) (code (sc-form ctx def)))
            (put functions (cat4 "; " file "  " (cat3 name "\n" code)))
            (when (found (lookup exports name))
              (put install (cat4 "  (ci-put (at s 18) " (dialect-literal name) " (one \"sbcl\" "
                (cat3 "(iv-num " (decimal (- (size functions) 1)) ")))")))) 0)) (progn0))))
    (print "; Generated by compiler/sbcl/convert.lisp from SBCL. See compiler/sbcl/COPYING.")
    (print "; Derived from CMUCL, Carnegie Mellon University. No warranty.")
    (print (cat3 "(defun ci-builtins () str " (dialect-literal (join exports " ")) ")"))
    (print (cat3 "(defun sp-library () str " (dialect-literal (sc-image-library root)) ")"))
    (let* ((src (read-file (sc-path root "../tools-for-build/ucd.lisp")))
           (form (sc-source-defun src "ordered-ranges-member")))
      (print (cat3 "(defun sp-range-source () str " (dialect-literal form) ")")))
    (sc-host-identity root)
    (sc-early-constants root)
    (sc-ir1-emit root)
    (sc-format-tables root)
    (print (sc-mix root))
    (su-emit root)
    (print (join functions "\n"))
    (let ((rev (lookup defs "list-nreverse")))
      (when (found rev)
        (print (cat3 "(defun sp-list-nreverse ((s node) (args node)) node " (dialect-call (get rev 0) "s args") ")"))))
    (let ((fields (node "")))
      (each (read-all "%ldb %dpb %mask-field %deposit-field") (lambda ((name node)) unit
        (let ((entry (lookup defs (tag name))))
          (when (found entry)
            (let ((op (slice (tag name) 1 (bytes (tag name)))))
              (put fields (cat4 "(" (if (= op "ldb") "(or (= op \"ldb\") (= op \"ldb-test\"))"
                                       (dialect-binary "=" "op" (dialect-literal op))) " "
                            (cat (dialect-call (get entry 0) "s params") ")"))))))))
      (print (cat3 "(defun sp-field ((s node) (op str) (params node)) node\n  (cond "
                   (join fields "\n    ") "\n    (else (ci-unsupported s op))))")))
    (print (cat3 "(defun sp-install ((s node)) unit\n" (join install "\n") "\n  (progn0))"))
    (print (cat3 "(defun sp-dispatch ((s node) (id i64) (args node)) node\n  "
                  (sc-switch defs 0 (size defs)) ")"))))

; Translate the ARM64 clauses in SB-VM's DEFENUM declarations.
; Match the known start expression structurally, without executing #.
(defun sc-vm-feature ((test str)) bool
  (let* ((name (slice test 2 (bytes test))) (available (or (= name "64-bit") (= name "sb-unicode") (= name "sb-simd-pack"))))
    (require (or available (begins name "sb-simd-pack")) (cat "unknown VM feature " name))
    (= (= (byte-at test 1) 43) available)))
(defun sc-vm-rows ((root str)) node
  (let* ((src (read-file (sc-path root "compiler/generic/early-objdef.lisp")))
         (arm (cc-find src "#+(and 64-bit (not ppc64))" 0))
         (low (read-one src (iv-num (cc-find src "(defenum ()" arm)) 0))
         (unbound (read-one src (iv-num (cc-find src "(defconstant unbound-marker-widetag" arm)) 0))
         (wide (read-one src (iv-num (cc-find src "(defenum (" (cc-find src "(defconstant widetag-spacing" arm))) 0))
         (spec (at wide 1)) (rows (node "tags")) (names (node "")) (skip-next (iv-num 0)))
    (require (and (= (size low) 18) (= (get low 3) "other-immediate-0-lowtag")
                  (= (get low 9) "list-pointer-lowtag") (= (get low 17) "other-pointer-lowtag")
                  (= (repl-text spec) "(:start #. (+ (ash 1 n-lowtag-bits) other-immediate-0-lowtag) :step 4)"))
             "unexpected SBCL lowtag or widetag sequence")
    (fold (i 2 (size wide)) (unused 0)
      (let ((token (get wide i)))
        (cond ((or (begins token "#+") (begins token "#-"))
               (move skip-next (if (sc-vm-feature token) 0 1)))
              ((= (pos skip-next) 1) (move skip-next 0))
              (else (put names token)))) 0)
    (require (and (= (size names) 60) (= (pos skip-next) 0)) "incomplete widetag sequence")
    (fold (i 2 (size low)) (unused 0)
      (push! rows (one (get low i) (iv-num (- i 2)))) 0)
    (push! rows (one (get unbound 1) (at unbound 2)))
    (fold (i 0 (size names)) (unused 0)
      (push! rows (one (get names i) (iv-num (+ 17 (* (pos (at spec 4)) i))))) 0)
    rows))
(defun sc-vm-tags ((root str)) unit
  (print "; Generated from src/compiler/generic/early-objdef.lisp. See compiler/sbcl/COPYING.")
  (each (sc-vm-rows root) (lambda ((row node)) unit
    (print (repl-text (two "(" (node (tag row)) (at row 0)))))))
 ; Extract exact top-level definitions for small differential probes.
; Keep reader syntax intact. No host Lisp is executed by the converter.
(defun sc-source-defun ((src str) (name str)) str
  (let* ((prefix (cat "\n(defun " name))
         (start (+ 1 (cc-find src prefix 0)))
         (cursor (one (decimal start) (node "common-lisp")))
         (form (read-one src cursor 0)))
    (require (and (= (head form) "defun") (= (get form 1) name))
             (cat "wrong source declaration " name))
    (slice src start (pos cursor))))
(defun sc-probe-source ((src str)) unit
  (let ((forms (node "definitions")))
    (fold (i 2 (argc)) (n 0)
      (put forms (sc-source-defun src (arg i))) 0)
    (print ";;;; Derived from SBCL. See compiler/sbcl/COPYING and CREDITS.")
    (print (join forms "\n"))))
(cond
  ((and (>= (argc) 3) (= (arg 0) "--defuns")) (sc-probe-source (read-file (arg 1))))
  ((and (= (argc) 2) (= (arg 0) "--gc-tables")) (ep-gc-tables (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-array")) (ep-array (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--primitive-objects")) (ep-objects (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--layout-ids")) (ep-layout-ids (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-errors")) (ep-errors (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-types")) (ep-types (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-neon")) (ep-neon (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-system")) (ep-system (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-memory")) (ep-memory (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-intrinsics")) (ep-intrinsics (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-routines")) (ep-master (arg 1)))
  ((and (= (argc) 2) (= (arg 0) "--arm64-sap")) (ep-sap (read-file (sc-path (arg 1) "compiler/arm64/sap.lisp"))))
  ((and (= (argc) 2) (= (arg 0) "--arm64-binops")) (ep-binops (read-file (sc-path (arg 1) "compiler/arm64/arith.lisp"))))
  ((and (= (argc) 2) (= (arg 0) "--arm64-emitters")) (ep-port (read-file (sc-path (arg 1) "compiler/arm64/insts.lisp"))))
  ((and (= (argc) 2) (= (arg 0) "--tags")) (sc-vm-tags (arg 1)))
  ((and (= (argc) 3) (or (= (arg 0) "--program") (= (arg 0) "--library")))
   (sc-program (read-file (arg 1)) (read-file (arg 2)) (= (arg 0) "--library")))
  ((or (= (argc) 1) (= (argc) 2)) (sc-build (arg 0) (if (> (argc) 1) (read-all (read-file (arg 1))) (sc-units))))
  (else (error "usage: lispect-sbcl SRC [UNITS] | --defuns SOURCE NAME... | --tags SRC | --arm64-emitters SRC | --arm64-binops SRC | --arm64-sap SRC | --arm64-routines SRC | --arm64-intrinsics SRC | --arm64-memory SRC | --arm64-system SRC | --arm64-neon SRC | --arm64-types SRC | --arm64-errors SRC | --layout-ids SRC | --primitive-objects SRC | --arm64-array SRC | --gc-tables SRC | --program|--library IMAGE.lisp PROGRAM.cl")))
