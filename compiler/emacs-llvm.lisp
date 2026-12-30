(defun ml-check-op ((x node) (ops node)) unit
  (when (group? x)
    (let ((op (head x)))
      (require (found (lookup ops op)) (cat "native: unexpected operation " op))
      (when (or (= op "and") (= op "or"))
        (require (>= (size x) 3) "native: expected boolean operands"))
      (when (or (= op "logior") (= op "logand") (= op "<=")) (arity x 2))
      (when (= op "shr")
        (require (and (= (size x) 3) (integer? (get x 2)) (>= (pos (at x 2)) 0) (< (pos (at x 2)) 64))
                 "native: invalid shift"))
      (cond ((= op "let*")
             (require (and (>= (size x) 3) (group? (at x 1))) "native: invalid bindings")
             (each (at x 1) (lambda ((binding node)) unit (ml-check-op (at binding 1) ops))))
            ((= op "fold")
             (require (and (>= (size x) 4) (= (size (at x 1)) 3) (= (size (at x 2)) 2))
                      "native: invalid fold")
             (ml-check-op (at (at x 1) 1) ops) (ml-check-op (at (at x 1) 2) ops)
             (ml-check-op (at (at x 2) 1) ops))
            (else (progn0)))
      (fold (i (cond ((= op "fold") 3) ((= op "let*") 2) (else 1)) (size x)) (k 0)
        (ml-check-op (at x i) ops) 0)
      (progn0))))

; Lower checked mark-stack Lispect directly to LLVM. Named SSA values
; avoid collisions with anonymous temporaries in the host translation unit.
; Alloca slots for value-producing branches are promoted by LLVM.
(defun ml-id ((c node)) str
  (move c (+ (pos c) 1)) (cat "v" (tag c)))
(defun ml-out ((c node) (line0 str)) unit
  ; The typed object backend requires an explicit memory alignment.
  (put (at c 0) (if (begins line0 "store i64 ") (cat line0 ", align 8") line0)))
(defun ml-value ((c node) (rhs str)) str
  (let ((v (cat "%" (ml-id c))))
    (ml-out c (cat4 v " = " rhs (if (begins rhs "load i64, ptr ") ", align 8" ""))) v))
(defun ml-test ((c node) (v str)) str
  (ml-value c (cat3 "icmp ne i64 " v ", 0")))
(defun ml-seq ((c node) (env node) (x node) (start i64)) str
  (fold (i start (size x)) (last "0") (ml-expr c env (at x i))))
(defun ml-branch ((c node) (env node) (x node)) str
  (let* ((op (head x)) (yes (ml-id c)) (no (ml-id c)) (end (ml-id c))
         (slot (cat "%" (ml-id c)))
         (test (ml-test c (ml-expr c env (at x 1)))))
    (put (at c 1) (cat slot " = alloca i64, align 8"))
    (ml-out c (cat4 "br i1 " test ", label %" (cat3 yes ", label %" no)))
    (ml-out c (cat yes ":"))
    (let ((v (cond ((= op "unless") "0") ((= op "when") (ml-seq c env x 2))
                   (else (ml-expr c env (at x 2))))))
      (ml-out c (cat4 "store i64 " v ", ptr " slot)))
    (ml-out c (cat "br label %" end))
    (ml-out c (cat no ":"))
    (let ((v (cond ((= op "when") "0") ((= op "unless") (ml-seq c env x 2))
                   (else (ml-expr c env (at x 3))))))
      (ml-out c (cat4 "store i64 " v ", ptr " slot)))
    (ml-out c (cat "br label %" end))
    (ml-out c (cat end ":"))
    (ml-value c (cat "load i64, ptr " slot))))

(defun ml-call ((c node) (env node) (x node)) str
  (let* ((op (head x)) (args (node "")) (typed (node ""))
         (binary (lookup (at c 2) op)))
    (fold (i 1 (size x)) (k 0)
      (let ((v (ml-expr c env (at x i))))
        (put args v) (put typed (cat "i64 " v))) 0)
    (if (found binary)
      (let ((v (ml-value c (cat4 (get binary 0) " i64 " (get args 0) (cat ", " (get args 1))))))
        (if (begins (get binary 0) "icmp") (ml-value c (cat3 "zext i1 " v " to i64")) v))
      (let ((fn (if (begins op "lp_") (cat "ml_" op) op)))
        (ml-value c (cat4 "call i64 @" fn "(" (cat (join typed ", ") ")")))))))

