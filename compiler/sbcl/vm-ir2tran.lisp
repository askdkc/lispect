; SBCL 2.6.11 src/compiler/generic/{vm-ir2tran,vm-macs}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; SETF takes the value first. Keep the LVAR reference annotations in
; machine operand order so CAS and store barriers see the new value.
(defun vi-slot-count ((kind str)) i64
  (cond ((= kind "reffer") 1) ((= kind "casser") 3) (else 2)))
(defun vi-slot-name ((kind str)) str
  (cond ((= kind "reffer") "slot") ((= kind "casser") "compare-and-swap-slot") (else "set-slot")))
(defun vi-slot-refs ((s node) (kind str) (args node) (locations node)) node
  (let ((refs (tn-chain s locations false false (ci-nil))))
    (when (and (ci-ok s) (ci-has " setter casser " kind))
      (set-at! (at refs 7) 11 (lt-type s (at args 1)))
      (when (= kind "casser") (set-at! (at (at refs 7) 7) 11 (lt-type s (at args 2)))))
    refs))
(defun vi-slot-info ((kind str) (name node) (offset node) (lowtag node)) node
  (dl-pair name (dl-pair offset (dl-pair lowtag
    (if (ci-has " setter setfer " kind) (ci-one (ci-yes)) (ci-nil))))))
(defun vi-arg ((s node) (call node) (block node) (arg node)) node
  (if (and (ir-lvar? arg) (ir-kind? (at arg 6) "sb-c::ir2-lvar"))
    (it-lvar-tn s call block arg (at arg 6)) (ci-type-error s "unannotated slot LVAR")))
(defun vi-slot-locations ((s node) (kind str) (call node) (block node) (args node)) node
  (let ((obj (if (= kind "setfer") 1 0)))
    (if (ci-has " setter setfer " kind)
      (let ((value (vi-arg s call block (at args (- 1 obj)))))
        (two "args" (vi-arg s call block (at args obj)) value))
      (fold (i 0 (size args)) (locs (node "args"))
        (add locs (vi-arg s call block (at args i)))))))
(defun vi-slot ((s node) (call node) (block node) (template node) (hook node)) node
  (let* ((kind (get hook 0)) (args (ci-pack s (at call 10))) (v (at call 8))
         (store (ci-has " setter setfer " kind)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((/= (size args) (vi-slot-count kind)) (ci-bad s "wrong primitive slot argument count"))
          (else
           (let* ((type (if (and (= kind "reffer") (ir-lvar? v)) (lt-type s v) (ci-yes)))
                  (locs (if store (ci-nil) (it-locations s v (ci-one type) (ci-nil))))
                  (inputs (vi-slot-locations s kind call block args))
                  (reads (if (ci-ok s) (vi-slot-refs s kind args inputs) (ci-nil)))
                  (writes (if (or store (not (ci-ok s))) (ci-nil) (tn-reference (ci-car locs) true)))
                  (info (vi-slot-info kind (at hook 1) (at hook 2) (at hook 3)))
                  (packet (add (add (add (two "args" call block) template) reads) writes)))
             (when (ci-ok s)
               (ve-template-call s (add (add packet (ci-nil)) info) true)
               (when (ci-ok s)
                 (it-result s call block (if store (ci-one (at inputs 1)) locs) v) (progn0)))
             (node "values"))))))
