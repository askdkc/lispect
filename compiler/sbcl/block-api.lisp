; SBCL 2.6.11 src/compiler/{tn,ltn}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun bw-install ((s node)) unit
  (pe-functions s "sb-c" "block-analysis" "block-label drop-thru-p register-drop-thru")
  (xm-private s "sb-c" "block-analysis" "block-trampoline ltn-analyze ltn-analyze-block ltn-analyze-local-call
    ltn-analyze-set ltn-analyze-if ltn-analyze-cast ltn-analyze-exit ltn-analyze-jump-table
    ltn-default-call annotate-fun-lvar flush-full-call-tail-transfer flush-full-call-tail-transfers"))
(defun bw-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= op "annotate-fun-lvar") (or (= n 1) (= n 2)) (ir-lvar? x))
         (lb-function s x (or (= n 1) (dl-truth y))))
        ((and (= op "drop-thru-p") (= n 2) (ir-block? y) (cf-structure-instance? s x "sb-c::node"))
         (dl-bool (bw-drop? x y)))
        ((/= n 1) (ci-bad s op))
        ((and (= op "ltn-analyze") (ir-component? x)) (lb-analyze s x))
        ((and (= op "flush-full-call-tail-transfers") (ir-component? x)) (lb-finish s x) (ci-nil))
        ((and (= op "flush-full-call-tail-transfer") (ir-kind? x "sb-c::combination")) (lb-transfer s x))
        ((and (= op "ltn-default-call") (ir-kind? x "sb-c::combination")) (lb-default s x))
        ((and (= op "ltn-analyze-block") (ir-block? x)) (lb-block s x))
        ((and (begins op "ltn-analyze-") (cf-structure-instance? s x "sb-c::node")) (lb-node s x))
        ((not (and (ir-block? x) (ve-block? (at x 17)))) (ci-type-error s op))
        ((= op "register-drop-thru") (bw-drop x))
        ((or (= op "block-label") (= op "block-trampoline"))
         (bw-label x (= op "block-trampoline") (lambda ((name node)) node (as-label name))))
        (else (ci-bad s op))))
