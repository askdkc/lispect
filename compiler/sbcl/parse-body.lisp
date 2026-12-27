; SBCL src/code/parse-body.lisp. CMUCL, Carnegie Mellon University.
; Public domain. See COPYING and CREDITS.
; Retain the original executable tail. A string in final position is a
; return value. Declarations may occur on either side of a doc string.
(defun pb-parse ((s node) (body node) (docs bool) (silent bool) (warn (fn (str node) unit))) node
  (let ((cursor (dl-box body)) (slow (dl-box body)) (decs (node "decls"))
        (doc (dl-box (ci-nil))) (done (missing)) (step (iv-num 0)))
    (while (and (ci-ok s) (ci-more cursor) (not (found done)))
      (let* ((form (ci-car (at cursor 0))) (op (ci-key (ci-car form))))
        (cond ((and docs (= (tag form) "text") (ci-pair (ci-cdr (at cursor 0))))
               (if (ci-null (at doc 0))
                 (progn (dl-store doc form) (progn0))
                 (progn (funcall warn "duplicate" form) (set-tag! done "yes"))))
              ((= op "declare") (push! decs form))
              (else
                (when (and (not silent) (= op "declaim")) (funcall warn "declaim" form))
                (set-tag! done "yes")))
        (unless (found done)
          (ci-next cursor)
          (move step (+ 1 (pos step)))
          (when (= (logand (pos step) 1) 0) (ci-next slow))
          (when (and (ci-more cursor) (same-node? (at cursor 0) (at slow 0)))
            (ci-type-error s "circular declaration list") (progn0)))))
    (unless (dl-kind (at cursor 0) "listp") (ci-type-error s "improper body") (progn0))
    (add (two "values" (at cursor 0) (dl-suffix decs 0)) (at doc 0))))
