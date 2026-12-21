
; Adapted from SBCL src/code/list.lisp (MEMBER, ASSOC, RASSOC and
; WITH-MEMBER-TEST callers). See compiler/sbcl/COPYING. Pass real
; tails to the answer and preserve the argument order of asymmetric tests.
(defun sl-options ((s node) (args node) (pred bool)) node
  (let* ((key (ci-opt args 2 "key" (ci-nil))) (test (ci-opt args 2 "test" (missing)))
         (neg (ci-opt args 2 "test-not" (missing))) (allow (ci-opt args 2 "allow-other-keys" (ci-nil))))
    (when (or (< (size args) 2) (/= (rem (size args) 2) 0)) (ci-bad s "invalid list arguments") (progn0))
    (when (and (found test) (found neg)) (ci-bad s "both :test and :test-not") (progn0))
    (when (ci-null allow)
      (fold (i 0 (/ (size args) 2)) (k 0)
        (when (and (> i 0) (not (ci-has (if pred " key allow-other-keys " " key test test-not allow-other-keys ")
                                    (ci-kw (at args (* 2 i))))))
          (ci-bad s "unknown list keyword") (progn0)) 0))
    (two (if (found neg) "neg" "pos") key (if (found neg) neg test))))
(defun sl-key ((s node) (env node) (opts node) (x node)) node
  (let ((key (at opts 0)))
    (if (ci-null key) x (dl-primary (ce-call s env key (one "args" x))))))
(defun sl-test ((s node) (env node) (opts node) (x node) (y node)) bool
  (let ((test (at opts 1)))
    (if (not (found test)) (ci-eql x y)
      (/= (= (tag opts) "neg") (dl-truth (dl-primary (ce-call s env test (two "args" x y))))))))
(defun sl-find ((s node) (env node) (op str) (args node)) node
  (let* ((member (begins op "member")) (right (begins op "rassoc"))
         (pred (repl-contains op "-if")) (neg (repl-contains op "-not"))
         (opts (sl-options s args pred)) (item (ci-arg args 0))
         (p (dl-box (ci-arg args 1))) (out (dl-box (missing))))
    (while (and (not (found (at out 0))) (ci-more p) (ci-budget s))
      (let* ((tail (at p 0)) (entry (ci-pop p)))
        (cond
          ((and (not member) (ci-null entry)) (progn0))
          ((and (not member) (not (ci-pair entry))) (ci-wrong s op entry "list") (progn0))
          (else
            (let* ((element (cond (member entry) (right (ci-cdr entry)) (else (ci-car entry))))
                   (value (sl-key s env opts element)))
              (when (if pred (/= neg (dl-truth (dl-primary (ce-call s env item (one "args" value)))))
                        (sl-test s env opts item value))
                (dl-store out (if member tail entry)) (progn0)))))))
    (cond ((found (at out 0)) (at out 0)) ((ci-null (at p 0)) (ci-nil))
          (else (ci-wrong s op (at p 0) "list")))))
(defun sl-eql-member ((s node) (item node) (xs node)) bool
  ; A built-in EQL comparison needs no evaluator call. Bound this
  ; traversal independently by detecting a repeated tail. Stop at the
  ; first match, before inspecting any unneeded dotted or cyclic tail.
  (let ((fast (dl-box xs)) (slow (dl-box xs)) (odd (node "")))
    (while (and (ci-ok s) (ci-more fast) (not (ci-eql item (ci-car (at fast 0)))))
      (ci-next fast)
      (if (found odd)
        (progn (ci-next slow) (set-tag! odd ""))
        (set-tag! odd "odd"))
      (when (and (ci-more fast) (same-node? (at fast 0) (at slow 0)))
        (ci-type-error s "circular set") (progn0)))
    (unless (or (ci-more fast) (ci-null (at fast 0))) (ci-wrong s "set" xs "list") (progn0))
    (and (ci-ok s) (ci-more fast))))
(defun sl-contains ((s node) (env node) (opts node) (item node) (xs node) (reverse bool)) bool
  (if (and (ci-null (at opts 0)) (not (found (at opts 1)))) (sl-eql-member s item xs)
    (sl-contains-by s env opts item xs reverse)))