; Allocate the induction variable and accumulator once in the entry
; block. LLVM promotes these into loop phis, including nested folds.
(defun ml-slot ((c node)) str
  (let ((p (cat "%" (ml-id c))))
    (put (at c 1) (cat p " = alloca i64, align 8")) p))
(defun ml-fold ((c node) (env node) (x node)) str
  (let* ((it (at x 1)) (acc (at x 2)) (scope0 (copy env))
         (start (ml-expr c env (at it 1))) (stop (ml-expr c env (at it 2)))
         (seed (ml-expr c env (at acc 1))) (index (ml-slot c)) (state (ml-slot c))
         (again (ml-id c)) (body (ml-id c)) (end (ml-id c)))
    (ml-out c (cat4 "store i64 " start ", ptr " index))
    (ml-out c (cat4 "store i64 " seed ", ptr " state))
    (ml-out c (cat "br label %" again))
    (ml-out c (cat again ":"))
    (let* ((i (ml-value c (cat "load i64, ptr " index)))
           (value (ml-value c (cat "load i64, ptr " state)))
           (more (ml-value c (cat4 "icmp slt i64 " i ", " stop))))
      (ml-out c (cat4 "br i1 " more ", label %" (cat3 body ", label %" end)))
      (ml-out c (cat body ":"))
      (push! scope0 (one (head it) (node i)))
      (push! scope0 (one (head acc) (node value)))
      (let* ((next (ml-seq c scope0 x 3)) (inc (ml-value c (cat3 "add i64 " i ", 1"))))
        (ml-out c (cat4 "store i64 " next ", ptr " state))
        (ml-out c (cat4 "store i64 " inc ", ptr " index)))
      (ml-out c (cat "br label %" again))
      (ml-out c (cat end ":")) value)))

(defun ml-expr ((c node) (env node) (x node)) str
  (let ((op (head x)))
    (cond ((integer? (tag x)) (tag x))
          ((not (group? x)) (get (lookup env (tag x)) 0))
          ((= op "progn") (ml-seq c env x 1))
          ((= op "let*")
           (let ((scope0 (copy env)))
             (each (at x 1) (lambda ((b node)) unit
               (let ((rhs (ml-expr c scope0 (at b 1)))) (push! scope0 (one (head b) (node rhs))))))
             (ml-seq c scope0 x 2)))
          ((or (= op "when") (= op "unless") (= op "if")) (ml-branch c env x))
          ((or (= op "and") (= op "or"))
           (let ((tree (fold (j 2 (size x)) (rhs (at x (- (size x) 1)))
             (let ((test (at x (- (size x) j))))
               (if (= op "and") (iv-if test rhs (node "0")) (iv-if test (node "1") rhs))))))
             (ml-expr c env tree)))
          ((= op "fold") (ml-fold c env x))
          ((= op "while")
           (let ((loop0 (ml-id c)) (body (ml-id c)) (end (ml-id c)))
             (ml-out c (cat "br label %" loop0)) (ml-out c (cat loop0 ":"))
             (let ((test (ml-test c (ml-expr c env (at x 1)))))
               (ml-out c (cat4 "br i1 " test ", label %" (cat3 body ", label %" end))))
             (ml-out c (cat body ":")) (ml-seq c env x 2)
             (ml-out c (cat "br label %" loop0)) (ml-out c (cat end ":")) "0"))
          (else (ml-call c env x)))))

; The item dialect permits self recursion only in a result position.
; Inspect every argument, including the initializers of let* bindings.
(defun ml-tail-count ((x node) (name str) (tail bool)) i64
  (if (not (group? x)) 0
    (let ((op (head x)))
      (when (= op name) (require tail "DEFUN: non-tail recursion"))
      (fold (i 0 (size x)) (n (if (= op name) 1 0))
        (+ n (ml-tail-count (at x i) name
               (and tail (or (and (= op "if") (>= i 2))
                             (and (= op "let*") (= i (- (size x) 1)))))))))))

