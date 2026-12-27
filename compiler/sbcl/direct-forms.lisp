; Reuse the existing source reader. Keep literal case, reader macros,
; declarations and comments byte for byte, including the original body.
; Stop at a reader delimiter. NIL-VALUE, for example, follows
; NIL-VALUE-OFFSET in the same source. DEFSTRUCT permits either NAME
; or (NAME ...), with arbitrary whitespace following the name.
(defun direct-named ((src str) (prefix str) (name str) (structure bool)) i64
  (let* ((start (iv-num 0)) (n (bytes name)) (done (missing))
         (needle (if structure prefix (cat prefix name))))
    (while (not (found done))
      (let* ((at0 (cc-find src needle (pos start)))
             (p (+ at0 (bytes prefix))) (i (if (and structure (= (peek src p) 40)) (+ p 1) p)))
        (if (and (< (+ i n) (bytes src)) (= (slice src i (+ i n)) name)
                 (delimiter (peek src (+ i n))))
          (move done at0)
          (move start p))))
    (pos done)))
; Match a source invocation by its operator at the beginning of a line.
; Return the original reader conditionals and the entire argument list.
(defun direct-call ((src str) (name str)) str
  (let* ((start (+ 1 (cc-find src (cat3 "\n(" name " ") 0)))
         (cursor (one (decimal start) (node "common-lisp")))
         (form (read-one src cursor 0)))
    (require (= (head form) name) (cat "unexpected source form " name))
    (slice src start (pos cursor))))
; Keep both consecutive alternatives. Only the configured CL reader
; may decide which branch is present in the target.
(defun direct-conditional ((src str) (feature str) (minus bool)) str
  (let* ((start (+ 1 (cc-find src (cat3 (if minus "\n#-" "\n#+") feature "\n") 0)))
         (cursor (one (decimal (+ start (+ 2 (bytes feature)))) (node "common-lisp")))
         (positive (read-one src cursor 0)) (other (skip src (pos cursor)))
         (end (+ other (+ 2 (bytes feature)))))
    (require (and (found positive) (< end (bytes src))
                  (= (slice src other end) (cat (if minus "#+" "#-") feature))
                  (delimiter (peek src end))) (cat "expected paired reader conditional " feature))
    (move cursor end)
    (read-one src cursor 0)
    (slice src start (pos cursor))))
; Reader labels are scoped to a complete top-level form. Keep the
; enclosing EVAL-WHEN for constants sharing a #n= / #n# expression.
(defun direct-eval-when ((src str) (op str) (name str)) str
  (let* ((at0 (direct-named src (cat3 "(" op " ") name false)) (prefix "(eval-when ")
         (cursor (one (decimal at0) (node "common-lisp"))))
    (while (and (> (pos cursor) 0)
                (/= (slice src (pos cursor) (+ (pos cursor) (bytes prefix))) prefix))
      (move cursor (- (pos cursor) 1)))
    (let* ((start (pos cursor)) (form (read-one src cursor 0)))
      (require (and (= (head form) "eval-when") (> (pos cursor) at0))
               (cat "missing enclosing EVAL-WHEN for " name))
      (slice src start (pos cursor)))))
