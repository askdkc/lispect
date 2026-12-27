; SBCL src/compiler/{codegen,dump}.lisp and src/code/load.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun fx-enum ((s node) (items node)) node
  (dl-vector (fold (i 0 (size items)) (xs (node "args")) (add xs (ci-keyword s (get items i))))))
(defun fx-install ((s node)) unit
  (su64-install s)
  (vp-record s "fixup" "fixup-" "name flavor offset" " name flavor offset ")
  (vp-record s "fixup-note" "fixup-note-" "kind fixup position" " kind fixup position ")
  (al-constant s (ci-package s "sb-vm") "+fixup-kinds+" (fx-enum s (fx-kinds)))
  (al-constant s (ci-package s "sb-c") "+fixup-flavors+" (fx-enum s (fx-flavors)))
  (pe-functions s "sb-c" "code-fixup" "make-fixup make-fixup-note note-fixup")
  (xm-private s "sb-c" "code-fixup" "encoded-fixup-flavor !pack-fixup-info pack-fixups-for-reapplication emit-jump-tables")
  (pe-functions s "sb-c" "inline-constant" "register-inline-constant")
  (xm-private s "sb-c" "inline-constant" "emit-inline-constants")
  (pe-functions s "sb-vm" "inline-constant" "canonicalize-inline-constant inline-constant-value sort-inline-constants emit-inline-constant")
  (xm-private s "sb-vm" "inline-constant" "size-nbyte")
  (xm-private s "sb-fasl" "code-fixup" "!unpack-fixup-info"))
(defun fx-tables ((s node) (stream node) (ic node)) node
  (let* ((section (at stream 1)) (constants (at stream 9))
         (pkg (ci-package s "sb-assem")) (op (ci-intern pkg ".lispwords"))
         (tables (node "jump-tables")) (rest (node "other"))
         (n (fold (i 0 (pos (at constants 0))) (words 0)
              (let* ((entry (at (at constants 1) i)) (spec (ci-car entry)))
                (if (= (ci-kw (ci-car spec)) "jump-table")
                  (progn (push! tables entry) (+ words (size (ci-pack s (ci-cdr spec)))))
                  (progn (push! rest entry) words))))))
    ; Even an empty table occupies one word. The runtime relocation
    ; walk uses it as the count of the initial data words including it.
    (am-emit s section (ci-nil) (ci-two op (ci-one (iv-num (+ n 1)))))
    (when (> n 0)
      (set-at! ic 16 (iv-num n))
      (each tables (lambda ((entry node)) unit
        (am-emit s section (ci-nil) (ci-two (ci-intern pkg ".align") (iv-num 3)))
        (am-emit s section (ci-nil) (ci-cdr entry))
        (am-emit s section (ci-nil) (ci-two op (ci-cdr (ci-car entry)))) (progn0)))
      (set-at! constants 1 (dl-vector rest)) (set-at! constants 0 (iv-num (size rest))))
    (node "values")))
(defun fx-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "make-fixup") (or (= n 2) (= n 3))) (fx-new x y (if (= n 2) (iv-num 0) z)))
        ((and (= op "make-fixup-note") (= n 3) (ir-kind? y "sb-c::fixup") (sx-fixnum? z)) (fx-note x y z))
        ((and (= op "note-fixup") (= n 3) (as-segment? x) (ir-kind? z "sb-c::fixup")) (fx-record s x y z))
        ((and (= op "encoded-fixup-flavor") (= n 1))
         (let ((id (fx-index (fx-flavors) x))) (if (< id 0) (ci-bad s op) (iv-num id))))
        ((and (= op "!pack-fixup-info") (= n 4)) (fx-pack s x y z (at args 3)))
        ((and (= op "!unpack-fixup-info") (= n 1) (dl-number? x)) (fx-unpack s x))
        ((and (= op "pack-fixups-for-reapplication") (= n 1)) (fx-reapply s x))
        ((and (= op "emit-jump-tables") (= n 1) (ir-kind? x "sb-c::ir2-component"))
         (let ((stream (ci-var s "sb-assem::*asmstream*")))
           (if (ir-kind? stream "sb-assem::asmstream") (fx-tables s stream x) (ci-type-error s op))))
        (else (ci-type-error s op))))