; Lower self calls in tail position to parallel parameter updates.
; Evaluate every argument before replacing any of the current values.
(defun ml-tail ((c node) (env node) (x node) (name str) (slots node)) unit
  (cond
    ((= (head x) name)
     (let ((args (node "")))
       (fold (i 1 (size x)) (k 0) (put args (ml-expr c env (at x i))) 0)
       (fold (i 0 (size slots)) (k 0)
         (ml-out c (cat4 "store i64 " (get args i) ", ptr " (get slots i))) 0)
       (ml-out c "br label %again")))
    ((= (head x) "if")
     (let ((yes (ml-id c)) (no (ml-id c)) (test (ml-test c (ml-expr c env (at x 1)))))
       (ml-out c (cat4 "br i1 " test ", label %" (cat3 yes ", label %" no)))
       (ml-out c (cat yes ":")) (ml-tail c env (at x 2) name slots)
       (ml-out c (cat no ":")) (ml-tail c env (at x 3) name slots)))
    ((= (head x) "let*")
     (let ((local (copy env)))
       (each (at x 1) (lambda ((b node)) unit
         (let ((v (ml-expr c local (at b 1)))) (push! local (one (head b) (node v))))))
       (fold (i 2 (- (size x) 1)) (k 0) (ml-expr c local (at x i)) 0)
       (ml-tail c local (at x (- (size x) 1)) name slots)))
    (else (ml-out c (cat "ret i64 " (ml-expr c env x))))))

(defun ml-tail-loop ((c node) (env node) (d node)) unit
  (let ((slots (node "")) (scope0 (node "")))
    (each env (lambda ((p node)) unit
      (let ((slot (ml-slot c)))
        (put slots slot)
        (ml-out c (cat4 "store i64 " (get p 0) ", ptr " slot)))))
    (ml-out c "br label %again")
    (ml-out c "again:")
    (fold (i 0 (size env)) (k 0)
      (push! scope0 (one (get env i) (node (ml-value c (cat "load i64, ptr " (get slots i)))))) 0)
    (ml-tail c scope0 (at d 4) (get d 1) slots)))

(defun ml-function ((d node)) unit
  (let* ((env (node "")) (args (node "")) (ops (node ""))
         (c (add (two "0" (node "") (node "")) ops)))
    (each (read-all "(+ add) (- sub) (* mul) (shr ashr) (logand and) (logior or)
                     (= eq) (/= ne) (< slt) (<= sle) (> sgt) (>= sge)")
      (lambda ((pair node)) unit
        (let ((op (head pair)))
          (push! ops (one op (node (if (or (iv-compare? op) (= op "=") (= op "/=")) (cat "icmp " (get pair 1)) (get pair 1))))))))
    (each (at d 2) (lambda ((arg0 node)) unit
      (let ((v (cat "%p_" (head arg0))))
        (put args (cat "i64 " v)) (push! env (one (head arg0) (node v))))))
    (let ((looping (and (begins (get d 1) "lp_dp_") (= (size d) 5)
                        (> (ml-tail-count (at d 4) (get d 1) true) 0))))
      (if looping (ml-tail-loop c env d)
        (ml-out c (cat "ret i64 " (ml-seq c env d 4))))
      (print (cat4 "define internal i64 @ml_" (get d 1) "("
                   (cat (join args ", ") (if (begins (get d 1) "lp_ts_") ") {" ") alwaysinline {"))))
      (print (join (at c 1) "\n"))
      (print (join (at c 0) "\n"))
      (print "}"))))

(defun ml-mark? ((name str)) bool
  (or (= name "lp_grow_mark_stack") (= name "lp_process_mark_stack")
      (and (begins name "lp_mark_") (/= name "lp_mark_memory"))))

(defun ml-mark () unit
  (let ((defs (nm-checked (cat3 (hp-memory-source) "\n" (hp-emacs-source)))))
    (each defs (lambda ((d node)) unit
      (when (ml-mark? (get d 1)) (ml-function d))))))
