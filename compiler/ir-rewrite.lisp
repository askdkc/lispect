; A typed tree rule. The compiler checks the identity before emitting
; ir-scale. No verifier or solver is needed when applying the rule.
(defrewrite ir-scale (mul i64 ?x 8) (shl i64 ?x 3))

; SSA references are numeric atoms, while immediates are quoted strings.
; Keep the two distinct even when a slot number equals a rule constant.
(defun ir-rewrite-statement ((slots node) (statement node)) node
  (match-node statement
    ((bind (? dst i64) (binary (? op node) "" (? lhs node) (? rhs str)))
     (if (and (>= dst 0) (< dst (size slots))
              (match-node (at slots dst) ((i64 _) true) (else false))
              (integer? rhs) (= (decimal (integer rhs)) rhs))
       (let* ((input `(,op i64 (operand ,lhs) ,(sexp i64 (integer rhs))))
              (output (ir-scale input)))
         (if (same-node? input output) statement
           (match-node output
             (((? new-op node) i64 (operand (? src node)) (? imm i64))
              `(bind ,(sexp i64 dst)
                     (binary ,new-op "" ,src ,(sexp str (decimal imm)))))
             (else statement))))
       statement))
    (else statement)))

(defun ir-rewrite-module ((forms node)) unit
  (each forms (lambda ((f node)) unit
    (when (= (head f) "native")
      (fold (i 5 (size f)) (k 0)
        (let ((block (at f i)))
          (fold (j 3 (- (size block) 1)) (n 0)
            (set-at! block j (ir-rewrite-statement (at f 4) (at block j))) 0)
          0))
      (progn0)))))
