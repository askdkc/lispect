; Each process is a new image. Multiple --eval forms in a process share it.
(defun image-check ((form str) (want str)) unit
  (let ((reply (run-process (one-arg (arg 0) (cat "--eval=" form)) "")))
    (unless (and (= (tag reply) "0") (= (tag (at reply 0)) (cat want "\n")))
      (error (cat form (cat " -> " (join reply "\n")))))))
(defun one-arg ((program str) (x str)) node
  (let ((cmd (node program))) (push! cmd (node x)) cmd))
(defun check-failure ((arg0 str)) unit
  (let ((reply (run-process (one-arg (arg 0) arg0) "")))
    (assert (/= (tag reply) "0"))))
(let ((cmd (one-arg (arg 0) "--require-true")))
  (push! cmd (node "tests/cl-image/start.cl"))
  (let ((r (run-process cmd "")))
    (unless (and (= (tag r) "0") (= (tag (at r 0)) "loaded")) (error (join r "\n")))))
; The per-form budget is opt-in and bounded, including multiple evals.
(let* ((cmd (one-arg (arg 0) "--step-limit=1000")))
  (push! cmd (node "--eval=(loop for i from 1 to 10 sum i)"))
  (push! cmd (node "--eval=(loop for i from 1 to 10 sum i)"))
  (let ((r (run-process cmd "")))
    (assert (and (= (tag r) "0") (= (tag (at r 0)) "55\n55\n")))))
(let ((cmd (one-arg (arg 0) "--step-limit=10")))
  (push! cmd (node "--eval=(loop for i from 1 to 100 sum i)"))
  (let ((r (run-process cmd ""))) (assert (/= (tag r) "0"))))
 ; EVAL neither replenishes a short budget nor imposes a separate ceiling.
(let ((cmd (one-arg (arg 0) "--step-limit=10")))
  (push! cmd (node "--eval=(eval '(loop repeat 100 sum 1))"))
  (let ((r (run-process cmd ""))) (assert (/= (tag r) "0"))))
(let ((cmd (one-arg (arg 0) "--step-limit=1000000")))
  (push! cmd (node "--eval=(eval '(loop repeat 60000 sum 1))"))
  (let ((r (run-process cmd "")))
    (assert (and (= (tag r) "0") (= (tag (at r 0)) "60000\n")))))
(defun check-invalid-step-limit ((x str)) unit
  (let ((cmd (one-arg (arg 0) (cat "--step-limit=" x))))
    (push! cmd (node "--eval=1"))
    (let ((r (run-process cmd ""))) (assert (/= (tag r) "0")))))
