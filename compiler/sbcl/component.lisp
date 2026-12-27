; SBCL 2.6.11 src/compiler/{main,copyprop,ir2opt}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun cm-install ((s node)) unit
  (xm-private s "sb-c" "component" "copy-propagate init-copy-sets copy-flow-analysis
    propagate-copies ok-copy-ref reads-within-block-p tn-is-copy-of ir2-optimize
    delete-unused-ir2-blocks delete-fall-through-jumps delete-no-op-vops compatible-move-p
    run-vop-optimizers %compile-component")
  (xm-private s "lispect-sb" "component" "assemble-component"))
(defun cm-optimizers ((s node) (c node) (stage node) (plain bool)) node
  (io-optimizers s c stage plain (lambda ((hook node) (op node)) node
    (dl-primary (ce-call s (missing) hook (one "args" op))))))
(defun cm-optimize ((s node) (c node) (stage node)) node
  (let ((saved (at s 4)) (table (cf-hash-create s (node "args") "eq"))
        (packed (= (ci-name stage) "regalloc")))
    (set-at! s 4 (ci-env saved "sb-c::*2block-info*" table))
    (io-initialize s table c)
    (when (ci-ok s) (cm-optimizers s c stage (not packed)) (progn0))
    (when (ci-ok s)
      (if packed
        (progn (io-delete-nops s c) (io-fall-through s c))
        (io-prune s c table (cf-hash-create s (node "args") "eq"))) (progn0))
    (set-at! s 4 saved) (node "values")))
; A single reachable, unsplit block without optimization hooks needs no
; hash graph or reachability traversal. A post-allocation MOVE can still
; become redundant. Check both sentinels before using this case.
(defun cm-linear? ((s node) (c node)) bool
  (let* ((head0 (at c 3)) (b (at head0 6)) (tail (at c 4)))
    (and (ir-block? b) (not (same-node? b tail)) (same-node? (at b 6) tail)
         (same-node? (ci-car (at head0 3)) b) (ci-null (ci-cdr (at head0 3)))
         (same-node? (ci-car (at b 3)) tail) (ci-null (ci-cdr (at b 3)))
         (ve-block? (at head0 17)) (ve-block? (at tail 17)) (ve-block? (at b 17))
         (same-node? (at (at head0 17) 2) (at b 17)) (same-node? (at (at b 17) 2) (at tail 17))
         (ci-null (at (at head0 17) 9)) (ci-null (at (at tail 17) 9))
         (let ((p (dl-box (at (at b 17) 9))))
           (while (and (ve-vop? (at p 0)) (ci-null (at (at (at p 0) 1) 28))
                       (ci-null (at (at (at p 0) 1) 31)) (ci-budget s))
             (set-at! p 0 (at (at p 0) 3)))
           (ci-null (at p 0))))))
