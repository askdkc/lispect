; SBCL src/code/uncross.lisp and cross-misc.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; Only a symbol exposed through the strict CL package can change home.
; A package-local symbol with the same spelling remains untouched.
(defun ux-cl-symbol? ((x node) (strict node) (xc node) (cl node)) bool
  (and (found strict) (or (se-eq x strict) (se-eq x xc) (se-eq x cl))))
(defun ux-package-name ((name str)) str
  (if (or (= name "sb-xc") (= name "xc-strict-cl")) "common-lisp" name))
; UNCross visits both halves of dotted conses. Use a post-order work
; stack so the length of a top-level form does not consume native stack.
(defun ux-tree ((s node) (root node) (convert (fn (node) node))) node
  (let ((tasks (dl-box (ci-one (one "visit" root)))) (out (dl-box (ci-nil))))
    (while (and (ci-more tasks) (ci-budget s))
      (let* ((job (ci-pop tasks)) (x (at job 0)))
        (cond ((= (tag job) "join")
               (let* ((d (ci-pop out)) (a (ci-pop out)))
                 (dl-store out (dl-pair (pe-recons x a d) (at out 0)))))
              ((ci-pair x)
               (dl-store tasks (dl-pair (one "visit" (ci-car x))
                                (dl-pair (one "visit" (ci-cdr x))
                                  (dl-pair (one "join" x) (at tasks 0))))))
              (else
                (dl-store out (dl-pair (if (dl-kind x "symbolp") (funcall convert x) x) (at out 0)))))))
    (if (ci-ok s) (ci-car (at out 0)) (ci-nil))))
