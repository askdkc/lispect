; SBCL src/compiler/aliencomp.lisp, CMUCL, Carnegie Mellon University.
; Public domain. See COPYING and CREDITS.
(defun ax-loader ((tns node) (fn node)) node
  (let ((x (tn-record "sb-c::arg-tn-loader" 2))) (set-at! x 1 tns) (set-at! x 2 fn) x))
(defun ax-extract ((s node) (x node)) node
  (cond ((ir-kind? x "sb-c::arg-tn-loader") (at x 1))
        ((tn-valid? x) (ci-one x))
        (else
         (let ((p (dl-box x)) (out (node "args")))
           (while (and (ci-more p) (ci-budget s))
             (let ((tn (ci-pop p))) (when (tn-valid? tn) (push! out tn))))
           (dl-suffix out 0)))))
