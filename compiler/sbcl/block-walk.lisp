; SBCL 2.6.11 src/compiler/{macros,meta-vmdef,ltn,tn,ir2tran}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun bw-blocks ((s node) (c node) (visit (fn (node) unit))) unit
  (let ((p (dl-box (at (at c 3) 6))))
    (while (and (ir-block? (at p 0)) (not (same-node? (at p 0) (at c 4))) (ci-budget s))
      (let ((b (at p 0))) (funcall visit b) (set-at! p 0 (at b 6))))))
; Cache NODE-NEXT before invoking the visitor. A tail call or CAST can
; split the block at this node and change BLOCK-LAST during annotation.
(defun bw-nodes ((s node) (b node) (visit (fn (node) unit))) unit
  (let ((p (dl-box (at b 4))))
    (while (and (ir-ctran? (at p 0)) (ci-budget s))
      (let ((x (at (at p 0) 2)))
        (if (ci-null x) (progn (ci-error s "error" "IR1 edge without node") (progn0))
          (progn (set-at! p 0 (at x 3)) (funcall visit x)
                 (when (same-node? x (at b 5)) (set-at! p 0 (ci-nil)))))))))
(defun bw-ltn ((s node) (c node) (analyze (fn (node) unit)) (finish (fn (node) unit))) node
  (let ((ic (at c 13)))
    (if (not (ir-kind? ic "sb-c::ir2-component")) (ci-type-error s "GTN analysis required")
      (progn
        (bw-blocks s c (lambda ((b node)) unit
          (if (ci-null (at b 17)) (set-at! b 17 (ve-block b))
            (progn (ci-error s "error" "IR2 block already assigned") (progn0)))))
        (bw-blocks s c analyze)
        (when (ci-ok s) (funcall finish c))
        (bw-blocks s c (lambda ((b node)) unit
          (when (and (ve-block? (at b 17)) (ci-pair (at (at b 17) 6)))
            (set-at! ic 8 (dl-pair b (at ic 8))))))
        (node "values")))))
(defun bw-label ((b node) (trampoline bool) (make (fn (node) node))) node
  (let ((info (at b 17)) (index (if trampoline 18 17)))
    (when (ci-null (at info index))
      (set-at! info index (funcall make (dl-text (if trampoline "trampoline" "basic block")))))
    (at info index)))
(defun bw-drop? ((x node) (target node)) bool
  (let ((b (ir-node-block x)))
    (and (ir-block? b) (same-node? (at b 5) x) (ve-block? (at b 17)) (ve-block? (at target 17))
         (same-node? (at (at b 17) 2) (at target 17)))))
(defun bw-drop ((b node)) node
  (set-at! (at b 17) 19 (node "t")) (ci-nil))
(defun bw-ir2 ((s node) (c node) (visit (fn (node) unit))) node
  (let ((p (dl-box (at (at c 3) 17))) (num (iv-num 0)))
    (while (and (ve-block? (at p 0)) (ci-budget s))
      (let ((b (at (at p 0) 1)))
        (unless (ci-null (at b 4))
          (set-at! b 1 (iv-num (pos num))) (funcall visit b) (move num (+ (pos num) 1)))
        (set-at! p 0 (at (at p 0) 2))))
    (node "values")))
