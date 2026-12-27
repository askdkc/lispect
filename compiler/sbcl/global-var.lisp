; SBCL 2.6.11 src/compiler/{node,ir1tran}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; GLOBAL-VAR and LAMBDA-VAR share LEAF flags. DEFINED-FUN adds the
; mutually exclusive inline policy and a same-compilation-block flag.
(defun gv-origin ((where str)) i64
  (cond ((= where "declared") 0) ((= where "declared-verify") 1)
        ((= where "assumed") 2) ((= where "defined-here") 3)
        ((= where "defined") 4) ((= where "defined-method") 5) (else -1)))
(defun gv-class ((kind str)) i64
  (cond ((= kind "special") 0) ((= kind "global-function") 1)
        ((= kind "global") 2) ((= kind "unknown") 3) (else -1)))
(defun gv-kind ((flags i64)) str
  (let ((k (logand (shr flags 6) 3)))
    (cond ((= k 0) "special") ((= k 1) "global-function") ((= k 2) "global") (else "unknown"))))
(defun gv-inline ((mode node)) i64
  (let ((name (ci-name mode)))
    (cond ((ci-null mode) 3) ((= name "inline") 0) ((= name "maybe-inline") 1)
          ((= name "notinline") 2) (else -1))))
(defun gv-new ((s node) (kind node) (name node) (where node) (type node) (defined node) (opts node)) node
  (let* ((k (gv-class (ci-kw kind))) (origin (gv-origin (ci-kw where))) (fun (found opts))
         (mode (if fun (gv-inline (ci-opt opts 3 "inlinep" (ci-nil))) 0))
         (same (and fun (dl-truth (ci-opt opts 3 "same-block-p" (ci-nil))))))
    (if (or (< k 0) (< origin 0) (< mode 0)) (ci-type-error s "global variable flags")
      (let ((v (if fun (tn-record "sb-c::defined-fun" 10) (tn-record "sb-c::global-var" 8))))
        (set-at! v 2 (iv-num (+ origin (shl k 6) (shl mode 8) (if same 1024 0))))
        (set-at! v 3 name) (set-at! v 4 type) (set-at! v 5 defined)
        (when fun
          (set-at! v 9 (ci-opt opts 3 "inline-expansion" (ci-nil)))
          (set-at! v 10 (ci-opt opts 3 "functional" (ci-nil))))
        v))))
(defun gv-lexical ((s node) (env node) (name node)) node
  (if (not (ir-kind? env "sb-kernel::lexenv")) (ci-nil)
    (let ((p (dl-box (at env 1))))
      (while (and (ci-more p) (not (ci-equal s name (ci-car (ci-car (at p 0)))))) (ci-next p))
      (ci-cdr (ci-car (at p 0))))))
(defun gv-local? ((s node) (name node) (env node)) bool
  (let ((v (gv-lexical s env name)))
    (and (not (ci-null v)) (not (ir-kind? v "sb-c::global-var")) (not (ir-kind? v "sb-c::defined-fun")))))