(defun sl-contains-by ((s node) (env node) (opts node) (item node) (xs node) (reverse bool)) bool
  (let ((p (dl-box xs)) (x (sl-key s env opts item)) (done (node "")))
    (while (and (ci-more p) (not (found done)) (ci-budget s))
      (let ((y (sl-key s env opts (ci-pop p))))
        (when (if reverse (sl-test s env opts y x) (sl-test s env opts x y)) (set-tag! done "yes"))))
    (unless (or (found done) (ci-null (at p 0))) (ci-wrong s "set" xs "list") (progn0))
    (found done)))
(defun sl-collect ((s node) (env node) (opts node) (a node) (b node) (out node)
                   (keep bool) (reverse bool) (subset bool)) node
  (let ((p (dl-box a)) (answer (dl-box out)))
    (while (and (ci-more p) (or (not subset) (dl-truth (at answer 0))) (ci-budget s))
      (let ((v (ci-pop p)))
        (when (= keep (sl-contains s env opts v b reverse))
          (dl-store answer (if subset (ci-nil) (dl-pair v (at answer 0)))) (progn0))))
    (unless (or (ci-null (at p 0)) (and subset (ci-null (at answer 0))))
      (ci-wrong s "set" a "list") (progn0))
    (at answer 0)))
(defun sl-set ((s node) (env node) (op str) (args node)) node
  (let* ((opts (sl-options s args false)) (a (ci-arg args 0)) (b (ci-arg args 1))
         (union (or (= op "union") (= op "nunion")))
         (intersect (or (= op "intersection") (= op "nintersection")))
         (xor (or (= op "set-exclusive-or") (= op "nset-exclusive-or"))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (dl-kind b "listp")) (ci-wrong s op b "list"))
          ((= op "adjoin") (if (sl-contains s env opts a b false) b (dl-pair a b)))
          ((not (dl-kind a "listp")) (ci-wrong s op a "list"))
          ((= op "subsetp") (sl-collect s env opts a b (ci-yes) false false true))
          (else
            (let ((out (sl-collect s env opts a b (if union b (ci-nil)) intersect false false)))
              (if xor (sl-collect s env opts b a out false true false) out))))))

; MAPLIST, MAPL and MAPCON pass actual tails to the callback. Advance
; each cursor before the call so that a callback can inspect aliases.
(defun sl-map-tails ((s node) (env node) (op str) (args node)) node
  (let* ((n (size args)) (fn (ci-arg args 0)) (pending (node "args"))
         (done (node "")) (head (dl-pair (ci-nil) (ci-nil))) (tail (dl-box head)))
    (when (< n 2) (ci-bad s op) (progn0))
    (fold (i 1 n) (k 0)
      (let ((xs (at args i)))
        (unless (dl-kind xs "listp") (ci-wrong s op xs "list") (progn0))
        (push! pending xs)) 0)
    (while (and (ci-budget s) (not (found done)))
      (let ((actual (node "args")))
        (fold (i 0 (size pending)) (k 0)
          (let ((p (at pending i)))
            (cond ((ci-null p) (set-tag! done "end"))
                  ((not (ci-pair p)) (ci-wrong s op p "list") (progn0))
                  (else (push! actual p) (set-at! pending i (ci-cdr p)))) 0))
        (when (and (ci-ok s) (not (found done)))
          (let ((v (dl-primary (ce-call s env fn actual))))
            (unless (= op "mapl")
              (let ((part (if (= op "maplist") (ci-one v) v)))
                (unless (ci-null part)
                  (unless (ci-pair (at tail 0)) (ci-type-error s op) (progn0))
                  (when (ci-ok s)
                    (set-at! (at tail 0) 1 part)
                    (dl-store tail part)
                    (while (and (ci-pair (ci-cdr (at tail 0))) (ci-budget s))
                      (ci-next tail))))))))))
    (if (= op "mapl") (ci-arg args 1) (ci-cdr head))))
