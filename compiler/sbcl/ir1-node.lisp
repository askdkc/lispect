; SBCL 2.6.11 src/compiler/node.lisp and ir1tran.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Slot 1 is the inherited SSET-ELEMENT number. The lexical environment
; and source path are captured at conversion, never at optimization.
(defun ir-node ((kind str) (count i64) (flags i64) (env node) (path node)) node
  (let ((x (tn-record kind count)))
    (set-at! x 2 (iv-num flags)) (set-at! x 5 env) (set-at! x 6 path) x))
(defun ir-constant ((value node) (type node) (name node)) node
  (let ((k (tn-record "sb-kernel::constant" 8)))
    (set-at! k 2 (iv-num 4)) (set-at! k 3 name) (set-at! k 4 type)
    (set-at! k 5 (node "t")) (set-at! k 8 value) k))
(defun ir-ref ((leaf node) (type node) (env node) (path node)) node
  (let ((x (ir-node "sb-c::ref" 10 0 env path)))
    (set-at! x 7 type) (set-at! x 9 leaf) x))
(defun ir-combination ((fun node) (wild node) (env node) (path node) (expansions node)) node
  (let ((x (ir-node "sb-c::combination" 17 33 env path)))
    (set-at! x 7 wild) (set-at! x 9 fun) (set-at! x 15 expansions)
    (set-at! x 16 (iv-num -1)) x))
(defun ir-if ((test node) (yes node) (no node) (env node) (path node)) node
  (let ((x (ir-node "sb-c::cif" 11 1 env path)))
    (set-at! x 7 test) (set-at! x 8 yes) (set-at! x 10 no) x))
(defun ir-return ((v node) (fun node) (wild node) (env node) (path node)) node
  (let ((x (ir-node "sb-c::creturn" 9 1 env path)))
    (set-at! x 7 fun) (set-at! x 8 v) (set-at! x 9 wild) x))
(defun ir-node-dest ((x node)) node
  (let ((v (at x 8))) (if (ir-lvar? v) (at v 1) (ci-nil))))
(defun ir-continuation ((s node) (x node) (next node) (v node)) node
  (ir-use-ctran s x next)
  (if (ci-ok s) (ir-use-lvar s x v true) (ci-nil)))
(defun ir-reference ((s node) (start node) (next node) (v node) (ref node)) node
  (let ((leaf (at ref 9)))
    (set-at! leaf 6 (dl-pair ref (at leaf 6)))
    (ir-link-node s ref start)
    (if (ci-ok s) (ir-continuation s ref next v) (ci-nil))))
