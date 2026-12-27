(defvar *sequence* nil)
(macrolet ((enqueue () '(push :begin *sequence*))
           (check-prefix () (unless (equal *sequence* '(:begin)) (error "lexical expansion order")) '(push :done *sequence*)))
  (locally (enqueue) (check-prefix)))
(assert (equal *sequence* '(:done :begin)))
t
