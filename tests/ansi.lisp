; Run literal DEFTEST forms from an external ansi-test checkout. Both the
; driver and each compiled test execute under Lispect. No host Lisp evaluates
; inputs. Compare all returned values against the literal expected forms.
(defun ansi-read ((source str)) node
  (let ((p (one "0" (node "common-lisp"))) (out (node "")))
    (while (< (skip source (pos p)) (bytes source))
      (let* ((start (skip source (pos p))) (x (read-one source p 0)))
        (when (= (head x) "deftest")
          (require (>= (size x) 3) "malformed deftest")
          (push! out (one (get x 1) x))))) out))
(defun ansi-print ((v node)) str
  (cond ((= (tag v) "\"") (repl-text v))
        ((= (head v) "vector-literal")
         (if (= (size (at v 1)) 0) "#()" (cat "#" (ansi-print (at v 1)))))
        ((begins (tag v) "#\\") (tag v))
        ((not (group? v)) (dialect-upper (tag v)))
        ((= (size v) 0) "NIL")
        (else (let ((items (node "")))
                (each v (lambda ((a node)) unit (put items (ansi-print a))))
                (cat3 "(" (join items " ") ")")))))
(defun ansi-aux ((text str) (prefix str)) str
  (let ((start (t-find text prefix 0)))
    (require (>= start 0) (cat "missing suite helper " prefix))
    (let ((cursor (one (decimal start) (node "common-lisp"))))
      (read-one text cursor 0) (slice text start (pos cursor)))))
(defun ansi-helpers ((text str) (test str)) str
  (let ((helpers (node "")))
    (each (read-all "random-fixnum random-from-interval") (lambda ((fn node)) unit
      (when (repl-contains test (tag fn))
        (put helpers (ansi-aux (read-file (cat (arg 1) "/auxiliary/random-aux.lsp")) (cat3 "(defun " (tag fn) " "))))))
    (when (or (repl-contains test "my-gcd") (repl-contains test "my-lcm"))
      (let ((gcd-src (read-file (cat (arg 1) "/auxiliary/gcd-aux.lsp"))))
        (put helpers (ansi-aux gcd-src "(defun my-gcd "))
        (put helpers (ansi-aux gcd-src "(defun my-gcd* "))
        (when (repl-contains test "my-lcm") (put helpers (ansi-aux gcd-src "(defun my-lcm ")))))
    (when (repl-contains test "expand-in-current-env")
      (put helpers (ansi-aux text "(defmacro expand-in-current-env ")))
    (when (repl-contains test "notnot-mv")
      (put helpers (ansi-aux text "(defmacro notnot-mv "))
      (put helpers (ansi-aux text "(defun notnot-mv-fn ")))
    (when (repl-contains test "xcons")
      (put helpers (ansi-aux (read-file (cat (arg 1) "/data-and-control-flow/funcall.lsp")) "(defun xcons ")))
    (when (or (repl-contains test "eqt") (repl-contains test "eqlt") (repl-contains test "equalt")
              (repl-contains test "notnot"))
      (put helpers (ansi-aux text "(defun notnot "))
      (each (read-all "eqt eqlt equalt") (lambda ((key node)) unit
        (when (repl-contains test (tag key)) (put helpers (ansi-aux text (cat3 "(defun " (tag key) " ")))))))
    (join helpers "\n")))
; Only evaluate constant arithmetic in read-time expected values. Never
; enable reader evaluation or run the answer in the implementation tested.
(defun ansi-constant ((x node)) i64
  (cond ((integer? (tag x)) (pos x))
        ((or (= (tag x) "call-arguments-limit") (= (tag x) "multiple-values-limit")) 1024)
        ((iv-arity x "1-" 1) (- (ansi-constant (at x 1)) 1))
        ((iv-arity x "1+" 1) (+ 1 (ansi-constant (at x 1))))
        ((iv-arity x "min" 2) (dt-min (ansi-constant (at x 1)) (ansi-constant (at x 2))))
        ((iv-arity x "max" 2) (dt-max (ansi-constant (at x 1)) (ansi-constant (at x 2))))
        (else (error "unsupported read-time expectation") 0)))
(defun ansi-expected ((args node)) str
  (if (and (= (size args) 2) (= (head args) "#."))
    (cat3 "(" (decimal (ansi-constant (at args 1))) ")") (ansi-print args)))
(defun ansi-test ((text str) (file str) (entry node)) unit
  (let* ((x (at entry 0)) (case-id (cat4 file "\t" (tag entry) "\t"))
         (idx (if (= (get x 2) ":notes") 4 2))
         (body (repl-text (at x idx)))
         (src (cat4 (ansi-helpers text body) "\n(prin1 (multiple-value-list " body "))"))
         (expected (ansi-expected (dx-tail x (+ idx 1))))
         (reply (run-process (t-with (t-with (t-with (t-with (two "/usr/bin/timeout" (node "10") (node (arg 0)))
                                  "run") "--lang") "common-lisp") "-") src))
         (actual (get reply 0)) (err (get reply 1)))
    (cond ((= (tag reply) "124") (print (cat case-id "TIMEOUT")))
          ((and (= (tag reply) "0") (= actual expected)) (print (cat case-id "PASS")))
          ((= (tag reply) "0") (print (cat4 case-id "MISMATCH " expected (cat " vs " actual))))
          (else (print (cat3 case-id "ERROR " (slice err 0 (scan err 0 true))))))))
(defun ansi-file ((file str)) unit
  (let ((cases (ansi-read (read-file (cat3 (arg 1) "/" file))))
        (text (read-file (cat (arg 1) "/auxiliary/ansi-aux.lsp"))))
    (each cases (lambda ((entry node)) unit (ansi-test text file entry)))))
(ansi-file (arg 2))
