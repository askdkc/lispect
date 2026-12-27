; SBCL 2.6.11 src/code/backq.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. Subforms pair a rendering
; operation (quote, eval, append, nconc) with the expression to insert.
(defun bq-struct? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 3) (= (get v 0) "sb-impl::comma")))
(defun bq-valid? ((v node)) bool
  (and (bq-struct? v) (ci-has " 0 1 2 " (get v 2))))
(defun bq-comma ((x node) (kind i64)) node
  (add (two "struct" (node "sb-impl::comma") x) (iv-num kind)))
(defun bq-marker ((x node)) str
  (let ((op (ci-car x)))
    (cond ((and (= (tag op) "sym") (= (get op 2) "lispect-reader")) (ci-key op))
          ((= (ci-key op) "lispect-sb::%comma") "unquote")
          ((= (ci-key op) "lispect-sb::%comma-dot") "unquote-nsplice")
          ((= (ci-key op) "lispect-sb::%comma-at") "unquote-splicing")
          ((= (ci-key op) "sb-int::quasiquote") "quasiquote")
          (else ""))))
(defun bq-kind ((x node)) i64
  (cond ((bq-valid? x) (pos (at x 2)))
        ((ci-pair x)
         (let ((key (bq-marker x)))
           (cond ((= key "unquote") 0) ((= key "unquote-nsplice") 1)
                 ((= key "unquote-splicing") 2) (else -1))))
        (else -1)))
(defun bq-expr ((x node)) node
  (if (bq-struct? x) (at x 1) (ci-first x 1)))
(defun bq-ctor ((kind i64)) str
  (cond ((= kind 0) "unquote") ((= kind 1) "unquote-nsplice") (else "unquote-splice")))
(defun bq-splice? ((part node)) bool
  (or (= (tag part) "append") (= (tag part) "nconc")))
(defun bq-self? ((x node)) bool
  (and (not (ci-pair x)) (or (/= (tag x) "sym") (ci-keyword? x))))
(defun bq-constant? ((part node)) bool
  (let ((x (at part 0)))
    (or (= (tag part) "quote") (bq-self? x)
        (and (= (ci-key (ci-car x)) "quote") (ci-pair (ci-cdr x)) (ci-null (ci-cdr (ci-cdr x)))))))
(defun bq-value ((part node)) node
  (let ((x (at part 0)))
    (if (or (= (tag part) "quote") (not (ci-pair x))) x (ci-first x 1))))
(defun bq-render ((sym (fn (str) node)) (part node)) node
  (let ((x (at part 0)))
    (if (and (= (tag part) "quote") (not (bq-self? x))) (ci-two (funcall sym "quote") x) x)))
(defun bq-has-splice? ((parts node) (n i64)) bool
  (fold (i 0 n) (yes false) (or yes (bq-splice? (at parts i)))))
; QQ-FOLD-SUFFIX. Only literal QUOTE subforms can become shared tails.
; The sole terminal splice of a proper list becomes its dotted tail.
(defun bq-fold ((parts node) (vectorp bool)) node
  (let* ((n (size parts)) (start (iv-num n)))
    (when (or (not vectorp) (bq-has-splice? parts n))
      (while (and (> n 1) (> (pos start) 0) (= (get parts (- (pos start) 1)) "quote"))
        (move start (- (pos start) 1))))
    (cond ((< (pos start) n)
           (let* ((head-items (fold (i 0 (pos start)) (xs (node "dot")) (add xs (at parts i))))
                  (tail (fold (i (pos start) n) (xs (node "args")) (add xs (at (at parts i) 0)))))
             (add head-items (one "quote" (dl-tail-list tail (= (tag parts) "dot"))))))
          ((and (not vectorp) (= (tag parts) "list") (> n 0)
                (bq-splice? (at parts (- n 1))) (not (bq-has-splice? parts (- n 1))))
           (set-tag! parts "dot")
           (set-at! parts (- n 1) (one "eval" (at (at parts (- n 1)) 0))) parts)
          (else parts))))
(defun bq-spliced-form ((sym (fn (str) node)) (parts node) (vectorp bool)) node
  (let* ((last (- (size parts) 1)) (part (at parts last)) (x (bq-render sym part))
         (tail (cond ((or (= (tag parts) "dot") (bq-splice? part))
                      (if vectorp (dl-pair (funcall sym "append") (ci-two x (ci-nil))) x))
                     ((bq-constant? part) (ci-two (funcall sym "quote") (ci-one (bq-value part))))
                     (else (ci-two (funcall sym "list") x))))
         (form (fold (i 0 last) (rest tail)
                 (let* ((p (at parts (- (- last 1) i))) (op (funcall sym (if (bq-splice? p) (tag p) "list*")))
                        (head-value (bq-render sym p)))
                   (if (and (ci-pair rest) (ci-eql (ci-car rest) op))
                     (dl-pair op (dl-pair head-value (ci-cdr rest)))
                     (dl-pair op (ci-two head-value rest)))))))
    (if vectorp (dl-pair (funcall sym "coerce")
                 (ci-two form (ci-two (funcall sym "quote") (funcall sym "simple-vector")))) form)))