(check-invalid-step-limit "")
(check-invalid-step-limit "0")
(check-invalid-step-limit "-1")
(check-invalid-step-limit "1000000001")
(check-invalid-step-limit "1x")
(check-invalid-step-limit "999999999999999999999")
(image-check "(let* ((a (make-package \"SH-A\" :use nil))
                      (b (make-package \"SH-B\" :use (list a)))
                      (one (intern \"EXIST\" b)) (inherited (intern \"OTHER\" a)))
                 (export inherited a)
                 (let ((initial (package-shadowing-symbols b)))
                   (shadow \"EXIST\" b) (shadow \"OTHER\" b) (shadow \"OTHER\" b)
                   (list initial (eq one (find-symbol \"EXIST\" b))
                     (not (eq inherited (find-symbol \"OTHER\" b)))
                     (length (package-shadowing-symbols b))
                     (not (null (member one (package-shadowing-symbols b))))
                     (nth-value 1 (find-symbol \"OTHER\" b))
                     (handler-case (package-shadowing-symbols) (program-error () :arity))
                     (handler-case (package-shadowing-symbols \"CL\" nil) (program-error () :arity)))))"
             "(NIL T T 2 T :INTERNAL :ARITY :ARITY)")
(image-check "(let ((p (make-package \"H\" :use nil)))
                 (list (shadow \"A\" #\\H) (symbol-name (car (package-shadowing-symbols p)))
                   (handler-case (shadow) (program-error () :arity))
                   (handler-case (shadow \"X\" \"CL-USER\" nil) (program-error () :arity))))"
             "(T \"A\" :ARITY :ARITY)")
(image-check "(let* ((a (make-package \"SI-A\" :use nil)) (b (make-package \"SI-B\" :use nil))
                 (one (intern \"X\" a)) (old (intern \"X\" b)))
               (export old b) (shadow \"X\" b)
               (list (shadowing-import one b) (eq (find-symbol \"X\" b) one)
                 (symbol-package old) (eq (symbol-package one) a)
                 (nth-value 1 (find-symbol \"X\" b))
                 (equal (package-shadowing-symbols b) (list one))
                 (shadowing-import one b) (length (package-shadowing-symbols b))
                 (handler-case (shadowing-import) (program-error () :arity))))"
             "(T T NIL T :INTERNAL T T 1 :ARITY)")
(image-check "(let* ((g1 (make-package \"U-G1\" :use nil)) (g2 (make-package \"U-G2\" :use nil))
                 (h (make-package \"U-H\" :use (list g1 g2))) (x1 (intern \"X\" g1)) (x2 (intern \"X\" g2)))
               (shadow \"X\" h) (export x1 g1) (export x2 g2)
               (let* ((old (find-symbol \"X\" h))
                  (conflict (handler-case (unintern old h) (package-error () :conflict)))
                  (preserved (eq old (find-symbol \"X\" h))))
                 (unuse-package g2 h)
                 (list conflict preserved (unintern old h) (symbol-package old)
                   (eq (find-symbol \"X\" h) x1) (nth-value 1 (find-symbol \"X\" h))
                   (package-shadowing-symbols h) (unintern x1 h)
                   (handler-case (unintern) (program-error () :arity)))))"
             "(:CONFLICT T T NIL T :INHERITED NIL NIL :ARITY)")
(image-check "(let* ((p (make-package \"R\" :use nil)) (old (intern \"X\" p)))
                 (set old 42) (unintern old p)
                 (let ((new (intern \"X\" p))) (list (eq old new) (boundp new) (symbol-value old))))"
             "(NIL NIL 42)")
(image-check "(let* ((p (make-package \"H\" :use nil)) (sym (intern \"FOO\" p)))
                 (list (eq p (find-package '#:|H|)) (unintern sym '#:|H|) (symbol-package sym)))"
             "(T T NIL)")
(image-check "(let* ((a (make-package \"I-A\" :use nil)) (b (make-package \"I-B\" :use nil))
                 (x (intern \"X\" a)) (y (intern \"X\" b)) (z (make-symbol \"lowerCase\")))
               (list (handler-case (import x b) (package-error () :conflict))
                 (eq (find-symbol \"X\" b) y) (import z b) (eq (symbol-package z) b)
                 (eq (find-symbol \"lowerCase\" b) z) (nth-value 1 (find-symbol \"lowerCase\" b))
                 (handler-case (import) (program-error () :arity))))"
             "(:CONFLICT T T T T :INTERNAL :ARITY)")
(image-check "(let* ((a (make-package \"E-A\" :use nil)) (b (make-package \"E-B\" :use (list a)))
       (x (intern \"X\" a)) (y (intern \"X\" b)) (z (make-symbol \"Z\")))
  (let ((conflict (handler-case (export x a) (package-error () :conflict)))
        (foreign (handler-case (export z a) (package-error () :foreign))))
    (shadow \"X\" b)
    (list conflict foreign (eq (find-symbol \"X\" b) y)
          (export x a) (nth-value 1 (find-symbol \"X\" a))
          (eq (find-symbol \"X\" b) y)
          (handler-case (export) (program-error () :arity))
          (handler-case (export x a nil) (program-error () :arity)))))"
             "(:CONFLICT :FOREIGN T T :EXTERNAL T :ARITY :ARITY)")
(image-check "(let* ((a (make-package \"EX-A\" :use nil)) (b (make-package \"EX-B\" :use (list a))) (c (make-package \"EX-C\" :use (list b)))
       (lower (intern \"MiX\" a)) (upper (intern \"MIX\" a)))
  (export lower a)
  (list (nth-value 1 (find-symbol \"MiX\" a))
        (eq lower (find-symbol \"MiX\" b))
        (eq upper (find-symbol \"MIX\" a))
        (nth-value 1 (find-symbol \"MIX\" a))
        (find-symbol \"MIX\" b)
        (export lower b)
        (eq lower (find-symbol \"MiX\" c))
        (unintern lower a)
        (eq lower (find-symbol \"MiX\" b))
        (find-symbol \"MiX\" a)))"
             "(:EXTERNAL T T :INTERNAL NIL T T T T NIL)")
(image-check "(let ((p (make-package \"EMPTY-P\" :use nil)))
  (let ((*package* p))
    (cl:list
      (cl:eq (cl:car (cl:read-from-string \"'ABC\")) 'cl:quote)
      (cl:eq (cl:car (cl:read-from-string \"#'ABC\")) 'cl:function)
      (cl:eq (cl:symbol-package (cl:eval (cl:read-from-string \"'ABC\"))) p)
      (cl:let ((out nil)) (cl:do-external-symbols (x p out) (cl:push x out)))
      (cl:eval (cl:macroexpand '(cl:when t 42)))
      (cl:eq (cl:symbol-package (cl:read-from-string \"QUOTE\")) p))))"
             "(T T T NIL 42 T)")
(image-check "(let ((x 9)) (list (funcall (lambda (y) (+ x y)) 5)
              (catch 'z (throw 'z 3)) (handler-case (throw 'bad 0) (control-error () :ok))))" "(14 3 :OK)")
(image-check "(list (loop for i below 6 when (evenp i) sum i)
             (loop for p = '(1 2 3) then (cdr p) while p collect (car p)))" "(6 (1 2 3))")
(image-check "(let ((a 0) (b 0))
                 (loop for i below 4 when (evenp i) do (incf a i) (incf b))
                 (list a b))" "(2 2)")
(image-check "(let ((seen nil))
                 (loop for i below 5 unless (oddp i) doing (push i seen) (when (= i 2) (loop-finish))
                       do (push :after seen))
                 (reverse seen))" "(0 :AFTER :AFTER 2)")
(image-check "(let ((inits 0) (part (list 'a)))
                 (macroexpand '(loop with x = (incf inits)
                                     for i below (incf inits)
                                     repeat (incf inits) collect i))
                 (list inits (eq part (loop repeat 1 nconc part))))" "(0 T)")
(image-check "(let ((x 42) (ls '(b c)))
                 (list `(a . ,x) `(a . ,ls) `(a ,@ls . ,x) `(a unquote x) `(a . b)))"
             "((A . 42) (A B C) (A B C . 42) (A UNQUOTE X) (A . B))")
(image-check "(let ((y 2)) (eval `(let ((x ,y)) `(a . ,x))))" "(A . 2)")
(image-check "(let ((x 7) (xs '(2 3))) (list `#(a ,x ,@xs) `#(,(+ x 1) #(,x)) `#()))"
             "(#(A 7 2 3) #(8 #(7)) #())")
(image-check "(let ((h (make-hash-table :test 'equal)))
               (loop for (k . v) in '((one . 1) (two . 2)) do (setf (gethash k h) v))
               (list (gethash 'two h) (multiple-value-list (gethash 'missing h 5))))" "(2 (5 NIL))")
(image-check "(defclass a () ((x :accessor get-x :initarg :x)))
             (defclass b (a) ())
             (let ((v (make-instance 'b :x 10)))
               (incf (get-x v) 2) (list (typep v 'a) (slot-value v 'x)))" "(T 12)")
(image-check "(list (multiple-value-list (floor -19 3)) (* 1/2 1/3)
             (integer-length (ash 1 127)) (char-code (code-char 0))
             (aref #2A((1 2) (3 4)) 1 0))" "((-7 2) 1/6 128 0 3)")
(image-check "(list (format nil \"~:[no~;yes~] ~{~A~^, ~}\" t '(1 2 3))
              (length (format nil \"~v|\" 8)))" "(\"yes 1, 2, 3\" 8)")
(image-check "(list (length (format nil \"~#%\" nil nil nil))
                   (length (format nil \"~#%\")) (format nil \"~#~\" 1 2)
                   (format nil \"~A~#~\" 7 8 9)
                   (with-output-to-string (out) (funcall (formatter \"~#~\") out 'a 'b)))"
             "(3 0 \"~~\" \"7~~\" \"~~\")")
(image-check "(list (map 'list #'char-code (format nil \"~&A~&~&B~2&~0&C\"))
             (let ((s (make-string-output-stream))) (write-string \"A\" s)
               (format s \"~&B\") (format s \"~&~&C\")
               (map 'list #'char-code (get-output-stream-string s)))
             (map 'list #'char-code (with-output-to-string (s) (write-string \"A\" s)
               (funcall (formatter \"~&B~&~&\") s))))"
             "((65 10 66 10 10 67) (65 10 66 10 67) (65 10 66 10))")
(image-check "(loop for i in '(32 10 9 13 8 12 127 65 33 12354) always
               (let* ((ch (code-char i)) (a (format nil \"~c\" ch)) (b (format nil \"~:c\" ch))
                      (c (format nil \"~@c\" ch)) (d (format nil \"~:@c\" ch)))
                 (and (equal a (string ch)) (equal b (if (or (eql i 32) (not (graphic-char-p ch)))
                      (char-name ch) (string ch))) (eql ch (read-from-string c)) (eql 0 (search b d)))))" "T")
(image-check "(with-output-to-string (s) (funcall (formatter \"~:c/~:@c\") s #\\Space #\\Newline))"
             "\"Space/Newline\"")
(image-check "(list (format nil \"~0[A~;B~]~A\" 'rest)
                   (format nil \"~-1[A~;B~]\" 'rest)
                   (format nil \"~100000000000000000000000000000000[A~:;B~]\")
                   (format nil \"~V[A~;B~]~A\" 1 'rest)
                   (format nil \"~V[A~;B~]~A\" nil 1 'rest)
                   (format nil \"~#[A~;B~]\") (format nil \"~#[A~;B~]\" nil)
                   (format nil \"~@[X~]Y~A\" 1) (format nil \"~@[X~]Y~A\" nil 2))"
             "(\"AREST\" \"\" \"B\" \"BREST\" \"BREST\" \"A\" \"B\" \"XY1\" \"Y2\")")
(image-check "(list (format nil \"~A~A~@*~A~A\" 1 2 3 4)
                   (format nil \"~A~A~v@*~A~A\" 1 2 nil 3 4)
                   (let ((out (make-string-output-stream)))
                     (list (funcall (formatter \"~A~A~1@*~A~A\") out 1 2 3 4)
                           (get-output-stream-string out)))
                   (format nil \"~A~{~A~A~@*~A~A~}~A\" 0 '(1 2) 9))"
             "(\"1212\" \"1212\" ((4) \"1223\") \"012129\")")
(image-check "(list (format nil \"~A~1{~A~0*~A~}~A\" 0 '(1 2 3) 4)
                   (format nil \"~{~1{~A~}~}\" '((1 2 3)(4 5)(6 7 8)))
                   (format nil \"~#{~A~}\" '(1 2 3 4 5 6 7) nil nil nil)
                   (format nil \"~2{FOO~:}\" nil) (format nil \"~0{FOO~:}\" nil)
                   (format nil \"~2{X~}\" '(1 2 3))
                   (format nil \"~2@{~A~}~A\" 1 2 3 4)
                   (format nil \"~2:{(~A ~A)~}\" '((1 2 3)(4 5)(6 7 8)))
                   (format nil \"~1{~}\" \"~A\" '(4 5 6))
                   (format nil \"~3{~}\" (formatter \"~A\") '(1 2 3 4)))"
             "(\"0124\" \"146\" \"1234\" \"FOO\" \"\" \"XX\" \"123\" \"(1 2)(4 5)\" \"4\" \"123\")")
(image-check "(list (format nil \"~0^X\") (format nil \"~1^X\")
                   (format nil \"~2,2^X\") (format nil \"~2,3^X\")
                   (format nil \"~1,2,3^X\") (format nil \"~1,3,2^X\")
                   (format nil \"~{~A~A~0^~A~}\" '(1 2 3 4 5 6))
                   (format nil \"~{~A~A~v^~A~}\" '(1 2 3 4 5 6 0 7 8 9 10 11 12))
                   (format nil \"~{~#,3^~A~}\" '(1 2 3 4 5 6 7 8 9 10))
                   (format nil \"~{~2,#^~A~}~A\" '(1 2 3 4 5 6 7 8 9 10) 0)
                   (format nil \"~{~#,#,v^~A~}\" '(1 2 3 4 5 6 7 8 9 10))
                   (format nil \"~{~v,v^~A~}\" (list (1+ most-positive-fixnum) (1+ most-positive-fixnum) 1))
                   (format nil \"~{~1,v^~A~}\" '(nil 8 nil 7 0 6 1 5))
                   (format nil \"~{~1,2,v^~A~}\" '(0 1 0 2 0 3 nil 4))
                   (format nil \"~:{~A~0^~A~A~}\" '((1)(2 3 4)(5 6 7 8)))
                   (format nil \"~2@{~A~0^~A~}~A\" 1 2 3))"
             "(\"\" \"X\" \"\" \"X\" \"\" \"X\" \"12\" \"12456\" \"1234567\" \"123456780\" \"246\" \"\" \"876\" \"1234\" \"125\" \"12\")")
(image-check "(let ((nl (string (code-char 10))))
  (list (format nil (concatenate 'string \"~{~\" nl \"~}\") nil)
        (format nil (concatenate 'string \"~1{~\" nl \"~}\") nil)
        (format nil (concatenate 'string \"~2{~\" nl \"~:}\") nil)
        (format nil (concatenate 'string \"~:{~\" nl \"~}\") nil)
        (format nil (concatenate 'string \"~@{~\" nl \"~}\"))
        (format nil (concatenate 'string \"~:@{~\" nl \"~}\"))
        (format nil (concatenate 'string \"~\" nl \"   X\"))
        (format nil (concatenate 'string \"A~:\" nl \" X\"))
        (map 'list #'char-code (format nil (concatenate 'string \"A~@\" nl \" X\")))
        (let ((out (make-string-output-stream)))
          (list (funcall (eval (list 'formatter (concatenate 'string \"~2{~\" nl \"~:}\"))) out nil)
                (get-output-stream-string out)))))"
  "(\"\" \"\" \"\" \"\" \"\" \"\" \"X\" \"A X\" (65 10 88) (NIL \"\"))")
(image-check "(let ((x 1)) (list (catch 'k (unwind-protect (throw 'k 2) (setq x 6))) x))" "(2 6)")
(image-check "(list (handler-case (read-from-string \"(\") (end-of-file () :eof))
             (handler-case (read-from-string \"\\\"unfinished\" nil :fallback) (end-of-file () :eof))
             (handler-case (read-from-string \")\") (reader-error () :invalid))
             (handler-case (/ 1 0) (division-by-zero () 3)))" "(:EOF :EOF :INVALID 3)")
(image-check "(list (mismatch '(1 2 3 4) '(1 8 3 4) :from-end t)
              (search '(2 3) '(1 2 3 2 3) :from-end t)
              (substitute 'q 'a '(a b a) :from-end t :count 1)
              (map 'list #'+ '(1 2 3) '(3 4)))" "(2 3 (A B Q) (4 6))")
(image-check "(let ((ls (list 1 2 3 4)))
              (nsubstitute-if 0 #'oddp ls) ls)" "(0 2 0 4)")
(image-check "(list (with-output-to-string (s)
                      (funcall (formatter \"~a ~s\") s 3 'ok))
              (with-input-from-string (in \"ab\")
                (list (peek-char nil in) (read-char in) (read-char in))))"
             "(\"3 OK\" (#\\a #\\a #\\b))")
(image-check "(list (eql 0.0 -0.0) (= 0.0 -0.0)
              (char-name (name-char \"LATIN_SMALL_LETTER_A\"))
              (eq (intern \"x\") (intern \"X\")))" "(NIL T \"LATIN_SMALL_LETTER_A\" NIL)")
(image-check "(handler-case (car 42)
              (type-error (e) (list (type-error-datum e) (type-error-expected-type e))))" "(42 LIST)")
(image-check "(block done
              (handler-bind ((warning (lambda (c) (return-from done :warned))))
                (eval `(let () (declare (,(gensym))) nil))))" ":WARNED")
(image-check "(defmacro expand (form &environment e) (macroexpand form e))
              (macrolet ((go-local (x) x)) (expand (go-local 42)))" "42")
(image-check "(let ((h (make-hash-table)))
               (setf (gethash 'x h) 4 (gethash 'y h) 7)
               (list (loop for v being the hash-values of h sum v)
                     (loop for k being each hash-key of h using (hash-value v) sum v)
                     (sort '(4 1 2 9 4) #'<)
                     (merge 'list '(1 3 5) '(2 3 7) #'<)))"
             "(11 11 (1 2 4 4 9) (1 2 3 3 5 7))")
(image-check "(list (typep #2a((1 2) (3 4)) '(array * (2 *)))
               (typep #2a((1 2) (3 4)) '(array * (1 *)))
               (typep 256 '(unsigned-byte 8))
               (adjust-array #(1 2) 4 :initial-element 3)
               (make-sequence 'string 3 :initial-element #\\a)
               (aref (adjust-array #2a((1 2) (3 4)) '(3 4) :initial-element nil) 1 1))"
             "(T NIL NIL #(1 2 3 3) \"aaa\" 4)")
(image-check "(list (prog ((i 0)) again (incf i) (if (< i 3) (go again)) (return i))
             (do ((x 0 (1+ x)) (y 0 (+ x y))) ((= x 6) y))
             (do* ((x 0 (1+ x)) (y 0 (+ x y))) ((= x 6) y)))" "(3 15 21)")
(image-check "(let ((*read-suppress* t) (*readtable* (copy-readtable)))
               (setf (readtable-case *readtable*) :preserve)
               (list (readtable-case *readtable*) (read-from-string \"#.(error 42)\")))"
             "(:PRESERVE NIL)")
(image-check "(list (multiple-value-list (read-from-string \"7123  \" t nil :end 4 :end 2))
                (multiple-value-list (read-from-string \"( ) \" t nil :preserve-whitespace t :preserve-whitespace nil))
                (multiple-value-list (read-from-string \"朝123春\" t nil :start 1 :end 4))
                (let ((*read-suppress* t)) (multiple-value-list (read-from-string \"#100#\")))
                (multiple-value-list (read-from-string \"\" nil :end)))"
             "((7123 4) (NIL 3) (123 4) (NIL 5) (:END 0))")
(image-check "(list
  (handler-case (find-symbol) (program-error () :arity))
  (handler-case (find-symbol \"CAR\" \"CL\" nil) (program-error () :arity))
  (handler-case (intern) (program-error () :arity))
  (handler-case (intern \"CAR\" \"CL\" nil) (program-error () :arity))
  (handler-case (find-symbol 'car \"CL\") (type-error () :type))
  (handler-case (intern 'car \"CL\") (type-error () :type))
  (handler-case (find-symbol \"CAR\" nil) (package-error () :package))
  (handler-case (intern \"CAR\" nil) (package-error () :package))
  (handler-case (find-symbol \"CAR\" 99) (type-error () :type))
  (multiple-value-list (find-symbol \"CAR\" \"CL\"))
  (let ((p (make-package \"LOOKUP-TEST\" :use nil)))
    (list (multiple-value-bind (s st) (intern \"MiX\" p) (list (symbol-name s) st))
          (multiple-value-bind (s st) (find-symbol \"MiX\" p) (list (symbol-name s) st))
          (multiple-value-list (find-symbol \"MIX\" p)))))"
  "(:ARITY :ARITY :ARITY :ARITY :TYPE :TYPE :PACKAGE :PACKAGE :TYPE (CAR :EXTERNAL) ((\"MiX\" NIL) (\"MiX\" :INTERNAL) (NIL NIL)))")
(image-check "(let* ((p (make-package \"UX-A\" :use nil))
       (q (make-package \"UX-B\" :use (list p)))
       (a (intern \"Z\" p)) (b (intern \"MiX\" p)))
  (export (list a b) p)
  (list (nth-value 1 (find-symbol \"Z\" q))
    (unexport a q) (nth-value 1 (find-symbol \"Z\" q))
    (unexport (list a b) p) (eq a (find-symbol \"Z\" p))
    (nth-value 1 (find-symbol \"Z\" p)) (multiple-value-list (find-symbol \"Z\" q))
    (nth-value 1 (find-symbol \"MiX\" p)) (unexport b p)
    (handler-case (unexport 'car p) (package-error () :foreign))
    (handler-case (unexport) (program-error () :arity))
    (handler-case (unexport a p nil) (program-error () :arity))
    (handler-case (unexport a nil) (package-error () :package))))"
  "(:INHERITED T :INHERITED T T :INTERNAL (NIL NIL) :INTERNAL T :FOREIGN :ARITY :ARITY :PACKAGE)")
(image-check "(let* ((a (make-package \"A\" :use nil)) (b (make-package \"B\" :use nil))
       (q (make-package \"UNUSE-Q\" :use (list a b))) (s (intern \"Z\" a)))
 (export s a)
 (list (nth-value 1 (find-symbol \"Z\" q)) (unuse-package (list #\\A b) q)
  (package-use-list q) (package-used-by-list a) (multiple-value-list (find-symbol \"Z\" q))
  (unuse-package nil q) (unuse-package a q)
  (handler-case (unuse-package) (program-error () :arity))
  (handler-case (unuse-package a q nil) (program-error () :arity))
  (handler-case (unuse-package a nil) (package-error () :package))
  (handler-case (unuse-package \"MISSING\" q) (package-error () :package))))"
  "(:INHERITED T NIL NIL (NIL NIL) T T :ARITY :ARITY :PACKAGE :PACKAGE)")
(image-check "(let* ((a (make-package \"A\" :use nil)) (b (make-package \"B\" :use nil)) (q (make-package \"USE-Q\" :use nil))
       (x (intern \"MiX\" a)) (y (intern \"MiX\" b)))
 (export x a) (export y b)
 (list (handler-case (use-package (list a b) q) (package-error () :conflict))
  (length (package-use-list q)) (use-package #\\A q) (use-package a q) (length (package-use-list q))
  (eq x (find-symbol \"MiX\" q)) (handler-case (use-package b q) (package-error () :conflict))
  (unuse-package a q) (shadow \"MiX\" q) (use-package (list a b) q)
  (nth-value 1 (find-symbol \"MiX\" q)) (length (package-use-list q))
  (handler-case (use-package) (program-error () :arity))
  (handler-case (use-package a q nil) (program-error () :arity))
  (handler-case (use-package a nil) (package-error () :package))))"
 "(:CONFLICT 0 T T 1 T :CONFLICT T T T :INTERNAL 2 :ARITY :ARITY :PACKAGE)")
(image-check "(let* ((a (make-package \"MP-A\" :use nil)) (b (make-package \"MP-B\" :use nil))
       (x (intern \"MiX\" a)) (y (intern \"MiX\" b)))
 (export x a) (export y b)
 (list
 (handler-case (make-package \"MP-X\" :use (list a b)) (package-error () :conflict))
 (null (find-package \"MP-X\"))
 (handler-case (make-package \"MP-A\") (package-error () :duplicate))
 (eq a (find-package \"MP-A\"))
 (handler-case (make-package \"MP-Y\" :nicknames '(\"MP-N\" \"MP-A\")) (package-error () :nickname))
 (null (find-package \"MP-Y\")) (null (find-package \"MP-N\"))
 (handler-case (make-package \"MP-Z\" :use '(\"MISSING\")) (package-error () :missing))
 (null (find-package \"MP-Z\"))
 (let ((p (make-package #\\J :use (list a) :nicknames '(#\\K)))) (list (package-name p) (eq p (find-package \"K\")) (eq x (find-symbol \"MiX\" p))))
 (handler-case (make-package) (program-error () :arity))
 (handler-case (make-package \"MP-U\" :use) (program-error () :arity))
 (handler-case (make-package \"MP-U\" :bad t) (program-error () :keyword))
 (null (find-package \"MP-U\"))))"
 "(:CONFLICT T :DUPLICATE T :NICKNAME T T :MISSING T (\"J\" T T) :ARITY :ARITY :KEYWORD T)")
(image-check "(let* ((p (make-package \"MP-OLD\" :nicknames '(\"MP-ALIAS\") :use nil))
       (q (make-package \"MP-USED\" :use nil))
       (seen nil))
  (flet ((resume (c)
           (push (restart-name (find-restart 'continue c)) seen)
           (invoke-restart (find-restart 'continue c))))
    (list
      (eq p (handler-bind ((package-error #'resume)) (make-package \"MP-OLD\" :use (list q))))
      (eq p (handler-bind ((package-error #'resume)) (make-package \"MP-ALIAS\")))
      (eq p (handler-bind ((package-error #'resume)) (make-package \"MP-NEW\" :nicknames '(\"NEW-ALIAS\" \"MP-ALIAS\"))))
      (null (find-package \"MP-NEW\")) (null (find-package \"NEW-ALIAS\"))
      (null (package-use-list p)) (eq p (find-package \"MP-OLD\"))
      (reverse seen))))"
 "(T T T T T T T (CONTINUE CONTINUE CONTINUE))")
(image-check "(let* ((a (make-package \"PE-A\" :use nil))
       (b (make-package \"PE-B\" :use nil))
       (x (intern \"FOO\" a)) (y (intern \"FOO\" b))
       (sym (make-symbol \"PE-A\")))
 (list
  (package-error-package (make-condition 'package-error :package \"PE-A\"))
  (eq a (package-error-package (make-condition 'package-error :package a)))
  (eq sym (package-error-package (make-condition 'package-error :package sym)))
  (char= #\\A (package-error-package (make-condition 'package-error :package #\\A)))
  (handler-case (package-error-package) (program-error () :arity))
  (handler-case (package-error-package 1) (type-error () :type))
  (handler-case (make-package \"PE-A\") (package-error (c) (package-error-package c)))
  (handler-case (import x b) (package-error (c) (eq b (package-error-package c))))))"
 "(\"PE-A\" T T T :ARITY :TYPE \"PE-A\" T)")
(image-check "(defun pep-id (c)
  (let ((p (package-error-package c)))
    (if (packagep p) (list :package (package-name p)) (list :designator (string p)))))
(let* ((a (make-package \"PEC-A\" :use nil))
       (b (make-package \"PEC-B\" :use nil))
       (q (make-package \"PEC-Q\" :use nil))
       (r (make-package \"PEC-R\" :use nil))
       (x (intern \"X\" a)) (y (intern \"X\" b)))
  (export x a) (export y b)
  (use-package a q)
  (shadow \"X\" r) (use-package (list a b) r)
  (list
    (handler-case (use-package b q) (package-error (c) (pep-id c)))
    (handler-case (use-package \"PEC-ABSENT\" q) (package-error (c) (pep-id c)))
    (handler-case (unuse-package \"PEC-ABSENT\" q) (package-error (c) (pep-id c)))
    (handler-case (intern \"X\" \"PEC-ABSENT\") (package-error (c) (pep-id c)))
    (handler-case (unintern (find-symbol \"X\" r) r) (package-error (c) (pep-id c)))
    (handler-case (export y a) (package-error (c) (pep-id c)))
    (handler-case (unexport y a) (package-error (c) (pep-id c)))
    (handler-case (find-symbol \"X\" \"PEC-ABSENT\") (package-error (c) (pep-id c)))))"
 "((:PACKAGE \"PEC-Q\") (:DESIGNATOR \"PEC-ABSENT\") (:DESIGNATOR \"PEC-ABSENT\") (:DESIGNATOR \"PEC-ABSENT\") (:PACKAGE \"PEC-R\") (:PACKAGE \"PEC-Q\") (:PACKAGE \"PEC-A\") (:DESIGNATOR \"PEC-ABSENT\"))")
(image-check "(defparameter *hp-count* 0)
(defun hp (h x) (second (multiple-value-list (gethash x h (progn (incf *hp-count*) 12)))))
(defun hp-second-shadow (h x)
 (flet ((second (xs) (list :shadow xs)))
  (second (multiple-value-list (gethash x h)))))
(defun hp-lookup-shadow (h x)
 (flet ((gethash (x h) (declare (ignore x h)) (values 10 :shadow)))
  (second (multiple-value-list (gethash x h)))))
(compile 'hp) (compile 'hp-second-shadow) (compile 'hp-lookup-shadow)
(let ((h (make-hash-table)))
 (setf (gethash 1 h) nil (gethash 2 h) 0)
 (list (hp h 1) (hp h 2) (hp h 3) *hp-count*
       (handler-case (hp 7 1) (type-error () :type))
       (hp-second-shadow h 1) (hp-lookup-shadow h 1)))"
 "(T T NIL 3 :TYPE (:SHADOW (NIL T)) :SHADOW)")
(image-check "(let ((h (make-hash-table)))
 (loop for i from 0 below 1500 do (setf (gethash i h) (if (evenp i) i nil)))
 (loop for i from 0 below 1500 by 3 do (remhash i h))
 (loop for i from 0 below 1500 by 5 do (setf (gethash i h) (+ i 10)))
 (let ((ks nil) (sum 0))
  (maphash (lambda (k v) (push k ks) (when v (incf sum v))) h)
  (list (hash-table-count h) (length ks) (reduce #'+ ks) sum
         (multiple-value-list (gethash 1 h)) (multiple-value-list (gethash 3 h))
         (multiple-value-list (gethash 15 h)) (remhash 3 h))))"
 "(1100 1100 824250 527250 (NIL T) (NIL NIL) (25 T) NIL)")
(image-check "(let ((base (make-array 8 :element-type 'base-char :fill-pointer 4 :initial-contents \"  TESTXY\"))
      (matrix (make-array '(2 2) :initial-contents '((1 2) (3 4)))))
  (list (make-array 4 :element-type 'base-char :displaced-to base :displaced-index-offset 2)
        (length base) (array-total-size base)
        (make-array 2 :displaced-to matrix :displaced-index-offset 2)
        (handler-case (make-array 5 :element-type 'base-char :displaced-to base :displaced-index-offset 4) (error () :bad))
        (handler-case (make-array 1 :displaced-to '(1 2)) (error () :bad))))"
  "(\"TEST\" 4 8 #(3 4) :BAD :BAD)")
(image-check "(let ((a (make-array '(2 3) :initial-contents '((1 2 3) (4 5 6))))
      (v (vector 1 2 3)) (scalar (make-array nil :initial-element 4)) (events nil))
 (setf (aref (progn (push :array events) a) (progn (push :row events) 1)
             (progn (push :col events) 0)) (progn (push :value events) 9))
 (setf (row-major-aref a 2) 8 (row-major-aref v 1) 7 (aref scalar) 5)
 (list (aref a 1 0) (row-major-aref a 2) v (aref scalar) (reverse events)
       (handler-case (setf (aref a 0 3) 10) (error () :bad))
       (handler-case (setf (row-major-aref a 6) 10) (error () :bad))
       (handler-case (setf (row-major-aref v -1) 10) (error () :bad))
       (aref a 1 0)))"
 "(9 8 #(1 7 3) 5 (:ARRAY :ROW :COL :VALUE) :BAD :BAD :BAD 9)")
(image-check "(let ((s (copy-seq \"xxxx\")) (b (copy-seq #*0011)))
 (setf (row-major-aref s 1) #\\a (aref b 0) 1 (row-major-aref b 2) 0)
 (list s b (handler-case (setf (row-major-aref b 1) 2) (type-error () :bad))
       (handler-case (setf (row-major-aref s 4) #\\x) (error () :bad))))"
 "(\"xaxx\" #*1001 :BAD :BAD)")
(image-check "(let ((s \"Aあ𛀁Z\"))
 (list (char s 0) (char s 1) (aref s 2) (elt s 3)
       (handler-case (char s 4) (type-error () :bad))
       (handler-case (elt \"\" 0) (type-error () :bad))
       (handler-case (char s -1) (type-error () :bad))
       (handler-case (char s 1/2) (type-error () :bad))))"
 "(#\\A #\\あ #\\𛀁 #\\Z :BAD :BAD :BAD :BAD)")
(image-check "(let ((events nil) (c (make-condition 'simple-error :format-control \"x\")))
 (list (signal c)
       (handler-bind ((simple-error (lambda (x) (push (eq x c) events))))
         (signal c) (push :after events) :done)
       (reverse events)
       (catch 'done (handler-bind ((simple-condition (lambda (x) (declare (ignore x)) (throw 'done :caught)))) (signal \"ok\") :wrong))
       (handler-case (signal) (program-error () :bad))))"
 "(NIL :DONE (T :AFTER) :CAUGHT :BAD)")
(image-check "(let ((events nil))
 (handler-bind ((simple-condition (lambda (c) (declare (ignore c)) (push :outer events))))
  (handler-bind ((simple-condition (lambda (c) (declare (ignore c)) (push :first events) (signal \"nested\")))
                 (simple-condition (lambda (c) (declare (ignore c)) (push :second events))))
   (signal \"initial\")))
 (reverse events))"
 "(:FIRST :OUTER :SECOND :OUTER)")
(image-check "(list (typep (make-condition 'simple-condition) 'error)
 (typep (make-condition 'simple-warning) 'warning)
 (typep (make-condition 'style-warning) 'serious-condition)
 (typep (make-condition 'reader-error :stream *standard-input*) 'parse-error)
 (typep (make-condition 'reader-error :stream *standard-input*) 'stream-error)
 (typep (make-condition 'simple-type-error :datum 1 :expected-type 'string) 'simple-condition)
 (let ((n 0)) (handler-bind ((error (lambda (c) (declare (ignore c)) (incf n)))) (signal \"not an error\")) n))"
 "(NIL T NIL T T T 0)")
(image-check "(let ((r nil) (n 0))
  (list (handler-bind ((simple-error (lambda (c)
      (incf n) (setf r (find-restart 'continue c))
      (when r (invoke-restart r)))))
    (cerror \"resume\" \"bad\") :resumed)
    n (not (member r (compute-restarts))) (restart-name r)
    (handler-case (invoke-restart r) (control-error () :inactive))))"
 "(:RESUMED 1 T CONTINUE :INACTIVE)")
(image-check "(let ((n 0) (scope nil) (retrieved nil) (r nil))
 (list (handler-case
       (handler-bind ((simple-error (lambda (c)
               (incf n)
               (setf scope (mapcar #'restart-name (compute-restarts c)))
               (setf r (find-restart 'continue c))
               (setf retrieved (not (null r))))))
        (cerror \"resume\" \"bad\") :wrong)
       (simple-error () :caught))
       n retrieved (not (null (member 'continue scope))) (not (member r (compute-restarts)))))"
 "(:CAUGHT 1 T T T)")
(image-check "(let ((events nil))
 (handler-bind ((simple-error (lambda (c)
   (push :handler events)
   (unwind-protect (continue c) (push :cleanup events)))))
  (cerror \"resume\" \"bad\") (push :resumed events))
 (reverse events))"
 "(:HANDLER :CLEANUP :RESUMED)")
(image-check "(let ((wanted \"SHADOWING-IMPORT-IT\")) (let* ((p (make-package (concatenate 'string \"LISPECT-PROBE-\" wanted) :use nil))
        (x (make-symbol \"X\")) (other (intern \"X\" p)) (n 0) (choice nil) (old nil))
  (unwind-protect
   (list (handler-bind ((package-error (lambda (c)
          (incf n)
          (dolist (r (compute-restarts c))
            (when (string= (symbol-name (restart-name r)) wanted)
             (setf choice r) (setf old (eq (find-symbol \"X\" p) other)) (invoke-restart r))))))
      (import x p))
     n old (eq (find-symbol \"X\" p) x) (eq (find-symbol \"X\" p) other)
     (not (member choice (compute-restarts))))
   (delete-package p))))"
 "(T 1 T T NIL T)")
(image-check "(let ((wanted \"DONT-IMPORT-IT\")) (let* ((p (make-package (concatenate 'string \"LISPECT-PROBE-\" wanted) :use nil))
        (x (make-symbol \"X\")) (other (intern \"X\" p)) (n 0) (choice nil) (old nil))
  (unwind-protect
   (list (handler-bind ((package-error (lambda (c)
          (incf n)
          (dolist (r (compute-restarts c))
            (when (string= (symbol-name (restart-name r)) wanted)
             (setf choice r) (setf old (eq (find-symbol \"X\" p) other)) (invoke-restart r))))))
      (import x p))
     n old (eq (find-symbol \"X\" p) x) (eq (find-symbol \"X\" p) other)
     (not (member choice (compute-restarts))))
   (delete-package p))))"
 "(T 1 T NIL T T)")
(image-check "(let ((p (make-package \"IMPORT-EVAL-PROBE\" :use nil)))
  (unwind-protect
    (block done
      (handler-bind ((package-error (lambda (c) (declare (ignore c)) (return-from done :caught))))
        (eval '(progn (intern \"X\" \"IMPORT-EVAL-PROBE\") (import (make-symbol \"X\") \"IMPORT-EVAL-PROBE\")))
        :wrong))
    (delete-package p)))"
 ":CAUGHT")
(image-check "(let ((events nil))
 (list (handler-bind ((simple-error (lambda (c) (declare (ignore c)) (push :outer events))))
  (handler-case (cerror \"resume\" \"bad\")
   (simple-error (c) (push (not (null c)) events) :caught)))
  (reverse events)))"
 "(:CAUGHT (T))")
(image-check "(let ((events nil))
 (list (handler-case
  (handler-bind ((simple-error (lambda (c) (declare (ignore c)) (push :inner events))))
   (cerror \"resume\" \"bad\"))
  (simple-error (c) (declare (ignore c)) (push :case events) :caught))
 (reverse events)))"
 "(:CAUGHT (:INNER :CASE))")
(image-check "(handler-case (signal \"condition\") (simple-condition () :caught))"
 ":CAUGHT")
(image-check "(let* ((p (make-package \"PL-Q\" :nicknames '(\"PL-N\") :use nil))
       (q (make-package \"PL-R\" :use (list p))))
 (list (eq (first (package-use-list q)) p)
  (eq (first (package-used-by-list \"PL-N\")) q)
  (handler-case (funcall 'package-use-list) (program-error () :arity))
  (handler-case (funcall 'package-used-by-list \"CL\" nil) (program-error () :arity))
  (handler-case (package-use-list \"PL-MISSING\") (package-error (c) (package-error-package c)))
  (handler-case (package-used-by-list 3) (type-error () :type))))"
 "(T T :ARITY :ARITY \"PL-MISSING\" :TYPE)")
(image-check "(let* ((p (make-package \"DP-Q\" :nicknames '(\"DP-N\") :use nil))
       (x (intern \"X\" p))
       (q (make-package \"DP-R\" :use (list p))))
 (export x p)
 (list
   (handler-bind ((package-error (lambda (c) (continue c)))) (delete-package p))
   (packagep p) (package-name p) (delete-package p)
   (find-package \"DP-N\") (package-use-list q) (symbol-package x)
   (handler-bind ((package-error (lambda (c) (continue c)))) (delete-package \"DP-MISSING\"))))"
 "(T T NIL NIL NIL NIL NIL NIL)")
(image-check "(let* ((p (make-package \"DP-PROBE-A\" :use nil))
 (q (make-package \"DP-PROBE-B\" :use (list p))))
 (list (handler-case (delete-package p) (package-error (c) (eq (package-error-package c) p)))
       (eq (find-package \"DP-PROBE-A\") p) (eq (first (package-use-list q)) p)
       (handler-case (funcall 'delete-package) (program-error () :arity))
       (handler-case (funcall 'delete-package p nil) (program-error () :arity))))"
 "(T T T :ARITY :ARITY)")
(image-check "(let* ((p (make-package \"PP-Q\" :use nil))
       (q (make-package \"PP-R\" :use (list p)))
       (x (intern \"X\" p)) (y (intern \"Y\" p)))
  (export x p)
  (list (prin1-to-string x) (prin1-to-string y)
     (let ((*package* q)) (prin1-to-string x))
     (let ((*package* p)) (prin1-to-string y))
     (princ-to-string x) (prin1-to-string (make-symbol \"Z\"))))"
 "(\"PP-Q:X\" \"PP-Q::Y\" \"X\" \"Y\" \"X\" \"#:Z\")")
(image-check "(let* ((p (make-package \"RN-Q\" :nicknames '(\"RN-N\") :use nil))
       (q (make-package \"RN-R\" :use (list p)))
       (x (intern \"X\" p)))
 (export x p)
 (list (eq p (rename-package \"RN-N\" \"RN-Z\" '(#\\U \"RN-A\")))
   (package-name p) (find-package \"RN-Q\") (find-package \"RN-N\") (eq p (find-package \"RN-A\"))
   (eq p (symbol-package x)) (eq x (find-symbol \"X\" q)) (prin1-to-string x)
   (handler-case (rename-package p \"RN-R\") (package-error (c) (eq (package-error-package c) q)))
   (package-name p)))"
 "(T \"RN-Z\" NIL NIL T T T \"RN-Z:X\" NIL \"RN-Z\")")
(image-check "(let* ((p (make-package \"RN2-Q\" :nicknames '(\"RN2-N\") :use nil))
       (q (make-package \"RN2-R\" :use nil)))
 (list
  (handler-case (rename-package p \"RN2-R\") (package-error (c) (let ((v (package-error-package c))) (cond ((eq v p) :p) ((eq v q) :q) (t v)))))
  (handler-case (rename-package p \"RN2-Z\" '(\"RN2-R\")) (package-error (c) (let ((v (package-error-package c))) (cond ((eq v p) :p) ((eq v q) :q) (t v)))))
  (package-name p) (package-nicknames p)))"
 "(:P :P \"RN2-Q\" (\"RN2-N\"))")
(check-failure "--eval=(unknown-operation 'x)")
(check-failure "--eval=(load \"absent-file-xyz.cl\")")
(check-failure "--eval=(delete-file \"tests/cl-image/start.cl\")")
(let ((cmd (one-arg (arg 0) "--require-true")))
  (push! cmd (node "tests/cl-image/rename-file-overlay.cl"))
  (let ((r (run-process cmd "")))
    (unless (= (tag r) "0") (error (join r "\n")))))
(let ((cmd (one-arg (arg 0) "--require-true")))
  (push! cmd (node "tests/cl-image/rename-file-compiled.cl"))
  (let ((r (run-process cmd "")))
    (unless (= (tag r) "0") (error (join r "\n")))))
(print "Common Lisp image tests passed")

; Symbol metadata accessors reject non-symbols with the actual datum and expected type.
(image-check "(list (mapcar (lambda (x) (handler-case (symbol-package x) (type-error (e) (list (eq x (type-error-datum e)) (type-error-expected-type e))))) '(3 \"s\" (a))) (mapcar (lambda (x) (handler-case (symbol-plist x) (type-error (e) (list (eq x (type-error-datum e)) (type-error-expected-type e))))) '(3 \"s\" (a))) (eq (symbol-package nil) (find-package \"COMMON-LISP\")) (eq (symbol-package :a) (find-package \"KEYWORD\")) (symbol-package (make-symbol \"x\")) (symbol-plist (make-symbol \"x\")))"
 "(((T SYMBOL) (T SYMBOL) (T SYMBOL)) ((T SYMBOL) (T SYMBOL) (T SYMBOL)) T T NIL NIL)")

; SETF SYMBOL-PLIST preserves object identity and evaluates the place first.
(image-check "(let* ((x (make-symbol \"X\")) (y (make-symbol \"X\")) (p (list :a 1)) (order nil)) (list (eq p (setf (symbol-plist (progn (push :place order) x)) (progn (push :value order) p))) (eq p (symbol-plist x)) (symbol-plist y) (get x :a) (reverse order) (handler-case (setf (symbol-plist 3) nil) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (setf (symbol-plist x) nil) (symbol-plist x)))"
 "(T T NIL 1 (:PLACE :VALUE) (3 SYMBOL) NIL NIL)")

; COPY-SYMBOL creates a fresh uninterned identity and optionally copies cells/plist.
(image-check "(let* ((s (make-symbol \"MiXeD\")) (p (list :a (list 1 2))) (fn (lambda (x) (+ x 3)))) (setf (symbol-value s) 42 (symbol-function s) fn (symbol-plist s) p) (let ((a (copy-symbol s)) (b (copy-symbol s t)) (c (copy-symbol :hello t))) (list (symbol-name a) (null (symbol-package a)) (not (eq a s)) (boundp a) (fboundp a) (symbol-plist a) (symbol-value b) (eq (symbol-function b) fn) (funcall b 9) (equal (symbol-plist b) p) (not (eq (symbol-plist b) p)) (eq (second (symbol-plist b)) (second p)) (eq (symbol-value c) :hello) (symbol-value (copy-symbol nil t)) (symbol-value (copy-symbol t t)) (handler-case (copy-symbol 3) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))))))"
 "(\"MiXeD\" T T NIL NIL NIL 42 T 12 T T T T NIL T (3 SYMBOL))")
; #: applies reader case only outside escapes and preserves a fresh identity.
(image-check "(list (symbol-name '#:plain) (symbol-name '#:|x|) (symbol-name '#:ab|cD|e) (symbol-name '#:a\\bC) (symbol-name (copy-symbol '#:|x|)) (eq '#:plain '#:plain) (symbol-package '#:|x|) (symbol-name '#:||))"
 "(\"PLAIN\" \"x\" \"ABcDE\" \"AbC\" \"x\" NIL NIL \"\")")

; SYMBOL-VALUE uses dynamic/global cells and reports actual offending data.
(image-check "(let* ((s (make-symbol \"U\")) (order nil)) (list (handler-case (symbol-value 3) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (setf (symbol-value \"x\") 4) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (symbol-value s) (unbound-variable (e) (eq (cell-error-name e) s))) (setf (symbol-value (progn (push :place order) s)) (progn (push :value order) 5)) order (symbol-value s) (symbol-value :hello) (symbol-value nil) (symbol-value t)))"
 "((3 SYMBOL) (\"x\" SYMBOL) T 5 (:VALUE :PLACE) 5 :HELLO NIL T)")

; MAKE-SYMBOL validates string input and preserves the original spelling.
(image-check "(list (symbol-name (make-symbol \"MiXeD\")) (symbol-package (make-symbol \"CL:FOO\")) (eq (make-symbol \"x\") (make-symbol \"x\")) (handler-case (make-symbol 7) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (make-symbol '(#\\a #\\b #\\c)) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (make-symbol) (program-error (e) :arity)) (handler-case (make-symbol \"\" \"\") (program-error (e) :arity)))"
 "(\"MiXeD\" NIL NIL (7 STRING) ((#\\a #\\b #\\c) STRING) :ARITY :ARITY)")

; GENSYM preserves case and dynamic counter semantics, independent of identity.
(image-check "(let ((*gensym-counter* 12)) (list (symbol-name (gensym \"MiX\")) (symbol-name (gensym 7)) *gensym-counter* (symbol-name (gensym)) *gensym-counter* (eq (gensym 7) (gensym 7)) (symbol-package (gensym)) (handler-case (gensym nil) (type-error (e) (type-error-datum e))) (handler-case (gensym 1 2) (program-error (e) :arity))))"
 "(\"MiX12\" \"G7\" 13 \"G13\" 14 NIL NIL NIL :ARITY)")

; Unparameterized byte type names have the same semantics as list specifiers.
(image-check "(mapcar (lambda (x) (list (typep x 'unsigned-byte) (typep x 'signed-byte) (typep x '(unsigned-byte)))) '(0 -1 10000000000000000000000 a 1.5))"
 "((T T T) (NIL T NIL) (T T T) (NIL NIL NIL) (NIL NIL NIL))")

; GENTEMP creates distinct internal symbols, preserves spelling and skips existing names.
(image-check "(let* ((p (make-package \"GENTEMP-PROBE\" :use nil)) (*gensym-counter* 11) (x (gentemp \"MiXeD\" p)) (y (gentemp \"MiXeD\" p))) (list (subseq (symbol-name x) 0 5) (eq p (symbol-package x)) (not (eq x y)) *gensym-counter* (nth-value 1 (find-symbol (symbol-name x) p)) (handler-case (gentemp 7 p) (type-error (e) (type-error-datum e)))))"
 "(\"MiXeD\" T T 11 :INTERNAL 7)")
(image-check "(let* ((p (make-package \"GT-COLLIDE\" :use nil)) (base (gentemp \"Q\" p)) (n (parse-integer (subseq (symbol-name base) 1))) (occupied (intern (format nil \"Q~D\" (1+ n)) p)) (new (gentemp \"Q\" p))) (list (not (eq occupied new)) (eq (symbol-package new) p) (not (string= (symbol-name occupied) (symbol-name new)))))"
 "(T T T)")

; Escaped keyword spelling and identity follow the actual interned name.
(image-check "(list (symbol-name :|abcdefg|) (symbol-name :|AbC|) (eq :foo :|FOO|) (eq :foo :|foo|) (symbol-name :|foo|) (eq (symbol-package :|foo|) (find-package \"KEYWORD\")) (nth-value 1 (find-symbol \"foo\" \"KEYWORD\")))"
 "(\"abcdefg\" \"AbC\" T NIL \"foo\" T :EXTERNAL)")

; BOUNDP reports the exact non-symbol datum and preserves bound/unbound semantics.
(image-check "(let ((s (make-symbol \"U\"))) (list (mapcar (lambda (x) (handler-case (boundp x) (type-error (e) (list (eq x (type-error-datum e)) (type-error-expected-type e))))) '(3 \"x\" (a))) (boundp nil) (boundp t) (boundp :x) (boundp s) (setf (symbol-value s) nil) (boundp s) (eq (makunbound s) s) (boundp s)))"
 "(((T SYMBOL) (T SYMBOL) (T SYMBOL)) T T T NIL NIL T T NIL)")

; Only a macro expander's primary value is the expanded form.
(image-check "(progn (defmacro m-primary (x) (values x :ignored)) (defmacro m-current (x &environment e) (macroexpand x e)) (macrolet ((m (x) x)) (list (m-primary (+ 2 3)) (symbolp (m-current (m (quote #:foo)))) (boundp (m-current (m (quote #:foo)))))))"
 "(5 T NIL)")

; MAKUNBOUND validates arity and datum before clearing a symbol value cell.
(image-check "(let ((s (make-symbol \"U\"))) (list (handler-case (makunbound 3) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (makunbound) (program-error (e) :arity)) (handler-case (makunbound s nil) (program-error (e) :arity)) (setf (symbol-value s) nil) (boundp s) (eq (makunbound s) s) (boundp s) (handler-case (symbol-value s) (unbound-variable (e) (eq s (cell-error-name e))))))"
 "((3 SYMBOL) :ARITY :ARITY NIL T T NIL T)")

; SET validates two arguments, symbol identity, and dynamic/global cell writes.
(image-check "(let ((s (make-symbol \"U\"))) (list (set s 3) (symbol-value s) (handler-case (set) (program-error () :arity)) (handler-case (set s) (program-error () :arity)) (handler-case (set s 1 2) (program-error () :arity)) (handler-case (set 3 4) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (symbol-value s)))"
 "(3 3 :ARITY :ARITY :ARITY (3 SYMBOL) 3)")

; LET declarations affect the binding, not the symbol's global proclamation.
(image-check "(progn (set 'v :global) (list (let ((v :outer)) (list (let ((v :inner)) (declare (special v)) (list (set 'v :new) v (let ((v :lexical)) (list v (symbol-value 'v))))) v (symbol-value 'v))) (let* ((v :special) (w (symbol-value 'v))) (declare (special v)) (list v w)) (symbol-value 'v)))"
 "(((:NEW :NEW (:LEXICAL :NEW)) :OUTER :GLOBAL) (:SPECIAL :SPECIAL) :GLOBAL)")
; A closure must consult the current dynamic cell, not capture the declared binding.
(image-check "(progn (set 'v :global) (let ((f (let ((v :first)) (declare (special v)) (lambda () v)))) (list (funcall f) (let ((v :second)) (declare (special v)) (funcall f)) (let ((v :lexical)) (funcall f)) (handler-case (let ((v :temporary)) (declare (special v)) (error \"x\")) (error () (symbol-value 'v))))))"
 "(:GLOBAL :SECOND :GLOBAL :GLOBAL)")

; REMPROP removes the first matching pair, retains the shared interior spine,
; and validates arity and the symbol argument.
(image-check "(let* ((s (gensym)) (p (list :bar 1 :foo 0 :baz 2 :foo 3))) (setf (symbol-plist s) p) (list (not (null (remprop s :foo))) (copy-list (symbol-plist s)) (eq p (symbol-plist s)) (not (null (remprop s :foo))) (symbol-plist s) (remprop s :foo) (handler-case (remprop 3 nil) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))) (handler-case (remprop s) (program-error () :arity))))"
 "(T (:BAR 1 :BAZ 2 :FOO 3) T T (:BAR 1 :BAZ 2) NIL (3 SYMBOL) :ARITY)")
(image-check "(let* ((s (gensym)) (p (list :a 0 :b 1))) (setf (symbol-plist s) p) (list (not (null (remprop s :a))) (eq (cddr p) (symbol-plist s)) (not (null (remprop s :b))) (symbol-plist s)))"
 "(T T T NIL)")

; GET/SETF GET capture operands before the value and mutate the first property.
(image-check "(let ((s (gensym)) (i 0) (a nil) (b nil) (c nil) (d nil)) (list (setf (get (progn (setf a (incf i)) s) (progn (setf b (incf i)) :x) (progn (setf c (incf i)) nil)) (progn (setf d (incf i)) 7)) (list a b c d i) (get s :x) (handler-case (get) (program-error () :arity)) (handler-case (get 3 :x) (type-error (e) (list (type-error-datum e) (type-error-expected-type e))))))"
 "(7 (1 2 3 4 4) 7 :ARITY (3 SYMBOL))")
(image-check "(let* ((s (gensym)) (p (list :a nil :a 2 :b 3)) (n 0)) (setf (symbol-plist s) p) (list (get s :a (incf n)) n (setf (get s :a) 9) (eq p (symbol-plist s)) (copy-list p) (get s :absent :default) (setf (get s :new) 5) (eq p (cddr (symbol-plist s))) (symbol-plist s) (handler-case (setf (get 4 :x) 1) (type-error (e) (type-error-datum e)))))"
 "(NIL 1 9 T (:A 9 :A 2 :B 3) :DEFAULT 5 T (:NEW 5 :A 9 :A 2 :B 3) 4)")

; REMF shares property-removal semantics and evaluates each place operand once.
(image-check "(let* ((x (list :a 1 :b 2 :a 3)) (p x)) (list (remf x :b) (eq x p) (remf x :a) x (remf x :z)))" "(T T T (:A 3) NIL)")
(image-check "(let ((p (vector (list :a 1 :b 2))) (i 0) (x nil) (y nil)) (list (remf (aref p (progn (setq x (incf i)) 0)) (progn (setq y (incf i)) :a)) (aref p 0) i x y))" "(T (:B 2) 2 1 2)")
(image-check "(let ((x (list :a 1))) (list (remf x (progn (setq x (list :b 2)) :a)) x))" "(NIL (:B 2))")

; The iterator reports the access status in the iterated package, not
; the symbol's home; shadowed and multiply inherited names are not duplicated.
(image-check "(let* ((a (make-package \"ITER-A\" :use nil)) (b (make-package \"ITER-B\" :use nil)) (c (make-package \"ITER-C\" :use nil)) (x (intern \"X\" a)) (y (intern \"Y\" b)) (z (intern \"Z\" c)) (out nil)) (export x a) (export y b) (use-package (list a b) c) (shadow \"X\" c) (with-package-iterator (next c :internal :external :inherited) (loop (multiple-value-bind (more sym status pkg) (next) (unless more (return)) (push (list (symbol-name sym) status (eq pkg c)) out)))) (list (length out) (not (null (member '(\"X\" :internal t) out :test #'equal))) (not (null (member '(\"Y\" :inherited t) out :test #'equal))) (not (null (member '(\"Z\" :internal t) out :test #'equal)))))" "(3 T T T)")
(image-check "(let ((p (make-package \"ITER-ONE\" :use nil)) (n 0)) (intern \"MiXeD\" p) (with-package-iterator (next (progn (incf n) p) :internal) (multiple-value-bind (more sym status pkg) (next) (list more (symbol-name sym) status (eq pkg p) (next) n))))" "(T \"MiXeD\" :INTERNAL T NIL 1)")
(image-check "(handler-case (with-package-iterator (next \"CL\")) (program-error () :arity))" ":ARITY")

; DO-SYMBOLS accepts every package designator and compares raw case-sensitive names.
(image-check "(let* ((p (make-package \"Q\" :use nil)) (q (make-package \"ITER-EXACT\" :use nil)) (x (intern \"MiXeD\" p)) (result nil)) (export x p) (use-package p q) (do-symbols (s #\\Q) (push (symbol-name s) result)) (do-symbols (s q) (push (symbol-name s) result)) result)" "(\"MiXeD\" \"MiXeD\")")

; Package macros expose their macro functions with the standard two-argument contract.
(image-check "(mapcar (lambda (name) (let ((f (macro-function name))) (list (functionp f) (handler-case (funcall f) (program-error () :arity)) (handler-case (funcall f (list name nil) nil nil) (program-error () :arity))))) '(defpackage do-symbols do-external-symbols do-all-symbols))" "((T :ARITY :ARITY) (T :ARITY :ARITY) (T :ARITY :ARITY) (T :ARITY :ARITY))")

; GETF updates the first property, preserves identity, and evaluates
; generalized place operands, indicator and default exactly once.
(image-check "(let* ((p (list :a nil :a 2 :b 3)) (original p)) (list (setf (getf p :a) 9) (eq p original) (copy-list p) (setf (getf p :c) 4) (eq (cddr p) original) (getf p :absent :default)))" "(9 T (:A 9 :A 2 :B 3) 4 T :DEFAULT)")
(image-check "(let ((p (list (list :a 1))) (i 0) x y z w) (list (setf (getf (car (progn (setq x (incf i)) p)) (progn (setq y (incf i)) :b) (setq z (incf i))) (progn (setq w (incf i)) 3)) (car p) x y z w i))" "(3 (:B 3 :A 1) 1 2 3 4 4)")
(image-check "(let ((p (list :a 1))) (setf (getf p :b) (progn (setq p (list :c 2)) 3)) p)" "(:B 3 :C 2)")
(image-check "(let ((p nil) (n 0)) (push 'x (getf p :a)) (incf (getf p (progn (incf n) :b) 19)) (list (getf p :a) (getf p :b) n))" "((X) 20 1)")
(image-check "(list (handler-case (getf) (program-error () :arity)) (handler-case (getf '(a 1 . b) 'c) (type-error () :type)))" "(:ARITY :TYPE)")

; Bit array operators preserve dimensions, result identity, and type.
(image-check "(mapcar (lambda (f) (funcall f #*0011 #*0101)) '(bit-and bit-andc1 bit-andc2 bit-eqv bit-ior bit-nand bit-nor bit-orc1 bit-orc2 bit-xor))" "(#*0001 #*0100 #*0010 #*1001 #*0111 #*1110 #*1000 #*1101 #*1011 #*0110)")
(image-check "(let* ((a (make-array '(2 2) :element-type 'bit :initial-contents '((0 1) (1 0)))) (b (make-array '(2 2) :element-type 'bit :initial-contents '((1 1) (0 0)))) (c (bit-and a b)) (d (bit-not c t))) (list (array-element-type c) (array-dimensions c) (eq c d) (loop for i below 4 collect (row-major-aref c i)) (loop for i below 4 collect (row-major-aref a i))))" "(BIT (2 2) T (1 0 1 1) (0 1 1 0))")
(image-check "(let ((x 0) y z w (b (copy-seq #*01010))) (list (setf (bit (progn (setf y (incf x)) b) (progn (setf z (incf x)) 1)) (progn (setf w (incf x)) 0)) b x y z w))" "(0 #*00010 3 1 2 3)")
(image-check "(let ((i 0) a b c (v (copy-seq #*001001))) (list (setf (sbit (progn (setf a (incf i)) v) (progn (setf b (incf i)) 1)) (progn (setf c (incf i)) 1)) v i a b c))" "(1 #*011001 3 1 2 3)")

(image-check "(let* ((a (make-array nil :element-type 'bit :initial-element 1)) (b (bit-not a))) (list (array-rank b) (array-element-type b) (aref b) (aref a)))" "(0 BIT 0 1)")
(image-check "(let ((a (copy-seq #*0011)) (b (copy-seq #*0101)) (c (copy-seq #*1111))) (list (eq (bit-xor a b c) c) a b c (eq (bit-not a t) a) a))" "(T #*1100 #*0101 #*0110 T #*1100)")
(image-check "(list (handler-case (bit-and #*0) (program-error () :arity)) (handler-case (bit-xor #*0 #*00) (type-error () :shape)) (handler-case (bit-not #(0 1)) (type-error () :type)))" "(:ARITY :SHAPE :TYPE)")

; Malformed property lists report the offending tail, not a cons which satisfies LIST.
(image-check "(mapcar (lambda (p) (handler-case (getf p :z) (type-error (e) (list (type-error-datum e) (type-error-expected-type e) (typep (type-error-datum e) (type-error-expected-type e)))))) '((a . b) (a 1 . b) (a)))" "((B CONS NIL) (B LIST NIL) (NIL CONS NIL))")

; GET-PROPERTIES searches in plist order and returns the original tail.
(image-check "(let* ((p (list 'a 1 'b 2)) (i (list 'b 'a))) (multiple-value-bind (key value tail) (get-properties p i) (list key value (eq p tail) (multiple-value-list (get-properties p '(z))))))" "(A 1 T (NIL NIL NIL))")
(image-check "(list (handler-case (get-properties '(a 1 . b) '(c)) (type-error () :type)) (handler-case (get-properties '(a 1) '(x . y)) (type-error () :type)) (handler-case (get-properties nil) (program-error () :arity)))" "(:TYPE :TYPE :ARITY)")
(image-check "(handler-case (get-properties '(a 1 b 2) '(x . y)) (type-error (e) (list (type-error-datum e) (type-error-expected-type e) (typep (type-error-datum e) (type-error-expected-type e)))))" "(Y LIST NIL)")

; Rank-two displacement aliases backing storage and returns the actual base.
(image-check "(let* ((a (copy-seq #*01010011)) (b (make-array '(2 2) :element-type 'bit :displaced-to a)) (c (make-array '(2 2) :element-type 'bit :displaced-to a :displaced-index-offset 4))) (bit-and b c t) (let ((p (copy-seq a))) (setf (aref b 1 0) 1) (let ((q (copy-seq a))) (setf (aref a 1) 1) (multiple-value-bind (base offset) (array-displacement c) (list p q (aref b 0 1) (eq a base) offset (array-total-size c))))))" "(#*00010011 #*00110011 1 T 4 4)")
(image-check "(let* ((a (vector 1 2 3 4 5 6)) (b (make-array '(2 2) :displaced-to a :displaced-index-offset 1)) (c (make-array nil :displaced-to b :displaced-index-offset 2))) (setf (aref c) 9) (list a (aref b 1 0) (aref c) (multiple-value-bind (base offset) (array-displacement c) (list (eq b base) offset))))" "(#(1 2 3 9 5 6) 9 9 (T 2))")
; A displaced vector uses backing storage and has its own active length.
(image-check "(let* ((a (vector 1 2 3 4 5 6)) (v (make-array 3 :displaced-to a :displaced-index-offset 1 :fill-pointer 2))) (let ((initial (list (vectorp v) (length v) (array-total-size v) (aref v 2) (fill-pointer v)))) (setf (elt v 1) 8) (fill v 9) (list initial (copy-seq v) (vector-push 7 v) (copy-seq a) (length v) (vector-pop v))))" "((T 2 3 4 2) #(9 9) 2 #(1 9 9 7 5 6) 3 7)")
(image-check "(let* ((a (copy-seq #*10101)) (v (make-array 3 :element-type 'bit :displaced-to a :displaced-index-offset 1))) (bit-not v t) (list (bit-vector-p v) a (copy-seq v) (typep v 'simple-bit-vector)))" "(T #*11011 #*101 NIL)")
; Array shape queries use full dimensions, not fill pointers, and reject large offsets.
(image-check "(let ((a (make-array '(2 3))) (v (make-array 5 :fill-pointer 2))) (list (array-row-major-index a 1 2) (array-in-bounds-p a 1 2) (array-in-bounds-p a 2 0) (array-in-bounds-p a 100000000000000000000 0) (array-row-major-index v 4) (array-row-major-index (make-array nil)) (handler-case (array-row-major-index) (program-error () :arity))))" "(5 T NIL NIL 4 0 :ARITY)")
(image-check "(let* ((b (make-array 10 :element-type '(integer 0 255) :initial-element 1)) (v (make-array 5 :element-type '(integer 0 255) :displaced-to b)) (c (make-array 2 :element-type 'base-char :displaced-to (copy-seq \"abc\")))) (list (typep v '(array (integer 0 255))) (array-element-type v) (upgraded-array-element-type '(integer 0 255)) (typep c '(array base-char))))" "(T (UNSIGNED-BYTE 8) (UNSIGNED-BYTE 8) T)")

; Adjustable arrays retain identity and existing displaced aliases after resize.
(image-check "(let* ((a (make-array 5 :adjustable t :fill-pointer 3 :initial-contents '(a b c d e))) (v (make-array 2 :displaced-to a :displaced-index-offset 1)) (b (adjust-array a 7 :initial-element 'x))) (let ((out (list (eq a b) (adjustable-array-p a) (length a) (array-total-size a) (aref a 4) (aref a 6) (aref v 1)))) (setf (aref a 2) 'z) (list out (aref v 1))))" "((T T 3 7 E X C) Z)")
(image-check "(let* ((a (make-array '(2 2) :adjustable t :initial-contents '((1 2) (3 4)))) (b (adjust-array a '(3 3) :initial-element 0))) (list (eq a b) (array-dimensions a) (aref a 1 1) (aref a 2 2)))" "(T (3 3) 4 0)")
(image-check "(let* ((a (make-array 3 :element-type 'character :adjustable t :initial-contents \"abc\")) (b (adjust-array a 5 :initial-element #\\x))) (list (eq a b) a (array-displacement a)))" "(T \"abcxx\" NIL)")

(image-check "(list (handler-case (array-displacement) (program-error () t)) (handler-case (array-displacement #(1) nil) (program-error () t)))" "(T T)")

(image-check "(loop for x in (list -100000000000000000 #\\w 3 100000000000000000000000000000) collect (handler-case (elt (list 1 2 3) x) (type-error (c) (and (eql x (type-error-datum c)) (not (typep x (type-error-expected-type c)))))))" "(T T T T)")

(image-check "(let ((x (list 1 2 3))) (list (handler-case (setf (elt x 4) 9) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (setf (elt x 1) 7) x))" "((4 (INTEGER 0 2)) 7 (1 7 3))")

(image-check "(let ((x (list 1 2))) (list (eq x (coerce x 'list)) (coerce 7 'integer) (coerce 3/4 'rational) (loop for etype in '(single-float integer rational) collect (coerce 2 etype))))" "(T 7 3/4 (2.0 2 2))")

(image-check "(let ((a (make-array 10 :adjustable t :initial-element nil))) (list (handler-case (adjust-array a 8 :bad t) (program-error () t)) (handler-case (adjust-array a 8 :initial-element) (program-error () t)) (handler-case (adjust-array a 8 :allow-other-keys nil :allow-other-keys t :bad t) (program-error () t)) (length a) (length (adjust-array a 8 :allow-other-keys t :bad t))))" "(T T T 10 8)")

(image-check "(list (character #\\a) (character \"あ\") (character (make-symbol \"あ\")) (character (make-array 1 :element-type 'character :adjustable t :initial-element #\\b)) (handler-case (character \"ab\") (type-error () t)) (handler-case (character) (program-error () t)))" "(#\\a #\\あ #\\あ #\\b T T)")

; Deep ordinary calls must use heap continuations without losing argument order,
; multiple values, or restoring dynamic bindings when a condition unwinds.
(image-check "(progn (defstruct heap-scaffold node car cdr) (defun heap-scaffold-copy (x) (if (consp x) (make-heap-scaffold :node x :car (heap-scaffold-copy (car x)) :cdr (heap-scaffold-copy (cdr x))) (make-heap-scaffold :node x))) (defun heap-scaffold-check (x y) (and (eq x (heap-scaffold-node y)) (or (not (consp x)) (and (heap-scaffold-check (car x) (heap-scaffold-car y)) (heap-scaffold-check (cdr x) (heap-scaffold-cdr y)))))) (let ((x (loop for i from 1 to 300 collect i))) (heap-scaffold-check x (heap-scaffold-copy x))))" "T")
(image-check "(progn (defvar *heap-test* :outside) (defvar *heap-order-test* nil) (defun heap-return-test (n) (if (= n 0) (return-from heap-return-test (values :done 42)) (heap-return-test (1- n)))) (defun heap-bind-test (n *heap-test*) (if (= n 0) (values *heap-test* 7) (heap-bind-test (1- n) n))) (defun heap-error-test (n *heap-test*) (if (= n 0) (error \"test\") (heap-error-test (1- n) n))) (defun heap-order-test (n) (if (= n 0) nil (list (push n *heap-order-test*) (heap-order-test (1- n)) (push (- n) *heap-order-test*)))) (heap-order-test 300) (list (multiple-value-list (heap-return-test 300)) (multiple-value-list (heap-bind-test 300 :initial)) (handler-case (heap-error-test 300 :initial) (error () :caught)) *heap-test* (length *heap-order-test*) (subseq *heap-order-test* 0 3) (nth 299 *heap-order-test*) (nth 300 *heap-order-test*)))" "((:DONE 42) (1 7) :CAUGHT :OUTSIDE 600 (-300 -299 -298) -1 1)")

(image-check "(let* ((a (make-array '(2 2) :element-type 'bit :initial-contents '((0 1) (1 0)))) (b (make-array 2 :element-type 'bit :displaced-to a :displaced-index-offset 2))) (list (sbit a 0 1) (bit b 0) (setf (bit b 1) 1) (sbit a 1 1) (handler-case (sbit b 0) (type-error () t)) (handler-case (bit) (program-error () t))))" "(1 1 1 1 T T)")

(image-check "(let* ((a (list 1)) (b (list 2)) (r (mapcan (function identity) (list a b)))) (list r (eq a r) (eq b (cdr r)) (mapcan (constantly 1) (list (quote a)))))" "((1 2) T T 1)")
(image-check "(list (mapcar (function +) (list 1 2) (list 3)) (mapc (function identity) (list 5 6)) (handler-case (mapcar (function identity) 1) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))))" "((4) (5 6) (1 LIST))")

(image-check "(loop for e1 on (list 1 2 3) and e2 on (list 4 5) collect (list (car e1) (car e2)))" "((1 4) (2 5))")
(image-check "(loop repeat 4 for x = 1 then y and y = 2 then x collect (list x y))" "((1 2) (2 1) (1 2) (2 1))")

(image-check "(list (handler-case (union (list 1 2 3) (list* 4 5 6)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (nunion (list* 1 2 3) (list 4 5 6)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (intersection (list 1 2) (list* 3 4) :test (function eql)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))))" "((6 LIST) (3 LIST) (4 LIST))")

(image-check "(list (handler-case (vector-pop #(1 2 3)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c) (typep (type-error-datum c) (type-error-expected-type c))))) (typep (make-array 2 :fill-pointer 0) (quote (and vector (satisfies array-has-fill-pointer-p)))) (typep 2 (quote (satisfies evenp))) (typep 3 (quote (satisfies evenp))))" "((#(1 2 3) (AND VECTOR (SATISFIES ARRAY-HAS-FILL-POINTER-P)) NIL) T T NIL)")

(image-check "(list (handler-case (array-has-fill-pointer-p nil) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (let ((i 0) x y (a (make-array 3 :fill-pointer 1 :initial-contents (list 1 2 3)))) (list (setf (fill-pointer (progn (setf x (incf i)) a)) (progn (setf y (incf i)) 2)) a i x y)))" "((NIL ARRAY) (2 #(1 2) 2 1 2))")

; PUSHNEW shares ADJOIN's keyword semantics and evaluates the place exactly once.
(image-check "(let ((x (list (list 1 2) (list 3 4)))) (list (pushnew (list 1 9) x :key (function car)) x))" "(((1 2) (3 4)) ((1 2) (3 4)))")
(image-check "(let ((x (vector nil nil nil nil nil)) (y (vector 'a 'b 'c 'd 'e)) (i 1)) (pushnew (aref y (incf i)) (aref x (incf i)) :test (progn (incf i) (function eql))) (list x i))" "(#(NIL NIL NIL (C) NIL) 4)")
(image-check "(let ((x (list 1 2 3))) (list (pushnew 10 x :test (function >)) x))" "((1 2 3) (1 2 3))")
(image-check "(let ((x (list 'a 'b))) (list (handler-case (pushnew 'c x :test (function identity)) (program-error () :program)) x))" "(:PROGRAM (A B))")

(image-check "(let* ((x (list 'a 'b)) (y (list 'c 'd)) (r (nconc x y))) (list r (eq r x) (eq (cddr x) y)))" "((A B C D) T T)")
(image-check "(nconc (cons 'a 'b) (cons 'c 'd) 'e)" "(A C . E)")
(image-check "(let ((x (list 'a 'b 'c))) (nconc x x) (list (eq (cdddr x) x) (list-length x)))" "(T NIL)")
(image-check "(list (list-length nil) (list-length (list 1 2 3)) (handler-case (list-length (cons 1 2)) (type-error (e) (list (type-error-datum e) (type-error-expected-type e)))))" "(0 3 (2 LIST))")

; The standard PUSHNEW macro is callable as an expander, not just a direct evaluator form.
(image-check "(let ((m (macro-function 'pushnew))) (list (functionp m) (handler-case (funcall m) (program-error () :program)) (handler-case (funcall m '(pushnew item place)) (program-error () :program)) (handler-case (funcall m '(pushnew item place) nil nil) (program-error () :program)) (eval (list 'let '((x (list 1 2))) (funcall m '(pushnew 2 x) nil)))))" "(T :PROGRAM :PROGRAM :PROGRAM (1 2))")

(image-check "(let ((i 0) (x (list 'a 'b 'c 'd)) y z) (list (setf (nth (setf y (incf i)) x) (progn (setf z (incf i)) 'z)) y z x))" "(Z 1 2 (A Z C D))")
(image-check "(let ((i 0) (x (list 1 2 3))) (list (setf (nth (incf i) x) (incf i)) i x))" "(2 2 (1 2 3))")

; Composed PUSHNEW place: GETF default, NTH subform order, and no store on nonlocal exit.
(image-check "(progn (defun composed-place-check (abortp) (let ((trace nil) (cells (list nil (list :keep :ok)))) (flet ((mark (tag value) (push tag trace) value)) (let ((result (catch 'skip-place (pushnew (mark :item 7) (getf (nth (mark :index 1) (mark :list cells)) (mark :indicator :seen) (mark :default (list 8))) :test (progn (mark :test nil) (if abortp (throw 'skip-place :cancelled) #'eql)))))) (list (reverse trace) result (getf (second cells) :seen :absent) (getf (second cells) :keep)))))) (list (composed-place-check nil) (composed-place-check t)))" "(((:ITEM :INDEX :LIST :INDICATOR :DEFAULT :TEST) (7 8) (7 8) :OK) ((:ITEM :INDEX :LIST :INDICATOR :DEFAULT :TEST) :CANCELLED :ABSENT :OK))")

(image-check "(let ((x (list (list 1 2) 3))) (list (setf (caar x) 9) x))" "(9 ((9 2) 3))")
(image-check "(let ((x (list (list 1 2))) (i 0)) (list (setf (cdar (progn (incf i) x)) (progn (incf i) (list 7))) i x))" "((7) 2 ((1 7)))")
(image-check "(let* ((old (list 'a)) (x (list old))) (setf (caar x) (progn (setf (car x) (list 'new)) 'changed)) (list old x))" "((CHANGED) ((NEW)))")
(image-check "(let ((x (list (list (list (list 'a)))))) (setf (caaaar x) 'b) x)" "((((B))))")

(image-check "(list (handler-case (last '(a b) -1) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (last) (program-error () :arity)) (handler-case (last '(a b) 1 nil) (program-error () :arity)))" "((-1 UNSIGNED-BYTE) :ARITY :ARITY)")
(image-check "(handler-case (append '(a . b) '(z)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))" "(B LIST)")
(image-check "(let* ((x (list 1 2)) (y (list 3 4)) (z (append x y))) (list z (eq (cddr z) y) (eq x z) x (last (list* 1 2 3) 0) (eq x (last x 100000000000000000000000))))" "((1 2 3 4) T NIL (1 2) 3 T)")


(image-check "(list (handler-case (butlast 'a 0) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (nbutlast 2 10) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (ldiff 'a 'a) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (ldiff nil) (program-error () :arity)))" "((A LIST) (2 LIST) (A LIST) :ARITY)")
(image-check "(list (butlast '(a b . c) 0) (butlast '(a b . c) 1) (ldiff '(a b . c) 'c) (ldiff '(a b . c) 'd) (let ((x (list* 'a 'b 'c))) (list (eq x (nbutlast x 1)) x)))" "((A B . C) (A) (A B) (A B . C) (T (A)))")
(image-check "(list (handler-case (funcall #'butlast 'a 0) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (apply #'nbutlast '(2 10)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (funcall 'ldiff 'a 'a) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))))" "((A LIST) (2 LIST) (A LIST))")


(image-check "(let ((x (vector nil nil nil nil)) (y (vector 'a 'b 'c 'd)) (i 1)) (push (aref y (incf i)) (aref x (incf i))) (list x y i))" "(#(NIL NIL NIL (C)) #(A B C D) 3)")
(image-check "(let ((i 0) (a (vector (list 'a 'b 'c)))) (pop (aref a (progn (incf i) 0))) (list a i))" "(#((B C)) 1)")
(image-check "(macrolet ((%m (z) z) (%n (z) z)) (let ((x (list 'a 'b))) (list (push 'z (%m (%n x))) (pop (%m (%n x))) x)))" "((Z A B) Z (A B))")
(image-check "(let ((v (vector 10)) (i 0)) (list (incf (aref v (progn (incf i) 0)) 3) (decf (aref v (progn (incf i) 0)) 1) v i))" "(13 12 #(12) 2)")


(image-check "(list (handler-case (nthcdr -1 '(a b)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (nthcdr 'a '(a b)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (nthcdr 3 '(a . b)) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) (handler-case (nthcdr 0 'a) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))))" "((-1 UNSIGNED-BYTE) (A UNSIGNED-BYTE) (B LIST) (A LIST))")
(image-check "(list (nthcdr 1 '(a . b)) (nthcdr 100000000000000000000000 '(a b)) (nthcdr 0 nil) (make-list 3 :initial-element 'z))" "(B NIL NIL (Z Z Z))")
(image-check "(handler-case (make-list 'a) (type-error (c) (list (type-error-datum c) (type-error-expected-type c))))" "(A UNSIGNED-BYTE)")

(image-check "(let* ((raw (make-array 11 :element-type 'character :initial-contents \"XXTEST1XXXX\")) (name (make-array 5 :element-type 'character :displaced-to raw :displaced-index-offset 2)) (nick (make-array 4 :element-type 'character :displaced-to raw :displaced-index-offset 3)) (p (make-package name :nicknames (list nick) :use nil))) (list (package-name p) (eq p (find-package name)) (eq p (find-package nick)) (package-use-list name) (package-shadowing-symbols nick) (delete-package name)))" "(\"TEST1\" T T NIL NIL T)")

(image-check "(list (let ((x 0)) (list (incf x (setf x 1)) x)) (let ((x 0)) (list (decf x (setf x 1)) x)) (let ((v (vector 0)) (i 0)) (list (incf (aref v (progn (incf i) 0)) (setf (aref v 0) 5)) v i)) (let ((v (list :a 0))) (list (decf (getf v :a) (setf (getf v :a) 3)) v)))" "((2 2) (0 0) (10 #(10) 1) (0 (:A 0)))")

(image-check "(let* ((a (make-array 6 :element-type 'character :initial-contents \"TEST1X\" :adjustable t :fill-pointer 5)) (b (make-array 5 :element-type 'character :displaced-to (make-array 9 :element-type 'character :initial-contents \"XXTEST1YY\") :displaced-index-offset 2))) (list (string= a \"TEST1\") (string= b \"TEST1\") (string-equal a \"test1\") (string< a \"TEST2\") (string/= b \"TESA1\")))" "(T T T 4 3)")
(image-check "(list (handler-case (funcall 'find-package) (program-error () :arity)) (handler-case (funcall 'find-package \"CL\" nil) (program-error () :arity)))" "(:ARITY :ARITY)")

(image-check "(mapcar (lambda (args) (handler-case (apply (function string-equal) args) (program-error () :program-error))) '((\"a\" \"b\" nil nil) (\"a\" \"b\" 1 nil) (\"a\" \"b\" :allow-other-keys nil :allow-other-keys t :foo bar) (\"a\" \"A\" :allow-other-keys t :foo bar) (\"za\" \"A\" :start1 1 :start1 0) (\"a\" \"A\" :foo bar :allow-other-keys t)))" "(:PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR T T T)")

(image-check "(list (format nil \"~x\" 255) (format nil \"~X\" -255) (format nil \"~X\" (expt 2 100)) (format nil \"~X\" 0) (format nil \"~X\" 'foo) (format nil \"~8X\" 42) (format nil \"~@X\" 42) (format nil \"~:X\" 123456789))" "(\"FF\" \"-FF\" \"10000000000000000000000000\" \"0\" \"FOO\" \"      2A\" \"+2A\" \"7,5BC,D15\")")
(image-check "(list (format nil \"~8,'0X\" 255) (format nil \"~,,',,2:X\" 74565) (format nil \"~8,':,'@,2:@X\" 74565) (format nil \"~v,v,v,v:x\" nil nil nil nil 74565) (format nil \"~6,'界X\" 255) (format nil \"~,,,#:X\" 78187493520 nil nil) (format nil \"~4X\" 'foo) (format nil \"~vX\" nil 42) (format nil \"~6,'@X\" -42))" "(\"000000FF\" \"1,23,45\" \"+1@23@45\" \"12,345\" \"界界界界FF\" \"1,234,567,890\" \"FOO\" \"2A\" \"@@@-2A\")")
(image-check "(list (format nil \"~-1X\" 4660) (format nil \"~-1000000000000000000x\" 4660) (format nil \"~vx\" (1- most-negative-fixnum) 4660))" "(\"1234\" \"1234\" \"1234\")")
(image-check "(list *read-base* (let ((*read-base* 16)) (mapcar #'read-from-string '(\"FF\" \"-ABC\" \"+123\" \"1E3\" \"10.\" \"10/4\" \"|FF|\" \"G\" \"#xFE\"))) (let ((*read-base* 2)) (mapcar #'read-from-string '(\"101\" \"11/10\" \"123.\" \"FOO\"))) (let ((*read-base* 36)) (read-from-string \"Z\")) (let ((*read-base* 16)) (with-standard-io-syntax (read-from-string \"10\"))) *read-base*)" "(10 (255 -2748 291 483 10 4 FF G 254) (5 3/2 123 FOO) 35 10 10)")
(image-check "(list (remove #\\, \"12,345\") (stringp (remove #\\, \"12,345\")) (string= \"12345\" (remove #\\, \"12,345\")) (remove-if #'digit-char-p \"a1b2\") (remove-if-not #'digit-char-p \"a1b2\") (remove #\\a \"ababa\" :count 1 :from-end t) (remove #\\a (make-array 4 :element-type 'character :initial-contents \"abab\" :fill-pointer 3)) (remove 1 #(1 2 1 3)) (remove 1 '(1 2 1 3)))" "(\"12345\" T T \"ab\" \"12\" \"abab\" \"b\" #(2 3) (2 3))")
(image-check "(list (handler-case (remove 'a nil 'bad t) (program-error () :program-error)) (handler-case (remove 'a nil nil t) (program-error () :program-error)) (handler-case (remove 'a nil 'bad t :allow-other-keys nil) (program-error () :program-error)) (handler-case (remove 'a nil 1 2) (program-error () :program-error)) (remove 'a nil :bad t :allow-other-keys t) (handler-case (remove 'a 42) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))))" "(:PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR NIL (42 SEQUENCE))")
(image-check "(list (expt 2 0) (expt 2.0 0) (expt 2.0d0 0) (expt 2 0.0) (expt 2.0 0.0d0) (expt 2.0 -3) (expt -2.0d0 3) (expt 2/3 -2) (handler-case (expt most-positive-single-float 2) (floating-point-overflow () :overflow)) (handler-case (expt least-positive-single-float 2) (floating-point-underflow () :underflow)) (handler-case (expt 0.0 -1) (division-by-zero () :zero)) (expt 0.0 0.0))" "(1 1.0 1.0d0 1.0 1.0d0 0.125 -8.0d0 9/4 :OVERFLOW 0.0 :ZERO 1.0)")

(image-check "(list (expt #c(1 1) 0) (expt #c(1.0 1.0) 0) (expt #c(1.0d0 1.0d0) 0) (expt #c(1 1) 1) (expt #c(0 2) 2) (expt #c(1 1) 2) (expt #c(1/2 1/3) 3) (expt #c(1 1) -2) (handler-case (expt #c(0.0 0.0) -1) (division-by-zero () :zero)))" "(1 #C(1.0 0.0) #C(1.0d0 0.0d0) #C(1 1) -4 #C(0 2) #C(-1/24 23/108) #C(0 -1/2) :ZERO)")

(image-check "(let* ((*print-pretty* nil) (a (make-array 0 :element-type nil)) (b (make-array 2 :element-type nil)) (c (make-array '(0 2) :element-type nil)) (d (make-array 0 :element-type nil :adjustable t)) (e (make-array 0 :element-type nil :fill-pointer 0)) (f (make-array 0))) (list (mapcar #'array-element-type (list a b c d e f)) (mapcar #'stringp (list a b c d e f)) (mapcar (lambda (v) (typep v 'simple-string)) (list a b c d e f)) (mapcar (lambda (v) (typep v 'base-string)) (list a b c d e f)) (mapcar (lambda (v) (typep v 'simple-base-string)) (list a b c d e f)) (mapcar #'array-dimensions (list a b c d e f)) (handler-case (funcall (symbol-function 'string=) a \"\") (error () :error)) (handler-case (funcall (symbol-function 'string=) d a) (error () :error)) (handler-case (funcall (symbol-function 'string=) e a) (error () :error)) (handler-case (funcall (symbol-function 'string<) a \"a\") (error () :error)) (handler-case (aref b 0) (error () :error)) (handler-case (setf (aref b 0) nil) (error () :error)) (handler-case (make-array 1 :element-type nil :initial-element nil) (error () :error)) (array-element-type (copy-seq a)) (upgraded-array-element-type nil)))" "((NIL NIL NIL NIL NIL T) (NIL NIL NIL NIL NIL NIL) (NIL NIL NIL NIL NIL NIL) (NIL NIL NIL NIL NIL NIL) (NIL NIL NIL NIL NIL NIL) ((0) (2) (0 2) (0) (0) (0)) :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR NIL NIL)")
(image-check "(list (make-sequence 'vector 2 :initial-element nil) (array-element-type (make-sequence 'vector 0)) (array-element-type (make-sequence '(vector nil) 0)) (array-element-type (make-array 0 :element-type nil)))" "(#(NIL NIL) T NIL NIL)")

(image-check "(progn (defpackage \"DP1\" (:use) (:export \"A\" \"B\" \"C\") (:intern \"E\")) (defpackage \"DP2\" (:use) (:export \"A\" \"D\" \"G\") (:intern \"H\")) (defpackage \"DP3\" (:use) (:export \"L\") (:intern \"O\")) (defun check-dp (name specs) (let ((p (eval (list* 'defpackage name specs)))) (list (sort (mapcar #'symbol-name (package-shadowing-symbols p)) #'string<) (mapcar (lambda (n) (multiple-value-bind (s status) (find-symbol n p) (list n status (and status (if (eq (symbol-package s) p) :own (package-name (symbol-package s))))))) '(\"A\" \"B\" \"C\" \"D\" \"G\" \"H\" \"L\" \"O\" \"E\"))))) (let* ((*print-pretty* nil) (specs '((:use \"DP1\" \"DP2\") (:shadow \"B\") (:shadowing-import-from \"DP2\" \"A\") (:import-from \"DP3\" \"L\" \"O\") (:intern \"D\" \"H\") (:export \"L\" \"C\")))) (list (check-dp \"DPH1\" specs) (check-dp \"DPH2\" (reverse specs)))))" "(((\"A\" \"B\") ((\"A\" :INTERNAL \"DP2\") (\"B\" :INTERNAL :OWN) (\"C\" :EXTERNAL \"DP1\") (\"D\" :INHERITED \"DP2\") (\"G\" :INHERITED \"DP2\") (\"H\" :INTERNAL :OWN) (\"L\" :EXTERNAL \"DP3\") (\"O\" :INTERNAL \"DP3\") (\"E\" NIL NIL))) ((\"A\" \"B\") ((\"A\" :INTERNAL \"DP2\") (\"B\" :INTERNAL :OWN) (\"C\" :EXTERNAL \"DP1\") (\"D\" :INHERITED \"DP2\") (\"G\" :INHERITED \"DP2\") (\"H\" :INTERNAL :OWN) (\"L\" :EXTERNAL \"DP3\") (\"O\" :INTERNAL \"DP3\") (\"E\" NIL NIL))))")

(image-check "(progn (defpackage \"DPE1\" (:use) (:export \"A\")) (let ((*print-pretty* nil)) (mapcar (lambda (form) (handler-case (progn (eval form) :ok) (program-error () :program-error) (package-error () :package-error))) '( (defpackage \"E1\" (:use) (:size 10) (:size 20)) (defpackage \"E2\" (:use) (:documentation \"a\") (:documentation \"b\")) (defpackage \"E3\" (:use) (:nicknames \"DPE1\")) (defpackage \"E4\" (:use) (:shadow \"A\") (:shadowing-import-from \"DPE1\" \"A\")) (defpackage \"E5\" (:use) (:shadow \"A\") (:import-from \"DPE1\" \"A\")) (defpackage \"E6\" (:use) (:shadow \"A\") (:intern \"A\")) (defpackage \"E7\" (:use) (:shadowing-import-from \"DPE1\" \"A\") (:import-from \"DPE1\" \"A\")) (defpackage \"E8\" (:use) (:shadowing-import-from \"DPE1\" \"A\") (:intern \"A\")) (defpackage \"E9\" (:use) (:import-from \"DPE1\" \"A\") (:intern \"A\")) (defpackage \"E10\" (:use) (:export \"A\") (:intern \"A\")) (defpackage \"E11\" (:use) (:shadow \"A\") (:export \"A\"))))))" "(:PROGRAM-ERROR :PROGRAM-ERROR :PACKAGE-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :OK)")

(image-check "(let ((*print-pretty* nil)) (list (subst \"Z\" 100 (list 1 2) :test-not #'eql) (subst '(1 2) '(foo . bar) '((foo . baz) (foo . bar) (bar . foo) (baz foo . bar)) :test #'equal) (subst 'foo \"aaa\" '((1 . 2) (4 . 5) (6 7 8 9 10 (11 12))) :key (lambda (x) (if (and (numberp x) (evenp x)) \"aaa\" nil)) :test #'string=) (subst 'x 10 '(1 2 10 20 30 4) :test (lambda (x y) (and (realp x) (realp y) (< x y)))) (let ((a (list 1 2 3))) (eq a (subst 9 8 a))) (let ((a (make-list 1000 :initial-element 1))) (length (subst 2 1 a))) (mapcar (lambda (args) (handler-case (progn (apply #'subst args) :ok) (program-error () :error))) (list '() '(a) '(a b) '(a b nil :foo nil) '(a b nil :test) '(a b nil 1) '(a b nil :bad t :allow-other-keys nil) (list 'a 'b '(a b) :test #'identity) (list 'a 'b '(a b) :test-not #'identity) (list 'a 'b '(a b) :key #'equal)))))" "(\"Z\" ((FOO . BAZ) (1 2) (BAR . FOO) (BAZ 1 2)) ((1 . FOO) (FOO . 5) (FOO 7 FOO 9 FOO (11 FOO))) (1 2 10 X X 4) T 1000 (:ERROR :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR :ERROR))")
; A dynamic sub-budget cannot replenish the parent budget or poison a
; following call after its error was handled.
(let ((cmd (one-arg (arg 0) "--eval-step-limit=32")))
  (push! cmd (node "--eval=(list (ignore-errors (eval '(loop repeat 500 do nil))) (eval '(+ 4 3)))"))
  (let ((reply (run-process cmd "")))
    (assert (and (= (tag reply) "0") (= (tag (at reply 0)) "(NIL 7)\n")))))
(check-failure "--eval-step-limit=0")
