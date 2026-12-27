; SBCL 2.6.11 src/compiler/arm64/c-call.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Target uses SB-THREAD without SB-SAFEPOINT or MSAN.
(defun co64-template ((s node) (named bool)) unit
  (let* ((op (if named "call-out-named" "call-out")) (sym (ci-export-name (ci-package s "sb-c") op))
         (key (cat "%generate:" (ci-key sym))) (v (tn-record "sb-c::vop-info" 39)))
    (set-at! v 1 sym) (set-at! v 9 (iv-num 0)) (set-at! v 11 (iv-num (if named 2 0)))
    (set-at! v 21 (one "builtin" (node key)))
    (set-at! v 23 (iv-num (if named 1 2))) (set-at! v 24 (iv-num 1))
    (set-at! v 25 (co64-temps)) (set-at! v 26 (co64-order named))
    (set-at! v 36 (iv-num -1)) (set-at! v 38 (iv-num 0)) (set-at! v 39 (iv-num 0))
    (ci-put (at s 18) key (one "call-out-generator" (node op)))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") sym v) (progn0)))
(defun co64-words ((s node) (dest node) (words node)) unit
  (each words (lambda ((word node)) unit (when (ci-ok s) (ib-word s dest (pos word)) (progn0)))))
(defun co64-pointer ((s node) (dest node) (fn node) (nfp node)) node
  (cond ((= (tag fn) "text") (su64-invoke s dest 19 fn true false (ci-nil)))
        ((not (tn-valid? fn)) (ci-type-error s "foreign routine"))
        (else
         (cond ((and (= (mv-sc fn) "sap-reg") (mv-gpr? fn))
                (co64-words s dest (mv-word 19 (pos (at fn 17)))))
               ((and (= (mv-sc fn) "sap-stack") (tn-valid? nfp) (bn-count? (at fn 17) 2097151))
                (co64-words s dest (mv-stack true 19 (pos (at nfp 17)) (pos (at fn 17)))))
               (else (ci-type-error s "foreign function pointer location") (progn0)))
         (if (ci-ok s) (ib-word s dest (s64-branch-reg "blr" 19)) (ci-nil)))))
(defun co64-body ((s node) (dest node) (vop node) (fn node) (nfp node)) node
  (let ((lab (as-label (ci-nil))))
    (unless (ci-null nfp) (co64-words s dest (mv-stack false (pos (at nfp 17)) 29 2)))
    (ib-word s dest (ar-add 20 27 16))
    (en-instruction s dest "adr-label" (two "args" (iv-num 22) lab))
    (co64-words s dest (co64-enter))
    (when (ci-ok s) (co64-pointer s dest fn nfp) (progn0))
    (when (ci-ok s)
      (co64-words s dest (co64-leave))
      (en-label s dest vop lab)
      (unless (ci-null nfp) (co64-words s dest (mv-stack true (pos (at nfp 17)) 29 2))))
    (node "values")))
(defun co64-generate ((s node) (op str) (vop node)) node
  (let* ((dest (ci-var s "sb-assem::*current-destination*")) (named (= op "call-out-named"))
         (fn (if named (ci-car (at vop 9)) (if (tn-ref? (at vop 5)) (at (at vop 5) 1) (ci-nil))))
         (nfp (pk-current-nfp s vop)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and named (/= (tag fn) "text")) (ci-type-error s "named alien call"))
          (else (co64-body s dest vop fn nfp)))))
