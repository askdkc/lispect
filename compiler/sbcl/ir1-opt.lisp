; SBCL src/compiler/{ir1util,ir1opt}.lisp (2.6.11).
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun ir-kind? ((x node) (type str)) bool
  (and (= (tag x) "struct") (> (size x) 0) (= (get x 0) type)))
(defun ir-constant-ref? ((x node)) bool
  (and (ir-kind? x "sb-c::ref") (ir-kind? (at x 9) "sb-kernel::constant")))
(defun ir-same-ref? ((a node) (b node)) bool
  (and (ir-kind? a "sb-c::ref") (ir-kind? b "sb-c::ref") (same-node? (at a 9) (at b 9))
       (or (ir-constant-ref? a) (and (not (ci-null (at a 10))) (same-node? (at a 10) (at b 10))))))
(defun ir-principal ((s node) (v node)) node
  (let ((p (dl-box v)))
    (while (and (ir-lvar? (at p 0))
                (let ((use (at (at p 0) 3)))
                  (or (ir-kind? use "sb-alien::cast") (ir-kind? use "sb-int::delay")
                      (ir-kind? use "sb-c::array-index-cast")))
                (ci-budget s))
      (set-at! p 0 (at (at (at p 0) 3) 11)))
    (at p 0)))
; A missing node denotes an unknown value. NIL is itself a known value.
(defun ir-ref-value ((x node)) node
  (if (ir-constant-ref? x) (at (at x 9) 8) (missing)))
(defun ir-constant-value ((v node)) node
  (let ((value (ir-ref-value (at v 3))))
    (if (ca-view? value) (missing) value)))
(defun ir-flush-dest ((s node) (v node)) node
  (when (ir-lvar? v)
    (if (not (ci-null (at v 8))) (progn (ci-unsupported s "flush-dest with annotations") (progn0))
      (let ((uses (at v 3)))
        (set-at! v 1 (ci-nil))
        (cond ((ci-pair uses)
               (let ((p (dl-box uses)))
                 (while (ci-more p) (ir-flush-node (ci-pop p)))))
              ((not (ci-null uses)) (ir-flush-node uses))
              (else (progn0)))
        (set-at! v 3 (ci-nil)))))
  (node "values"))
(defun ir-change-successor ((s node) (b node) (old node) (new node)) node
  (let ((last (at b 5)) (c (at b 15)))
    (cond ((or (ir-kind? last "sb-c::jump-table") (ir-kind? last "sb-c::vop-jumper"))
           (ci-unsupported s "IR1 multiway successor"))
          (else
            (ir-unlink-blocks s b old)
            (when (ci-ok s)
              (set-at! c 11 (node "t"))
              (let* ((branch (ir-kind? last "sb-c::cif"))
                     (target (if (and branch (same-node? new (at c 4)) (ci-pair (at b 3)))
                               (ci-car (at b 3)) new)))
                (unless (vp-member? (at b 3) target) (ir-link-blocks s b target) (progn0))
                (when branch
                  (when (same-node? (at last 8) old) (set-at! last 8 target))
                  (when (same-node? (at last 10) old) (set-at! last 10 target))
                  (when (same-node? (at last 8) (at last 10)) (set-at! c 8 (node "t"))))))
            (node "values")))))
(defun ir-remove-singleton ((s node) (b node) (x node) (prev node)) node
  (let ((target (ci-car (at b 3))) (c (at b 15)))
    (cond ((or (not (ir-block? target)) (ci-pair (ci-cdr (at b 3)))) (ci-bad s "expected one successor"))
          ((same-node? target b)
           (let ((exit0 (ir-node "sb-c::exit" 11 1 (at x 5) (at x 6))))
             (set-at! prev 2 (ci-nil)) (ir-link-node s exit0 prev)
             (set-at! b 5 exit0) (set-at! x 4 (ci-nil)) (ci-nil)))
          (else
            (ir-unlink-blocks s b target)
            (while (and (ci-pair (at b 2)) (ci-budget s))
              (ir-change-successor s (ci-car (at b 2)) b target))
            (when (and (ci-ok s) (ir-marked? b)) (set-at! c 16 (se-delq1 s b (at c 16))))
            (when (ci-ok s)
              (ir-remove-dfo s b) (ir-flag b 8 8) (set-at! x 4 (ci-nil)))
            (node "t")))))
(defun ir-unlink-node ((s node) (x node) (valued bool)) node
  (when valued (ir-delete-use s x) (progn0))
  (let ((prev (at x 4)) (b (ir-node-block x)) (edge (at x 3)))
    (cond ((not (ir-block? b)) (ci-type-error s "node block"))
          ((and (same-node? (at b 5) x) (= (ci-kw (at prev 1)) "block-start"))
           (ir-remove-singleton s b x prev))
          ((same-node? (at b 5) x)
           (set-at! b 5 (at prev 3)) (set-at! (at prev 3) 3 (ci-nil))
           (set-at! x 4 (ci-nil)) (ci-nil))
          ((or (not (ir-ctran? edge)) (ci-null (at edge 2))) (ci-bad s "missing next IR1 node"))
          (else
           (let ((next (at edge 2)))
             (set-at! prev 2 next) (set-at! next 4 prev)
             (when (ci-null (at prev 5)) (set-at! prev 5 (at edge 5)))
             (when (ir-kind? next "sb-c::cif") (ir-reoptimize s (at next 7)))
             (set-at! x 4 (ci-nil)) (ci-nil))))))
(defun ir-if-victim ((value node) (yes node) (no node)) node
  (cond ((found value) (if (ci-null value) yes no))
        ((same-node? yes no) no) (else (missing))))
(defun ir-optimize-if ((s node) (x node)) node
  (let* ((v (at x 7)) (b (ir-node-block x))
         (victim (ir-if-victim (ir-constant-value v) (at x 8) (at x 10))))
    (cond ((not (found victim)) (ci-nil))
          ((not (and (ir-block? b) (ir-component? (at b 15)))) (ci-type-error s "IF block"))
          (else
            (ir-flush-dest s v)
            (when (and (ci-ok s) (ci-pair (ci-cdr (at b 3)))) (ir-unlink-blocks s b victim) (progn0))
            (if (ci-ok s)
              (progn (set-at! (at b 15) 11 (node "t")) (ir-unlink-node s x false))
              (ci-nil))))))
; The native expression tree has no successor lists. Both arms have
; already been converted. Discard only a literal, effect-free test.
(defun ir-native-if ((test node) (yes node) (no node)) node
  (if (and (= (tag test) "constant") (not (ca-view? (at test 0))))
    (if (same-node? (ir-if-victim (at test 0) yes no) yes) no yes)
    (add (two "if" test yes) no)))