(defun direct-definition ((src str) (spec node)) str
  (cond ((and (= (size spec) 2) (= (get spec 0) ":call")) (direct-call src (get spec 1)))
        ((and (>= (size spec) 2) (= (get spec 0) ":conditional"))
         (require (or (= (size spec) 2) (and (= (size spec) 3) (= (get spec 2) "-"))) "invalid conditional order")
         (direct-conditional src (get spec 1) (= (size spec) 3)))
        ((and (= (size spec) 3) (= (get spec 0) ":eval-when")) (direct-eval-when src (get spec 1) (get spec 2)))
        ; SB-XC arithmetic names denote the target CL operations once
        ; the cross compiler has finished. Keep the lexical mapping local
        ; to the selected CL definitions, never mutate SB-XC function cells.
        ((and (= (size spec) 2) (= (get spec 0) ":target-arithmetic"))
         (cat3 "(macrolet ((sb-xc:sqrt (x) (list 'cl:sqrt x))
                           (sb-xc:/ (&rest args) (cons 'cl:/ args)))
"
               (direct-binding src (at spec 1)) ")"))
        (else (direct-binding src spec))))
 ; DEF-MATH-RTN relies on SBCL's compiler transforming the recursive
; float arm into a libm call. Redirect just the checked self-call.
(defun direct-libm ((form str) (name str)) str
  (let* ((self (cat3 "(" name " number)")) (start (cc-find form self 0))
         (end (+ start (bytes self))))
    (require (begins form (cat3 "(defun " name " (number)")) "unexpected libm signature")
    (cat3 (slice form 0 start) (cat3 "(%real-" name " number)") (slice form end (bytes form)))))
(defun direct-binding ((src str) (spec node)) str
  (if (not (group? spec))
    (let* ((start (+ 1 (direct-named src "\n(defun " (tag spec) false)))
           (cursor (one (decimal start) (node "common-lisp")))
           (form (read-one src cursor 0)))
      (require (and (= (head form) "defun") (= (get form 1) (tag spec)))
               (cat "unexpected function " (tag spec)))
      (slice src start (pos cursor)))
    (let* ((op (get spec 0)) (written (or (= op "defpackage") (and (or (= op "defun") (= op "define-info-type")) (group? (at spec 1)))))
           (local (or (= op "macrolet") (= op "flet") (= op "labels")))
           (qualified (and local (group? (at spec 1))))
           (name (cond (written (repl-text (at spec 1)))
                       (qualified (head (at spec 1))) (else (get spec 1))))
           (method (= op "defmethod")) (structure (or (= op "defstruct") (= op "def!struct") (= op "defun-cached")))
           (prefix (cond (qualified
                          (let ((sig (repl-text (at spec 1))))
                            (cat (cat3 "(" op " (") (slice sig 0 (- (bytes sig) 1)))))
                         (local (cat3 (cat3 "(" op " ((") name " "))
                         (method (slice (repl-text spec) 0 (- (bytes (repl-text spec)) 1)))
                         (else (cat3 "(" op " "))))
           (at0 (if (or local method) (cc-find src prefix 0) (direct-named src prefix name structure)))
           (cursor (one (decimal at0) (node "common-lisp")))
           (form (read-one src cursor 0)))
      (require (and (= (head form) op) (= (cond (local (head (at (at form 1) 0)))
                                  ((and structure (group? (at form 1))) (head (at form 1)))
                                  (written (repl-text (at form 1)))
                                  (else (get form 1))) name)) (cat "unexpected source binding " name))
      (if (and (= op "defun") (= (size spec) 3) (= (get spec 2) ":libm"))
        (direct-libm (slice src at0 (pos cursor)) name)
      (if (or method (= (size spec) 2))
        (if (= op "defun-cached")
          (cat3 "(cl-user::lispect-restore-cache " (slice src at0 (pos cursor)) ")")
          (slice src at0 (pos cursor)))
        (progn
          (let ((to (get spec 2)))
            (cat3 "(" (cond ((and (= op "sb-xc:defmacro") (= to "defmacro")) to)
                            ((and (= op "deftype") (= to "sequence")) "cl-user::lispect-sequence-type")
                            (else (error "unsupported cross operator") ""))
                  (slice src (+ at0 1 (bytes op)) (pos cursor))))))))))
(defun direct-forms ((root str) (prefix str) (plans node)) str
  (let ((out (node "forms")))
    (put out ";;;; SBCL 2.6.11, CMUCL, Carnegie Mellon University. Public domain.")
    (put out ";;;; See compiler/sbcl/COPYING and CREDITS.")
    (unless (= prefix "-") (put out (read-file prefix)))
    (each plans (lambda ((row node)) unit
      (let* ((name (head row)) (source (read-file (cat3 root "/" name))))
        (require (and (> (size row) 2) (or (begins name "src/") (= name "tools-for-build/editcore.lisp"))) "invalid direct dependency")
        (put out (cat3 "(in-package \"" (dialect-upper (get row 1)) "\")"))
        (fold (i 2 (size row)) (k 0)
          (let ((key (at row i)))
            (put out (cat3 ";;;; " name (cat " " (repl-text key))))
            (put out (direct-definition source key))) k)
        (progn0))))
    (join out "\n")))
(let ((body (direct-forms (arg 0) (arg 1) (read-all (read-file (arg 2))))))
  (cond ((and (= (argc) 4) (= (arg 3) "--image"))
         (print "; Generated by Lispect from arm64-print.lisp-expr. See COPYING and CREDITS.")
         (print (cat3 "(defun sp-printer-library () str \"" (repl-escape body) "\")")))
        ((and (= (argc) 4) (= (arg 3) "--time-image"))
         (print "; Generated by Lispect from arm64-time.lisp-expr. See COPYING and CREDITS.")
         (print (cat3 "(defun sp-time-library () str \"" (repl-escape body) "\")")))
        ((and (= (argc) 4) (= (arg 3) "--number-image"))
         (print "; Generated by Lispect from arm64-number.lisp-expr. See COPYING and CREDITS.")
         (print (cat3 "(defun sp-number-library () str \"" (repl-escape body) "\")")))
        ((and (= (argc) 4) (= (arg 3) "--environment-image"))
         (print "; Generated by Lispect from arm64-environment.lisp-expr. See COPYING and CREDITS.")
         (let ((source (cat3 body "\n" (read-file "compiler/sbcl/direct-environment-suffix.cl"))))
           (print (cat3 "(defun sp-environment-library () str \"" (repl-escape source) "\")"))))
        (else (print body))))
