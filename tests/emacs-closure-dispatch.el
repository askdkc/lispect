;;; emacs-closure-dispatch.el --- Exercise native forwarding -*- lexical-binding: t; -*-
(require 'cl-lib)
(let* ((many (apply-partially #'list 2 3))
       (empty (apply-partially #'identity nil))
       (bad (apply-partially #'error "expected"))
       (escape (apply-partially #'throw 'done 7))
       (old (symbol-function 'lispect--invoke-native))
       (fallbacks 0))
  ;; Use the actual core dispatcher. Counting the portable entry also
  ;; distinguishes a native nil return from a cache miss.
  (cl-assert (subr-native-elisp-p (symbol-function 'apply-partially)))
  (cl-letf (((symbol-function 'lispect--invoke-native)
             (lambda (state args)
               (cl-incf fallbacks)
               (funcall old state args))))
    (cl-assert (equal (funcall many 4) '(2 3 4)))
    (cl-assert (null (funcall empty)))
    (cl-assert (equal (eval (list many 5)) '(2 3 5)))
    (cl-assert (equal (condition-case e (funcall bad) (error (cadr e))) "expected"))
    (cl-assert (= 7 (catch 'done (funcall escape))))
    (garbage-collect)
    (cl-assert (= 130 (length (apply many (number-sequence 1 128)))))
    (cl-assert (zerop fallbacks))
    (cl-assert (= 131 (length (apply many (number-sequence 1 129)))))
    (cl-assert (equal (apply many (number-sequence 1 4096))
                      (append '(2 3) (number-sequence 1 4096))))
    (cl-assert (zerop fallbacks))
    ;; Confirm that the evaluator still runs arbitrary user functions.
    (let ((other (make-interpreted-closure
                  '(&rest lispect--args) '((list '[1 2] lispect--args)) '(t))))
      (cl-assert (equal (funcall other 'x) '([1 2] (x)))))
    (let ((state (cadr (cadr (car (aref many 1))))))
      (cl-assert (vectorp state))
      ;; A fresh process may not have loaded a positive unit yet. Simulate
      ;; a missing dumped key and check the native resolver signals
      ;; without calling the portable forwarding form.
      (let ((lispect--inner-functions (make-hash-table :test #'equal)))
        (cl-assert (condition-case err (progn (funcall many) nil)
                     (error (string-prefix-p "Unknown dumped Lispect closure" (error-message-string err)))))
        (cl-assert (zerop fallbacks)))
      (cl-assert (equal (funcall many 6) '(2 3 6)))
      (cl-assert (zerop fallbacks))
      ;; The largest direct frame uses 257 words including the target.
      ;; The additional values reach the &rest parameter of the body.
      (let* ((fn (lispect--resolve-inner (aref state 0)))
             (prefix (append (substring state 1) (number-sequence 1 126)))
             (wide (apply #'lispect--partial fn prefix))
             (oversized (apply #'lispect--partial fn (append prefix '(127))))
             (args (number-sequence 127 254)))
        (cl-assert (equal (apply wide args) (append '(2 3) (number-sequence 1 254))))
        (cl-assert (zerop fallbacks))
        (cl-letf (((symbol-function 'lispect--invoke-command)
                   (lambda (&rest _) (error "Command unexpectedly interpreted"))))
          (let ((cmd (apply #'lispect--documented fn "Dynamic" '(&rest args) nil prefix)))
            (cl-assert (equal (apply cmd args) (apply wide args)))
            (cl-assert (equal (apply cmd (number-sequence 1 4096))
                              (apply wide (number-sequence 1 4096))))))
        (cl-assert (= (length (funcall oversized)) 129))
        (cl-assert (= fallbacks 1)))
      ;; A recognizable key alone must not bypass a different body or
      ;; pick captures from the wrong environment. Test actual fallback
      ;; evaluation with the same registered target and argument list.
      (let* ((target (lispect--resolve-inner (aref state 0)))
             (cmd (apply #'lispect--documented target "Example" '(x &optional y)
                         nil (append (substring state 1) nil)))
             (params (aref cmd 0)) (body (aref cmd 1)) (env (aref cmd 2)))
        (cl-assert (equal (func-arity cmd) '(1 . 2)))
        (cl-assert (condition-case nil (progn (funcall cmd) nil)
                     (wrong-number-of-arguments t)))
        (cl-assert (condition-case nil (progn (funcall cmd 1 2 3) nil)
                     (wrong-number-of-arguments t)))
        (cl-letf (((symbol-function 'lispect--invoke-command) (lambda (&rest _) 'fallback)))
          (cl-assert (equal (funcall cmd 4 5) '(2 3 4 5)))
          (let ((changed (copy-tree body)))
            (setcar (nthcdr 2 (car changed)) nil)
            (cl-assert (eq 'fallback
                           (funcall (make-interpreted-closure params changed env) 4 5))))
          (cl-assert (eq 'fallback
                         (funcall (make-interpreted-closure params body
                                                           (cons '(extra . nil) env)) 4 5)))
          (let ((reordered (copy-tree body)))
            (setcar (nthcdr 4 (car reordered)) '(list y x))
            (cl-assert (eq 'fallback
                           (funcall (make-interpreted-closure params reordered env) 4 5))))))
      ;; Malformed states must never supply a native target or a span.
      (cl-letf (((symbol-function 'lispect--invoke-native) (lambda (_s _args) 'fallback)))
        (dolist (invalid (list [] [nil] [42] [(2 . 3)] (make-bool-vector 9 t)
                               (make-hash-table) (make-vector 130 (aref state 0))))
          (let ((f (make-interpreted-closure
                    '(&rest lispect--args)
                    (list (list 'lispect--invoke-native (list 'quote invalid) 'lispect--args))
                    '(t))))
            (cl-assert (eq 'fallback (funcall f)))))))))
(princ "Native capture forwarding, nil, GC, nonlocal exits, limits and fallback passed\n")