(defun bq-assemble ((sym (fn (str) node)) (input node) (vectorp bool)) node
  (let* ((parts (bq-fold input vectorp)) (n (size parts)) (dot (= (tag parts) "dot")))
    (cond ((bq-has-splice? parts n) (one "eval" (bq-spliced-form sym parts vectorp)))
          ((fold (i 0 n) (ok true) (and ok (bq-constant? (at parts i))))
           (let ((items (fold (i 0 n) (xs (node "args")) (add xs (bq-value (at parts i))))))
             (one "quote" (if vectorp (dl-vector items) (dl-tail-list items dot)))))
          (else (let ((op (cond (vectorp "vector") (dot "list*") (else "list")))
                      (args (fold (i 0 n) (xs (node "args")) (add xs (bq-render sym (at parts i))))))
                  (one "eval" (dl-pair (funcall sym op) (dl-suffix args 0))))))))
; The template depth counts nested backquotes. Structural nesting
; is bounded separately, so a circular input cannot grow the stack.
(defun bq-unquote ((s node) (sym (fn (str) node)) (x node) (kind i64) (depth i64) (level i64)) node
  (if (= depth 0)
    (one (cond ((= kind 0) "eval") ((= kind 1) "nconc") (else "append")) x)
    (let* ((sub (bq-template s sym x (- depth 1) (+ level 1)))
           (splice (bq-splice? sub)) (quoted (= (tag sub) "quote"))
           (op (if splice (if (= kind 0) "unquote*" "unquote*-splice") (bq-ctor kind)))
           (arg (if quoted (ci-two (funcall sym "quote") (at sub 0)) (at sub 0))))
      (one (if quoted "eval" (tag sub)) (ci-two (funcall sym op) arg)))))
(defun bq-tail? ((v node)) bool
  (or (not (ci-pair v)) (>= (bq-kind v) 0) (= (bq-marker v) "quasiquote")))
(defun bq-list ((s node) (sym (fn (str) node)) (x node) (depth i64) (level i64)) node
  (let ((parts (node "list")) (p (dl-box x)) (fast (dl-box x)))
    (while (and (ci-ok s) (ci-more p) (or (= (size parts) 0) (not (bq-tail? (at p 0)))))
      (push! parts (bq-template s sym (ci-pop p) depth (+ level 1)))
      (when (ci-more fast) (ci-next fast))
      (when (ci-more fast) (ci-next fast))
      (when (and (ci-more p) (same-node? (at p 0) (at fast 0)))
        (ci-error s "error" "circular backquote template") (progn0)))
    (let ((tail (at p 0)))
      (when (and (ci-ok s) (not (ci-null tail)))
        (cond ((> (bq-kind tail) 0) (ci-error s "reader-error" "splicing comma after dot") (progn0))
              ((= (bq-kind tail) 0) (push! parts (bq-unquote s sym (bq-expr tail) 2 depth level)))
              (else (set-tag! parts "dot") (push! parts (bq-template s sym tail depth (+ level 1)))))))
    (if (ci-ok s) (bq-assemble sym parts false) (one "quote" (ci-nil)))))
(defun bq-template ((s node) (sym (fn (str) node)) (x node) (depth i64) (level i64)) node
  (cond ((not (ci-ok s)) (one "quote" (ci-nil)))
        ((> level 256) (one "quote" (ci-error s "reader-error" "backquote nesting limit")))
        ((>= (bq-kind x) 0) (bq-unquote s sym (bq-expr x) (bq-kind x) depth level))
        ((ci-pair x)
         (bq-list s sym x (if (= (bq-marker x) "quasiquote") (+ depth 1) depth) level))
        ((= (tag x) "vector")
         (let ((parts (fold (i 0 (size x)) (xs (node "list"))
                        (add xs (bq-template s sym (at x i) depth (+ level 1))))))
           (bq-assemble sym parts true)))
        (else (one "quote" x))))
(defun bq-expand ((s node) (sym (fn (str) node)) (x node)) node
  (let ((part (bq-template s sym x 0 0)))
    (cond ((bq-splice? part) (ci-error s "reader-error" "splicing comma at top level"))
          ((= (tag part) "quote") (ci-two (funcall sym "quote") (at part 0)))
          (else (at part 0)))))
