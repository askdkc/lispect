; SBCL src/compiler/assem.lisp STMT, section links and EMIT.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Each section is a cons of its permanent :IGNORE sentinel and current tail.
(defun am-stmt ((labels node) (vop node) (prefix node) (op node) (operands node)) node
  (let ((v (tn-record "sb-assem::stmt" 8)))
    (set-at! v 1 labels) (set-at! v 2 vop) (set-at! v 3 prefix)
    (set-at! v 4 op) (set-at! v 8 operands) v))
(defun am-stmt? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 9) (= (get v 0) "sb-assem::stmt")))
(defun am-section ((ignore node)) node
  (let ((head0 (am-stmt (ci-nil) (ci-nil) (iv-num 0) ignore (ci-nil))))
    (dl-pair head0 head0)))
(defun am-section? ((v node)) bool
  (and (ci-pair v) (am-stmt? (ci-car v)) (am-stmt? (ci-cdr v))
       (= (ci-kw (at (ci-car v) 4)) "ignore")))
(defun am-insert ((v node) (prev node)) node
  (let ((next (at prev 7)))
    (set-at! prev 7 v) (set-at! v 6 prev) (set-at! v 7 next)
    (unless (ci-null next) (set-at! next 6 v)) v))
(defun am-delete ((s node) (section node) (v node)) node
  (let ((prev (at v 6)) (next (at v 7)))
    (if (ci-null prev) (ci-bad s "cannot remove section sentinel")
      (progn
        (when (same-node? (ci-cdr section) v) (set-at! section 1 prev))
        (set-at! prev 7 next)
        (unless (ci-null next) (set-at! next 6 prev))
        (if (ci-null next) (ci-nil) prev)))))
(defun am-append ((s node) (a node) (b node)) node
  (if (or (not (am-section? a)) (not (am-section? b)) (same-node? a b))
    (ci-bad s "invalid section splice")
    (let* ((last (ci-cdr a)) (head0 (ci-car b)) (first (at head0 7)))
      (unless (ci-null first)
        (set-at! last 7 first) (set-at! first 6 last)
        (set-at! a 1 (ci-cdr b)) (set-at! head0 7 (ci-nil)) (set-at! b 1 head0))
      a)))
(defun am-label? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 5) (= (get v 0) "sb-assem::label")))
(defun am-labels ((s node) (v node) (more node)) node
  (let* ((a (at v 1)) (old (if (am-label? a) (ci-one a) a))
         (tail (if (am-label? more) (ci-one more) more))
         (labels (if (ci-null old) tail (sl-nconc s (two "args" old tail))))
         (value (if (and (ci-pair labels) (ci-null (ci-cdr labels))) (ci-car labels) labels)))
    (set-at! v 1 value) value))
(defun am-replace ((v node) (prefix node) (op node) (operands node)) node
  (set-at! v 3 prefix) (set-at! v 4 op) (set-at! v 8 operands) v)
(defun am-emit ((s node) (section node) (vop node) (thing node)) node
  (let ((tail (ci-cdr section)))
    (cond ((am-label? thing)
           (if (ci-null (at tail 4)) (progn (am-labels s tail thing) (progn0))
             (set-at! section 1 (am-insert (am-stmt thing vop (iv-num 0) (ci-nil) (ci-nil)) tail))))
          (else
            (let ((op (sd-first thing)) (args (ci-cdr thing)))
              (unless (ci-has " .align .byte .skip .lispwords " (ci-name op))
                (each (ci-pack s args) (lambda ((x node)) unit
                  (when (am-label? x) (set-at! x 4 (node "t"))))))
              (if (ci-null (at tail 4))
                (progn (when (ci-null (at tail 2)) (set-at! tail 2 vop))
                       (am-replace tail (iv-num 0) op args) (progn0))
                (set-at! section 1 (am-insert (am-stmt (ci-nil) vop (iv-num 0) op args) tail))))))
    (ci-cdr section)))
