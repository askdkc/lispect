; SBCL 2.6.11 src/code/early-extensions.lisp. Derived from CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun se-power-ceiling ((x i64)) i64
  (shl 1 (if (= x 0) 0 (cn-word-length (- x 1)))))
(defun se-align-up ((value node) (granularity node)) node
  (let ((mask (dl-sub granularity (iv-num 1))))
    (sp-op2 "logandc2" (dl-add value mask) mask)))
(defun se-list-at-least ((xs node) (length i64)) bool
  (let ((p (dl-box xs)) (left (iv-num length)))
    (while (and (> (pos left) 0) (ci-more p))
      (ci-next p) (move left (- (pos left) 1)))
    (= (pos left) 0)))
; DELQ1 bypasses one cons. Removing the head only changes the result.
(defun se-delq1 ((s node) (item node) (xs node)) node
  (let ((prev (dl-box (ci-nil))) (cur (dl-box xs)))
    (while (and (ci-more cur) (not (se-eq item (ci-car (dl-load cur)))) (ci-budget s))
      (dl-store prev (dl-load cur)) (ci-next cur))
    (cond ((not (ci-ok s)) (ci-nil))
          ((ci-null (dl-load cur)) xs)
          ((not (ci-more cur)) (ci-type-error s "delq1"))
          ((ci-null (dl-load prev)) (ci-cdr (dl-load cur)))
          (else (set-at! (dl-load prev) 1 (ci-cdr (dl-load cur))) xs))))
; ADJUST-LIST shares the original spine only for an exact length match.
(defun se-adjust ((xs node) (items node) (length i64) (initial node)) node
  (if (= (size items) length) xs
    (fold (i 0 length) (tail (ci-nil))
      (let ((j (- (- length i) 1)))
        (dl-pair (if (< j (size items)) (at items j) initial) tail)))))
; ANY/TYPE and EVERY/TYPE retain uncertainty until a decisive result.
; Traverse on demand so a decisive predicate skips the remaining calls.
(defun se-type-fold ((s node) (some bool) (xs node) (test (fn (node) node))) node
  (let ((cur (dl-box xs)) (certain (node "yes")) (decided (node "")))
    (while (and (ci-more cur) (not (found decided)) (ci-budget s))
      (let ((packet (dl-values (funcall test (ci-pop cur)))))
        (cond ((or (< (size packet) 2) (ci-null (at packet 1))) (set-tag! certain ""))
              ((= some (dl-truth (at packet 0))) (set-tag! decided "yes"))
              (else (progn0)))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((found decided) (cf-dual (dl-bool some) true))
          ((not (ci-null (dl-load cur))) (ci-type-error s "type list"))
          ((not (found certain)) (cf-dual (ci-nil) false))
          (else (cf-dual (dl-bool (not some)) true)))))
(defun se-type-bound ((x node)) node (if (ci-pair x) (ci-car x) x))
(defun se-self-evaluating ((s node) (x node)) bool
  (cond ((ci-pair x) false)
        ((/= (tag x) "sym") true)
        ((not (ci-keyword? x)) false)
        (else (let ((cell (ci-var s (ci-key x))))
                (or (not (found cell)) (same-node? cell x))))))

; NOT/TYPE and AND/TYPE share the (value, certainty) protocol. Keep the
; second operand under the IF so a definitive false never evaluates it.
(defun se-bind-type ((bind node) (pair node) (expr node) (body node)) node
  (dl-pair bind (dl-pair pair (ci-two expr body))))
(defun se-if ((op node) (test node) (yes node) (no node)) node
  (dl-pair op (dl-pair test (ci-two yes no))))
(defun se-not-type ((cl (fn (str) node)) (vars node) (expr node)) node
  (let ((vals (funcall cl "values")) (yes (node "t")) (no (ci-nil)))
    (se-bind-type (funcall cl "multiple-value-bind") vars expr
      (se-if (funcall cl "if") (ci-first vars 1)
        (dl-pair vals (ci-two (ci-two (funcall cl "not") (ci-car vars)) yes))
        (dl-pair vals (ci-two no no))))))
(defun se-and-type ((cl (fn (str) node)) (left node) (right node) (x node) (y node)) node
  (let* ((vals (funcall cl "values")) (bind (funcall cl "multiple-value-bind"))
         (and-op (funcall cl "and")) (not-op (funcall cl "not")) (branch (funcall cl "if"))
         (yes (node "t")) (no (ci-nil))
         (stop (dl-pair and-op (ci-two (ci-two not-op (ci-car left)) (ci-first left 1))))
         (both (dl-pair and-op (ci-two (ci-car left) (ci-car right))))
         (certain (dl-pair and-op (ci-two (ci-first right 1) (ci-two not-op (ci-car right)))))
         (out (se-if branch both (dl-pair vals (ci-two yes yes)) (dl-pair vals (ci-two no certain)))))
    (se-bind-type bind left x
      (se-if branch stop (dl-pair vals (ci-two no yes)) (se-bind-type bind right y out)))))

; COALESCE-TREE-P has two independent checks. The fast and slow
; cursors detect circular cdr chains. The path holds enclosing conses
; while descending into a car. Shared siblings need not be rejected.
(defun se-tree-seen ((path node) (x node)) bool
  (fold (i 0 (size path)) (seen false) (or seen (same-node? (at path i) x))))
(defun se-tree-car ((tail node) (path node) (depth i64) (left node)) bool
  (let ((v (ci-car tail)))
    (or (not (ci-pair v))
        (and (< depth 12) (not (se-tree-seen path v))
             (se-tree-spine v (add (copy path) tail) (+ depth 1) left)))))
(defun se-tree-spine ((xs node) (path node) (depth i64) (left node)) bool
  (let ((fast (dl-box (ci-cdr xs))) (slow (dl-box xs)) (ok (node "yes")))
    (while (and (found ok) (ci-more fast))
      (unless (and (se-tree-car (dl-load slow) path depth left)
                   (not (same-node? (dl-load fast) (dl-load slow)))
                   (> (pos left) 1))
        (set-tag! ok ""))
      (when (found ok) (move left (- (pos left) 1)))
      (ci-next slow) (ci-next fast) (ci-next fast))
    (while (and (found ok) (ci-more slow))
      (unless (se-tree-car (dl-load slow) path depth left) (set-tag! ok ""))
      (ci-next slow))
    (found ok)))
(defun se-coalesce? ((x node)) bool
  (and (ci-pair x) (se-tree-spine x (one "path" x) 0 (iv-num 4096))))
(defun se-eq ((x node) (y node)) bool
  (or (same-node? x y)
      (and (or (ci-null x) (= (tag x) "t") (= (tag x) "char") (sx-fixnum? x))
           (ci-eql x y))))
(defun se-list-equal ((s node) (x node) (y node) (eql bool)) bool
  (let ((a (dl-box x)) (b (dl-box y)) (ok (node "yes")))
    (while (and (found ok) (not (se-eq (dl-load a) (dl-load b)))
                (ci-more a) (ci-more b) (ci-budget s))
      (let ((v (ci-pop a)) (w (ci-pop b)))
        (unless (if eql (ci-eql v w) (se-eq v w)) (set-tag! ok ""))))
    (and (found ok) (se-eq (dl-load a) (dl-load b)))))