; REGISTER-INLINE-CONSTANT in src/compiler/codegen.lisp.
(defun il64-register ((s node) (descriptor node)) node
  (let* ((stream (ci-var s "sb-assem::*asmstream*")) (spec (il64-canonical s descriptor)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (ir-kind? stream "sb-assem::asmstream")) (ci-type-error s "no active assembly stream"))
          (else
           (let* ((table (at stream 8)) (previous (cf-hash-value s table spec)))
             (if (found previous) previous
               (let* ((pair (il64-value s spec)) (label (at pair 0)) (value (at pair 1))
                      (v (at stream 9)) (n (pos (at v 0))) (data (at v 1)) (entry (dl-pair spec label)))
                 (if (= n (size data)) (push! data entry) (set-at! data n entry))
                 (set-at! v 0 (iv-num (+ n 1)))
                 (cf-hash-set s table spec value) value)))))))
(defun il64-descriptor ((s node) (items node)) node
  (let* ((aligned (= (ci-kw (ci-car items)) "aligned")) (arg (if aligned (ci-cdr items) items))
         (v (ci-car arg)))
    (cond ((sa-simple-packed? v "(unsigned-byte 8)")
           (ci-two (ci-keyword s "byte-array") (ca-view-sequence s v)))
          ((ne-valid? v) (ci-two (ci-keyword s "oword") (ne-bits v)))
          (else items))))
(defun il64-dispatch ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "canonicalize-inline-constant") (= n 1)) (il64-canonical s (il64-descriptor s x)))
        ((and (= op "inline-constant-value") (= n 1) (>= (il64-size x) 0)) (il64-value s x))
        ((and (= op "size-nbyte") (= n 1) (>= (il64-size x) 0)) (iv-num (il64-size x)))
        ((and (= op "sort-inline-constants") (= n 1) (or (= (tag x) "vector") (= (tag x) "fill-vector")))
         (il64-sort (if (= (tag x) "vector") x (sh-active x))))
        ((and (= op "emit-inline-constant") (= n 3) (am-section? x) (am-label? z)) (il64-emit s x y z))
        ((= op "register-inline-constant") (il64-register s (il64-descriptor s (dl-suffix args 0))))
        ((and (= op "emit-inline-constants") (= n 0))
         (let ((stream (ci-var s "sb-assem::*asmstream*")))
           (if (ir-kind? stream "sb-assem::asmstream") (il64-all s stream) (ci-type-error s op))))
        (else (ci-type-error s op))))

(defun su64-install ((s node)) unit
  (pe-functions s "sb-c" "assembly-routine" "generate-call-sequence generate-return-sequence")
  (xm-private s "sb-vm" "assembly-routine" "invoke-asm-routine load-asm-routine invoke-foreign-routine load-foreign-symbol"))
(defun su64-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "generate-call-sequence") (= n 4) (ci-has " raw full-call-no-return none " (ci-kw y)))
         (su64-sequence s x y z (at args 3) (ci-gen s "lr")))
        ((and (= op "generate-return-sequence") (= n 1)) (su64-return s x))
        (else
         (let* ((load (ci-has " load-asm-routine load-foreign-symbol " op))
                (foreign (ci-has " invoke-foreign-routine load-foreign-symbol " op))
                (dest (ci-var s "sb-assem::*current-destination*")) (tn (if load x y))
                (options (if load (if foreign "dataref" "") (if foreign "tail" "tail load-cfp"))))
           (cond ((not (sp-valid s args op 2 -1 options)) (ci-nil))
                 ((not (and (tn-valid? tn) (mv-gpr? tn))) (ci-type-error s "routine address register"))
                 (load
                  (su64-load s dest (pos (at tn 17)) y
                    (cond ((not foreign) "assembly-routine")
                          ((dl-truth (ci-opt args 2 "dataref" (ci-nil))) "foreign-dataref")
                          (else "foreign"))))
                 (else
                  (let ((cfp (ci-opt args 2 "load-cfp" (ci-nil))))
                    (if (or (ci-null cfp) (and (tn-valid? cfp) (mv-gpr? cfp)))
                      (su64-invoke s dest (pos (at tn 17)) x foreign (dl-truth (ci-opt args 2 "tail" (ci-nil)))
                                   (if (ci-null cfp) cfp (at cfp 17)))
                      (ci-type-error s "LOAD-CFP")))))))))
