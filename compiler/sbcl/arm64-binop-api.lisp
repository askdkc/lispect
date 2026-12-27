; SBCL src/compiler/arm64/arith.lisp register DEFINE-BINOP variants.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun bo-class ((kind str)) str
  (cond ((= kind "fixnum") "4") ((= kind "signed") "2") (else "21")))
(defun bo-type ((s node) (kind str)) node
  (let* ((alias (if (= kind "fixnum") "tagged-num" (cat kind "-num")))
         (entry (vp-alias (ci-pack s (ci-var s "sb-c::*backend-primitive-type-aliases*")) (vp-vm-name s alias))))
    (ci-car (vg-operand-types s (ci-one entry) 1))))
(defun bo-word ((row node) (rd i64) (x i64) (y i64) (raw bool)) i64
  (let ((shift (and raw (= (get row 5) "shift"))))
    (+ (s64-alu (get row 3) true rd x y) (if shift 1024 0))))
(defun bo-template ((s node) (row node) (spec node) (first node) (second node) (result-cost node)) node
  (let* ((v (tn-record "sb-c::vop-info" 39)) (name (ci-intern (ci-package s "sb-vm") (get row 0)))
         (key (cat "%generate:" (ci-key name))) (fn (ci-cl-symbol s (get row 1))))
    (set-at! v 1 name) (set-at! v 3 (ci-two spec spec)) (set-at! v 4 (ci-one spec))
    (set-at! v 8 (ci-keyword s "fast-safe")) (set-at! v 9 (at row 4)) (set-at! v 11 (iv-num 0))
    (set-at! v 14 (ci-two (at first 0) (at second 0))) (set-at! v 15 (ci-one (at result-cost 0)))
    (set-at! v 18 (ci-two (at first 1) (at second 1))) (set-at! v 19 (ci-one (at result-cost 1)))
    (set-at! v 21 (one "builtin" (node key))) (set-at! v 23 (iv-num 2)) (set-at! v 24 (iv-num 1))
    (set-at! v 26 (dl-vector (read-all "0 1 2")))
    (set-at! v 33 (ci-one fn)) (set-at! v 36 (iv-num -1))
    (tt-fill s v (if (= (get row 6) "nil") (ci-nil) (ci-keyword s (get row 6))))
    (ci-put (at s 18) key (one "binop-generator" row))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") name v)
    (vg-translate s v fn) v))
(defun bo-install ((s node)) unit
  (xm-private s "sb-c" "template-tagging" "template-tagging fill-template-tagging")
  (let ((rows (s64-binops)) (imms (s64-binop-constants)) (mixed (ch64-costs s "4 2 21" true false)))
    (each (read-all "fixnum signed unsigned") (lambda ((kind node)) unit
      (let* ((spec (bo-type s (tag kind))) (sc (bo-class (tag kind)))
             (first (ch64-costs s sc true false)) (dst (ch64-costs s sc false false)))
        (each imms (lambda ((row node)) unit
          (when (= (get row 2) (tag kind)) (bo-constant-template s row spec first dst))))
        (each rows (lambda ((row node)) unit
          (when (= (get row 2) (tag kind))
            (bo-template s row spec first (if (= (get row 5) "shift") mixed first) dst) (progn0)))))))))
(defun bo-generate ((s node) (row node) (vop node)) node
  (let ((args (vg-registers s vop)) (dest (ci-var s "sb-assem::*current-destination*")))
    (if (not (and (= (size args) 3) (mv-gpr? (at args 0)) (mv-gpr? (at args 1)) (mv-gpr? (at args 2))))
      (ci-type-error s "ARM64 binary register operands")
      (ib-word s dest (bo-word row (vg-reg s args 2) (vg-reg s args 0) (vg-reg s args 1)
                               (ch64-word? (mv-sc (at args 1))))))))

(defun bo-constant-template ((s node) (row node) (spec node) (src node) (dst node)) unit
  (let* ((sym (ci-intern (ci-package s "sb-vm") (get row 0))) (fn (ci-cl-symbol s (get row 1)))
         (v (tn-record "sb-c::vop-info" 39)) (key (cat "%generate:" (ci-key sym)))
         (type (ci-cl-symbol s (if (= (get row 2) "fixnum") "fixnum" "integer"))))
    (set-at! v 1 sym) (set-at! v 3 (ci-two spec (dl-pair (ci-keyword s "constant") type)))
    (set-at! v 4 (ci-one spec)) (set-at! v 8 (ci-keyword s "fast-safe"))
    (set-at! v 9 (at row 4)) (set-at! v 11 (iv-num 1))
    (set-at! v 14 (ci-one (at src 0))) (set-at! v 15 (ci-one (at dst 0)))
    (set-at! v 18 (ci-one (at src 1))) (set-at! v 19 (ci-one (at dst 1)))
    (set-at! v 21 (one "builtin" (node key))) (set-at! v 23 (iv-num 1)) (set-at! v 24 (iv-num 1))
    (set-at! v 26 (dl-vector (read-all "0 1")))
    (set-at! v 33 (ci-one fn)) (set-at! v 36 (iv-num -1))
    (tt-fill s v (ci-nil))
    (ci-put (at s 18) key (one "binop-immediate" row))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") sym v)
    (vg-translate s v fn)))
(defun bo-constant-generate ((s node) (row node) (vop node)) node
  (let ((regs (vg-registers s vop)) (value (ci-car (at vop 9)))
        (dest (ci-var s "sb-assem::*current-destination*")))
    (if (not (and (= (size regs) 2) (mv-gpr? (at regs 0)) (mv-gpr? (at regs 1))
                  (if (= (get row 2) "fixnum") (sx-fixnum? value) (dl-number? value))))
      (ci-type-error s "ARM64 immediate arithmetic operands")
      (progn (co64-words s dest (bo-constant-words row (vg-reg s regs 1) (vg-reg s regs 0) value))
             (node "values")))))
