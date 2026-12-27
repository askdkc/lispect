; ALLOCATION, ALLOCATION-TRAMP and WITH-FIXED-ALLOCATION from SBCL
; src/compiler/arm64/macros.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. X9 is TMP, X30 is FLAG.
(defun ao64-heap ((s node) (dest node) (vop node) (rd i64) (size0 i64) (size-reg i64)
                  (lowtag i64) (list0 bool) (system bool)) unit
  (let* ((elsewhere (am-current s 3)) (back (as-label (ci-nil))) (slow (as-label (ci-nil)))
         (slot (sb_thread_tlab_slot list0 system)) (routine (ao64-tramp list0 system)))
    (ib-word s dest (ao64-begin))
    (ib-word s dest (ao64-region-pair slot))
    (if (< size-reg 0) (co64-words s dest (ao64-adjust rd 9 size0 rd))
      (progn (ib-word s dest (s64-alu "add" true rd 9 size-reg)) (progn0)))
    (ib-word s dest (s64-alu "subs" true 31 rd 30))
    (en-instruction s dest "b" (two "args" (ci-keyword s "hi") slow))
    (ib-word s dest (ao64-publish slot rd))
    (en-label s dest vop back)
    (ib-word s dest (ar-add rd 9 lowtag))
    (en-label s elsewhere vop slow)
    (co64-words s elsewhere (if (< size-reg 0) (mv-wide 9 size0 false) (mv-word 9 size-reg)))
    (su64-invoke s elsewhere rd (ci-intern (ci-package s "sb-vm") routine) false false (ci-nil))
    (en-instruction s elsewhere "b" (one "args" back)) (progn0)))
(defun ao64-fixed ((s node) (dest node) (vop node) (rd i64) (words i64) (widetag i64)
                   (lowtag i64) (dx node) (system bool) (store bool) (init (fn () unit))) node
  (let* ((size0 (vm64-pad words)) (stack (not (ci-null dx))) (source (at vop 10))
         (aligned (or (= (ci-kw dx) "aligned-stack")
                      (and (ir-kind? source "sb-c::combination") (= (ci-kw (at source 13)) "aligned-stack")))))
    (if stack (co64-words s dest (ao64-stack rd size0 lowtag aligned))
      (ao64-heap s dest vop rd size0 -1 lowtag false system))
    (when (> widetag 0)
      (co64-words s dest (mv-wide 30 (ao64-header words widetag) false))
      (when store (co64-words s dest (mv-stack false 30 9 0))))
    (when (ci-ok s) (funcall init))
    (unless stack (co64-words s dest (ao64-end (> widetag 0))))
    (node "values")))
(defun ao64-box ((s node) (dest node) (vop node) (rd i64) (source i64) (widetag i64) (system bool)) node
  (ao64-fixed s dest vop rd 2 widetag 15 (ci-nil) system (= widetag 29)
    (lambda () unit
      (if (= widetag 29)
        (co64-words s dest (cc64-memory false true source 9 8 8))
        (progn (ib-word s dest (co64-pair 30 source 9 0)) (progn0))))))

(defun ao64-closure ((s node) (dest node) (vop node) (rd i64) (tmp i64) (info node) (system bool)) node
  (let* ((lab (ci-car info)) (n (ci-first info 1)) (dx (ci-first info 2)))
    (if (not (and (am-label? lab) (bn-count? n 2097150))) (ci-type-error s "closure layout")
      (let ((size0 (+ 2 (pos n))))
        (ao64-fixed s dest vop rd size0 0 11 dx system false
          (lambda () unit
            (co64-words s dest (mv-wide tmp (ao64-header size0 69) false))
            (en-instruction s dest "adr-label" (add (two "args" (iv-num 30) lab) (iv-num 16)))
            (ib-word s dest (co64-pair tmp 30 9 0)) (progn0)))))))
(defun ao64-variable ((s node) (dest node) (vop node) (regs node) (words i64) (type i64) (lowtag i64) (system bool)) node
  (let ((extra (vg-reg s regs 0)) (rd (vg-reg s regs 1)) (header (vg-reg s regs 3)) (n (vg-reg s regs 4)))
    (ib-word s dest (ch64-shift n extra 2 false))
    (when (> words 1) (co64-words s dest (ao64-adjust n n (* (- words 1) 8) 9)))
    (ib-word s dest (ch64-shift header n (- (ao64-length-shift type) 3) false))
    (ib-word s dest (ar-add header header type))
    (ib-word s dest (ar-add n n 16))
    (ib-word s dest (s64-logical-imm 64 0 n n (s64-logical-code -16 64)))
    (ao64-heap s dest vop rd 0 n lowtag false system)
    (co64-words s dest (mv-stack false header 9 0))
    (co64-words s dest (ao64-end true)) (node "values")))
