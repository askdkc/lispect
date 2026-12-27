; src/compiler/main.lisp %DO-FORMS-FROM-INFO. On the saved host its
; tail call sits beneath LET* and UNLESS. Check the existing function
; form before folding the unchanged call into a local branch. Reuse
; the upstream stream, handler, form positions and callback unchanged.
; SBCL 2.6.11. CMUCL, Carnegie Mellon University. See COPYING and CREDITS.
(in-package "COMMON-LISP-USER")
(defun lispect-repeat-tail (form signature tag)
  (cond ((equal form signature) (list 'go tag))
        ((and (consp form) (member (car form) '(let let* when unless progn)))
         (when (member (car form) '(let let*))
           (dolist (binding (second form))
             (assert (not (member (if (atom binding) binding (first binding))
                                  (cdr signature))))))
         (append (butlast form)
                 (list (lispect-repeat-tail (car (last form)) signature tag))))
        (t (error "Expected unchanged tail arguments in ~S" (car signature)))))
(defun lispect-loop-on-same-arguments (name)
  (let* ((source (lispect-function-source name)) (params (second source))
         (body (cddr source)) (start (gensym "NEXT-FORM"))
         (decls nil))
    (loop while (and (consp (car body)) (eq 'declare (caar body)))
          do (push (pop body) decls))
    (let ((tail (lispect-repeat-tail (car (last body)) (cons name params) start)))
      (lispect-compile-host-function name
        `(lambda ,params ,@(nreverse decls)
           (tagbody ,start
             (return-from ,name (progn ,@(butlast body) ,tail))))))))
(lispect-loop-on-same-arguments 'sb-c::%do-forms-from-info)