; Keep the component and constant namespace bound through assembly.
(defun cm-assemble ((s node) (c node)) node
  (let* ((saved (at s 4)) (ns (ci-var s "sb-c::*ir1-namespace*"))
         (scope (if (found ns) saved (ci-env saved "sb-c::*ir1-namespace*" (in-create s))))
         (pkg (ci-package s "sb-c")))
    (set-at! s 4 (ci-env scope "sb-c::*component-being-compiled*" c))
    (gt-analyze s c)
    (when (ci-ok s) (lb-analyze s c) (progn0))
    (when (ci-ok s) (df-refresh s c) (progn0))
    (when (ci-ok s) (ct-analyze s c (lambda ((b node)) unit (df-delete-block s b) (progn0))) (progn0))
    (when (and (ci-ok s) (or (ci-pair (at (at c 13) 8)) (dl-truth (at (at c 13) 9))))
      (vs-run s c) (when (ci-ok s) (df-refresh s c) (progn0)))
    (when (ci-ok s) (en-call s "entry-analyze" 1 c (ci-nil) (ci-nil)) (progn0))
    (when (ci-ok s)
      (df-refresh s c)
      ; The initial leaf pass may already have installed both immediate
      ; dominators. Keep them only if every edge still matches.
      (let* ((head0 (at c 3)) (b (at head0 6)))
        (unless (and (tr-linear? c b) (same-node? (at b 14) head0)
                     (same-node? (at (at c 4) 14) b))
          (dm-find s c) (progn0))))
    (when (ci-ok s) (tg-run s c) (progn0))
    (when (ci-ok s) (bw-ir2 s c (lambda ((b node)) unit (ib-block s b) (progn0))) (progn0))
    (when (and (ci-ok s) (>= (ls-quality s (ci-nil) -5) (ls-quality s (ci-nil) -1)))
      (cy-run s c (cf-hash-create s (node "args") "eq")) (progn0))
    ; Without an optimizer or AFTER-SC-SELECTION hook, these passes
    ; can discard moves and split a block, but cannot add a new edge.
    (let ((linear (and (ci-ok s) (cm-linear? s c))))
      (when (and (ci-ok s) (not linear)) (cm-optimize s c (ci-nil)) (progn0))
      (when (ci-ok s) (rp-represent s c) (progn0))
      (when (and (ci-ok s) (not linear)) (cm-optimize s c (ci-intern pkg "select-representations")) (progn0))
      (when (ci-ok s) (tp-delete s (at c 13)) (progn0))
      (unless (and (ci-ok s) linear (pk-leaf s c))
        (when (ci-ok s) (lf-analyze s c) (progn0))
        (when (ci-ok s) (pk-pack s c) (progn0))
        (when (ci-ok s)
          (if linear (io-delete-nops s c) (cm-optimize s c (ci-intern pkg "regalloc"))) (progn0))))
    (let ((assembly (if (ci-ok s) (en-generate s c) (ci-nil))))
      (set-at! s 4 saved) assembly)))
(defun cm-compile ((s node) (c node)) node
  (let ((object (ir-special s "sb-c::*compile-object*")))
    (if (not (ci-null object)) (ci-unsupported s "IR2 core or FASL output")
      (progn
        (cm-assemble s c)
        (when (ci-ok s) (set-at! c 13 (ci-nil)))
        (node "values")))))
(defun cm-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "tn-is-copy-of") (= n 1) (tn-valid? x)) (cy-source s x))
        ((and (= op "reads-within-block-p") (= n 2) (tn-valid? x) (ir-block? y)) (dl-bool (cy-local? s x y)))
        ((and (= op "copy-flow-analysis") (= n 1) (ir-block? x)) (dl-bool (cy-flow s x)))
        ((and (= op "init-copy-sets") (= n 1) (ir-block? x)) (cy-init s x))
        ((and (= op "propagate-copies") (= n 2) (ir-block? x) (= (tag y) "hash")) (cy-propagate s x y))
        ((and (= op "ok-copy-ref") (= n 4) (ve-vop? x) (tn-valid? y) (st-valid? z))
         (dl-bool (cy-allowed? s x y z (at args 3))))
        ((and (= op "compatible-move-p") (= n 2) (tn-valid? x) (tn-valid? y)) (dl-bool (io-compatible? x y)))
        ((not (ir-component? x)) (ci-type-error s op))
        ((and (= op "run-vop-optimizers") (<= n 3)) (cm-optimizers s x y (if (= n 3) (dl-truth z) (ci-null y))))
        ((and (= op "ir2-optimize") (<= n 2)) (cm-optimize s x y))
        ((/= n 1) (ci-bad s op))
        ((= op "delete-unused-ir2-blocks")
         (let ((table (ci-var s "sb-c::*2block-info*")))
           (if (= (tag table) "hash") (io-prune s x table (cf-hash-create s (node "args") "eq"))
             (ci-type-error s "*2BLOCK-INFO*"))))
        ((= op "delete-fall-through-jumps") (io-fall-through s x))
        ((= op "delete-no-op-vops") (io-delete-nops s x))
        ((= op "copy-propagate") (cy-run s x (cf-hash-create s (node "args") "eq")))
        ((= op "assemble-component") (cm-assemble s x))
        ((= op "%compile-component") (cm-compile s x))
        (else (ci-bad s op))))
