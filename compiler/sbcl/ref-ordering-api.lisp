; Bridge VOP-PARSE operands to the ARM64 packed index vectors consumed
; by EMIT-VOP. See SBCL src/compiler/meta-vmdef.lisp, COPYING and CREDITS.
(defun ve-parse-install ((s node)) unit
  (vp-record s "operand-parse" "operand-parse-"
    "name kind target temp born dies load-tn load scs offset unused-if custom-sc-costs" "")
  (vp-record s "vop-parse" "vop-parse-"
    "source-location name inherits args results temps more-args more-results operands optional-results
     ignores conditional-p arg-types result-types guard cost body variant variant-vars vop-var node-var
     info-args note translate ltn-policy save-p move-args before-load gc-barrier check-type boxing-variant related-args tag" "")
  (xm-private s "sb-c" "vop-register" "register-vop-parse")
  (pe-macros s "sb-c" "vop-definition" "define-vop")
  (xm-private s "sb-c" "load-costs" "compute-loading-costs compute-loading-costs-if-any")
  (xm-private s "sb-c" "operand-parse" "make-vop-parse copy-vop-parse parse-define-vop parse-vop-operands parse-temporary")
  (xm-private s "sb-c" "vop-parse" "parse-time-spec compute-ref-ordering compute-temporaries-description
    set-vop-parse-operands operand-parse-sc"))
(defun ve-indices ((s node) (kind str) (values0 node)) node
  (let ((data (sa-numeric-storage s kind values0)))
    (if (ci-ok s) (two "array" (one "vector" (iv-num (size values0))) data) (ci-nil))))
(defun ve-describe-temps ((s node) (temps node)) node
  (let ((words (node "temporary-descriptors")))
    (each temps (lambda ((temp node)) unit
      (when (ci-ok s)
        (if (not (ve-operand? temp)) (progn (ci-type-error s "temporary operand") (progn0))
          (let* ((id (vp-ref s "sc-number-or-lose" (at temp 9))) (offset (at temp 10)))
            (when (ci-ok s)
              (if (or (ci-null offset) (bn-count? offset 511))
                (push! words (iv-num (ve-temp (pos id) offset)))
                (progn (ci-type-error s "temporary offset") (progn0)))))))))
    (if (or (not (ci-ok s)) (= (size words) 0)) (ci-nil)
      (ve-indices s "(unsigned-byte 16)" words))))
(defun ve-parse-group ((s node) (parse node) (slot i64)) node
  (let ((items (ci-pack s (at parse slot))) (more (at parse (+ slot 3))))
    (unless (ci-null more) (push! items more)) items))
(defun ve-order-plist ((s node) (plan node) (args i64) (results i64)) node
  (let ((items (two "options" (ci-keyword s "num-args") (iv-num args))))
    (push! items (ci-keyword s "num-results")) (push! items (iv-num results))
    (push! items (ci-keyword s "ref-ordering"))
    (push! items (ve-indices s "(unsigned-byte 8)" (at plan 0)))
    (when (> (size (at plan 1)) 0)
      (push! items (ci-keyword s "targets"))
      (push! items (ve-indices s "(unsigned-byte 16)" (at plan 1))))
    (dl-suffix items 0)))
(defun ve-parse-call ((s node) (op str) (n i64) (x node)) node
  (cond ((/= n 1) (ci-bad s op))
        ((= op "parse-time-spec") (ve-time s x))
        ((= op "operand-parse-sc")
         (if (and (ve-operand? x) (= (get x 9) "sym")) (at x 9) (ci-type-error s op)))
        ((not (and (= (tag x) "struct") (= (get x 0) "sb-c::vop-parse") (> (size x) 9)))
         (ci-type-error s "vop-parse"))
        ((= op "compute-temporaries-description") (ve-describe-temps s (ci-pack s (at x 6))))
        (else
          (let ((args (ve-parse-group s x 4)) (results (ve-parse-group s x 5)))
            (if (= op "set-vop-parse-operands")
              (progn
                (each results (lambda ((item node)) unit (push! args item)))
                (each (ci-pack s (at x 6)) (lambda ((item node)) unit (push! args item)))
                (let ((list0 (dl-suffix args 0))) (when (ci-ok s) (set-at! x 9 list0)) list0))
              (let ((plan (ve-ordering s (ci-pack s (at x 9)) (size args) (size results))))
                (if (ci-ok s) (ve-order-plist s plan (size args) (size results)) (ci-nil))))))))
