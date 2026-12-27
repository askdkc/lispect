; SBCL src/compiler/{srctran,ir2tran}.lisp VALUES optimizers.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun vl-derive ((s node) (args node) (type (fn (node) node))) node
  (let ((p (dl-box args)) (items (node "types")))
    (while (and (ci-more p) (ci-budget s)) (push! items (funcall type (ci-pop p))))
    (push! items (ci-cl-symbol s "&optional"))
    (dl-pair (ci-cl-symbol s "values") (dl-suffix items 0))))
(defun vl-deliver ((v node) (tns node) (transfer (fn (node node) unit))) node
  (when (ir-lvar? v)
    (let ((info (at v 6)))
      (if (and (ir-kind? info "sb-c::ir2-lvar") (= (ci-kw (at info 1)) "fixed")
               (ir-kind? (at v 1) "sb-c::creturn") (not (ci-pair (at v 3))))
        (set-at! info 3 tns) (funcall transfer tns v))))
  (node "values"))
(defun vl-known? ((s node) (call node)) bool
  (and (ir-kind? call "sb-c::combination")
       (let ((fn (tg-function call)))
         (and (ir-kind? fn "sb-c::global-var") (= (ci-key (at fn 3)) "values")
              (= (gv-kind (pos (at fn 2))) "global-function")))))
(defun vl-annotate ((s node) (call node)) node
  (let ((p (dl-box (at call 10))))
    (while (and (ci-more p) (ci-budget s)) (lt-ordinary s (ci-pop p) true))
    (lb-clear-tail call) (set-at! call 13 (ci-keyword s "funny"))
    (node "values")))
(defun vl-convert ((s node) (call node) (block node)) node
  (let ((p (dl-box (at call 10))) (out (node "tns")))
    (while (and (ci-more p) (ci-budget s))
      (let ((v (ci-pop p)))
        (if (ir-kind? (at v 6) "sb-c::ir2-lvar")
          (push! out (it-lvar-tn s call block v (at v 6)))
          (progn (ci-type-error s "VALUES operand without location") (progn0)))))
    (if (not (ci-ok s)) (ci-nil)
      (vl-deliver (at call 8) (dl-suffix out 0)
        (lambda ((locs node) (v node)) unit (it-result s call block locs v) (progn0))))))
