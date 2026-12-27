; SBCL 2.6.11 src/assembly/arm64/support.lisp and
; src/compiler/arm64/{insts,macros}.lisp. CMUCL, Carnegie Mellon University.
; Public domain. See COPYING and CREDITS.
(defun su64-direct? ((s node)) bool
  (let ((c (ci-var s "sb-c::*component-being-compiled*")) (p (dl-box (ci-var s "*features*"))))
    (while (and (ci-more p) (/= (ci-kw (ci-car (at p 0))) "sb-xc-host") (ci-budget s)) (ci-next p))
    (or (not (found c)) (and (ir-kind? c "sb-c::component") (= (ci-kw (at c 1)) "immobile"))
        (ci-more p))))
(defun su64-note ((s node) (dest node) (name node) (flavor str) (kind str)) node
  (en-instruction s dest ".reloc"
    (two "args" (ci-keyword s kind) (fx-new name (ci-keyword s flavor) (iv-num 0)))))
(defun su64-load ((s node) (dest node) (reg i64) (name node) (flavor str)) node
  (let ((data (= flavor "foreign-dataref")))
    (if (su64-direct? s)
      (progn
        (su64-note s dest name flavor (if data "pc-relative-ldr-str" "pc-relative"))
        (ib-word s dest (+ 2415919104 reg))
        (ib-word s dest (+ (if data 4181721088 2432696320) (shl reg 5) reg)))
      (let* ((spec (dl-pair (ci-keyword s "fixup") (ci-two name (ci-keyword s flavor))))
             (value (il64-register s (ci-one spec))))
        (when (ci-ok s)
          (en-instruction s dest "load-from-label" (two "args" (iv-num reg) (ci-cdr value)))
          (when data (ib-word s dest (+ 4181721088 (shl reg 5) reg)) (progn0)))
        (node "values")))))
(defun su64-invoke ((s node) (dest node) (reg i64) (name node) (foreign bool) (tail bool) (cfp node)) node
  (let ((direct (su64-direct? s)) (flavor (if foreign "foreign" "assembly-routine")))
    (unless direct (su64-load s dest reg name flavor) (progn0))
    (when (and (ci-ok s) (not (ci-null cfp)))
      (if (and (integer? (tag cfp)) (or direct (/= (pos cfp) reg)) (s64-gpr? (pos cfp)))
        (ib-word s dest (s64-alu "orr" true 29 31 (pos cfp)))
        (ci-type-error s "LOAD-CFP register")) (progn0))
    (cond ((not (ci-ok s)) (ci-nil))
          (direct (su64-note s dest name flavor "uncond-branch")
                  (ib-word s dest (if tail 335544320 2483027968)))
          (else (ib-word s dest (s64-branch-reg (if tail "br" "blr") reg))))))
(defun su64-save? ((s node) (opts node)) bool
  (let ((p (dl-box opts)))
    (while (and (ci-more p) (/= (ci-kw (ci-car (ci-car (at p 0)))) "save-p") (ci-budget s)) (ci-next p))
    (ci-more p)))
(defun su64-temporary ((s node) (vm node) (lr node)) node
  (let ((items (two "list" (ci-keyword s "sc") (ci-intern vm "non-descriptor-reg"))))
    (push! items (ci-keyword s "from")) (push! items (ci-two (ci-keyword s "eval") (iv-num 0)))
    (push! items (ci-keyword s "to")) (push! items (ci-two (ci-keyword s "eval") (iv-num 1)))
    (push! items (ci-keyword s "offset")) (push! items (ci-intern vm "lr-offset"))
    (dl-pair (ci-keyword s "temporary") (ci-two (dl-suffix items 0) lr))))
(defun su64-sequence ((s node) (name node) (style node) (vop node) (opts node) (lr node)) node
  (let* ((vm (ci-package s "sb-vm")) (tail (= (ci-kw style) "none"))
         (head0 (ci-intern vm "invoke-asm-routine")) (q (ci-two (ci-cl-symbol s "quote") name))
         (args (if tail (dl-pair (ci-intern vm "tmp-tn") (ci-two (ci-keyword s "tail") (ci-yes))) (ci-one lr)))
         (body (add (two "forms" (ci-cl-symbol s "progn") lr) (dl-pair head0 (dl-pair q args)))))
    (when (su64-save? s opts)
      (push! body (dl-pair (ci-intern (ci-package s "sb-c") "note-this-location")
                           (ci-two vop (ci-keyword s "single-value-return")))))
    (two "values" (ci-one (dl-suffix body 0)) (ci-one (su64-temporary s vm lr)))))
(defun su64-return ((s node) (style node)) node
  (cond ((= (ci-kw style) "raw")
         (ci-one (ci-two (ci-intern (ci-package s "sb-assem") "inst") (ci-intern (ci-package s "sb-vm") "ret"))))
        ((ci-has " none full-call-no-return " (ci-kw style)) (ci-nil))
        (else (ci-type-error s "assembly return style"))))
