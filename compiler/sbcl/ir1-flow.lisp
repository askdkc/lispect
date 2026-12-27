; SBCL 2.6.11 src/compiler/{node,ir1tran,ir1util,ir1opt}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; CTRAN is a control edge, LVAR a value edge. A LVAR keeps zero or one
; use directly and promotes to a proper list only at a join.
(defun ir-ctran ((kind node)) node
  (let ((edge (tn-record "sb-c::ctran" 5))) (set-at! edge 1 kind) edge))
(defun ir-lvar ((dest node)) node
  (let ((v (tn-record "sb-c::lvar" 10)))
    (set-at! v 1 dest) (set-at! v 4 (node "t")) v))
(defun ir-block ((s node) (start node) (component node)) node
  (let ((b (tn-record "sb-c::cblock" 24)))
    (set-at! b 4 start) (set-at! b 8 (iv-num 7)) (set-at! b 15 component)
    (set-at! b 19 (ci-keyword s "none")) (set-at! b 23 (iv-num 0)) b))
(defun ir-loop ((kind node) (head0 node) (tail node)) node
  (let ((v (tn-record "sb-c::cloop" 9)))
    (set-at! v 1 kind) (set-at! v 2 head0) (set-at! v 3 tail) (set-at! v 7 (iv-num 0)) v))
(defun ir-component ((s node) (head0 node) (tail node) (failed node)) node
  (let ((c (tn-record "sb-c::component" 18)))
    (set-at! c 3 head0) (set-at! c 4 tail) (set-at! c 5 tail)
    (set-at! c 8 (node "t")) (set-at! c 9 (iv-num 0)) (set-at! c 10 (iv-num 0))
    (set-at! c 12 (dl-text "<unknown>")) (set-at! c 14 failed)
    (set-at! c 17 (ir-loop (ci-keyword s "outer") head0 (ci-one tail))) c))
(defun ir-ctran? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 6) (= (get v 0) "sb-c::ctran")))
(defun ir-lvar? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 11) (= (get v 0) "sb-c::lvar")))
(defun ir-block? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 25) (= (get v 0) "sb-c::cblock")))
(defun ir-component? ((v node)) bool
  (and (= (tag v) "struct") (= (size v) 19) (= (get v 0) "sb-c::component")))
(defun ir-node-block ((x node)) node
  (let ((prev (at x 4))) (if (ir-ctran? prev) (at prev 4) (ci-nil))))
(defun ir-link-node ((s node) (x node) (edge node)) node
  (if (not (ci-null (at edge 2))) (ci-error s "error" "control edge has a successor")
    (progn (set-at! edge 2 x) (set-at! x 4 edge) edge)))
(defun ir-link-blocks ((s node) (from node) (to node)) node
  (if (or (vp-member? (at from 3) to) (vp-member? (at to 2) from))
    (ci-error s "error" "duplicate control flow edge")
    (progn (set-at! from 3 (dl-pair to (at from 3)))
           (set-at! to 2 (dl-pair from (at to 2))) (node "values"))))
(defun ir-unlink-blocks ((s node) (from node) (to node)) node
  (if (not (and (vp-member? (at from 3) to) (vp-member? (at to 2) from)))
    (ci-error s "error" "missing control flow edge")
    (progn (set-at! from 3 (se-delq1 s to (at from 3)))
           (set-at! to 2 (se-delq1 s from (at to 2))) (node "values"))))
(defun ir-use-ctran ((s node) (x node) (edge node)) node
  (let ((from (ir-node-block x)) (kind (ci-kw (at edge 1))) (to (at edge 4)))
    (cond ((not (ir-block? from)) (ci-error s "error" "node has no block"))
          ((= kind "unused")
           (set-at! edge 4 from) (set-at! edge 1 (ci-keyword s "inside-block"))
           (set-at! edge 3 x) (set-at! x 3 edge) edge)
          ((or (/= kind "block-start") (not (ir-block? to))) (ci-type-error s "block-start CTRAN"))
          ((or (dl-truth (at from 5)) (dl-truth (at from 3))) (ci-error s "error" "block already ended"))
          (else (ir-link-blocks s from to)
                (when (ci-ok s) (set-at! from 5 x)) (at to 2)))))
(defun ir-insert-before ((s node) (old node) (new node)) node
  (let ((prev (at old 4)) (edge (ir-ctran (ci-keyword s "unused"))))
    (if (not (and (ir-ctran? prev) (same-node? (at prev 2) old) (ir-block? (at prev 4))))
      (ci-error s "error" "missing predecessor")
      (progn (set-at! prev 2 (ci-nil))
             (ir-link-node s new prev) (ir-use-ctran s new edge)
             (set-at! edge 5 (at prev 5)) (ir-link-node s old edge) (node "values")))))
(defun ir-insert-after ((s node) (old node) (new node)) node
  (let ((next (at old 3)) (block (ir-node-block old)))
    (cond ((not (ir-block? block)) (ci-error s "error" "node has no block"))
          ((ir-ctran? next)
           (if (ci-null (at next 2)) (ci-error s "error" "missing successor")
             (ir-insert-before s (at next 2) new)))
          (else
            (let ((edge (ir-ctran (ci-keyword s "unused"))))
              (ir-link-node s new edge) (set-at! block 5 new) (ir-use-ctran s old edge))))))
(defun ir-flag ((obj node) (slot i64) (bit i64)) unit
  (set-at! obj slot (iv-num (logior (pos (at obj slot)) bit))))
(defun ir-reoptimize ((s node) (lvar node)) unit
  (set-at! lvar 2 (ci-nil))
  (let ((dest (at lvar 1)))
    (unless (ci-null dest)
      (set-at! lvar 4 (node "t")) (ir-flag dest 2 1)
      (let ((b (ir-node-block dest)))
        (when (ir-block? b)
          (ir-flag b 8 1)
          (let ((c (at b 15)))
            (when (and (ir-component? c) (/= (get c 8) "t"))
              (set-at! c 8 (ci-keyword s "maybe")))))))))
(defun ir-use-lvar ((s node) (x node) (v node) (optimize bool)) node
  (cond ((not (ci-null (at x 8))) (ci-error s "error" "node already has an LVAR"))
        ((ci-null v) (node "values"))
        ((not (ir-lvar? v)) (ci-type-error s "LVAR"))
        (else
          (let ((uses (at v 3)))
            (cond ((ci-null uses) (set-at! v 3 x))
                  ((ci-pair uses) (set-at! v 3 (dl-pair x uses)))
                  (else (set-at! v 3 (ci-two x uses))))
            (set-at! x 8 v) (when optimize (ir-reoptimize s v))
            (node "values")))))
(defun ir-flush-node ((x node)) unit
  (let ((b (ir-node-block x)))
    (when (ir-block? b)
      (ir-flag b 8 2)
      (when (ir-component? (at b 15)) (set-at! (at b 15) 8 (node "t"))))
    (set-at! x 8 (ci-nil))))
(defun ir-drop-use ((s node) (x node)) node
  (let ((v (at x 8)))
    (when (ir-lvar? v)
      (let* ((uses (at v 3)) (new (if (ci-pair uses) (se-delq1 s x uses) (ci-nil))))
        (set-at! v 3 (if (and (ci-pair new) (ci-null (ci-cdr new))) (ci-car new) new)))
      (ir-flush-node x))
    (node "values")))

(defun ir-empty ((s node) (failed node)) node
  (let* ((head0 (ir-block s (ci-nil) (ci-nil))) (tail (ir-block s (ci-nil) (ci-nil)))
         (c (ir-component s head0 tail failed)))
    (set-at! head0 16 (node "t")) (set-at! tail 16 (node "t"))
    (set-at! head0 15 c) (set-at! tail 15 c)
    (set-at! head0 6 tail) (set-at! tail 7 head0) c))
(defun ir-add-dfo ((s node) (b node) (after node)) node
  (let ((c (at after 15)) (next (at after 6)))
    (if (or (not (ir-component? c)) (= (ci-kw (at c 2)) "deleted") (not (ir-block? next)))
      (ci-error s "error" "invalid DFO insertion")
      (progn (set-at! b 15 c) (set-at! after 6 b) (set-at! b 7 after)
             (set-at! b 6 next) (set-at! next 7 b) (node "values")))))
(defun ir-remove-dfo ((s node) (b node)) node
  (let ((next (at b 6)) (prev (at b 7)))
    (if (not (and (ir-block? next) (ir-block? prev))) (ci-error s "error" "invalid DFO removal")
      (progn (set-at! b 15 (ci-nil)) (set-at! prev 6 next) (set-at! next 7 prev) (node "values")))))
(defun ir-clear-flags ((s node) (c node)) node
  (let ((head0 (at c 3)) (tail (at c 4)))
    (set-at! head0 16 (node "t")) (set-at! tail 16 (node "t"))
    (let ((p (dl-box (at head0 6))))
      (while (and (ir-block? (at p 0)) (not (same-node? (at p 0) tail)) (ci-budget s))
        (set-at! (at p 0) 16 (ci-nil)) (set-at! p 0 (at (at p 0) 6))))
    (node "values")))
(defun ir-marked? ((b node)) bool (/= (logand (pos (at b 8)) 8) 0))
(defun ir-deleted? ((edge node)) bool
  (or (not (ir-ctran? edge)) (not (ir-block? (at edge 4)))
      (ci-null (at (at edge 4) 15)) (ir-marked? (at edge 4))))
(defun ir-queue-delete ((b node)) unit
  (unless (ir-marked? b)
    (ir-flag b 8 8)
    (let ((c (at b 15))) (set-at! c 16 (dl-pair b (at c 16))))))
; Explicit stack keeps the DFS order of MARK-FOR-DELETION on deep CFGs.
(defun ir-mark-delete ((s node) (b node)) node
  (let ((c (at b 15)) (todo (dl-box (ci-one b))))
    (unless (ir-marked? b)
      (while (and (ci-more todo) (ci-budget s))
        (let ((next (ci-pop todo)))
          (unless (ir-marked? next)
            (ir-queue-delete next)
            (let ((pred (dl-box (at next 2))) (stack (dl-box (ci-nil))))
              (while (ci-more pred)
                (let ((p (ci-pop pred)))
                  (unless (or (ir-marked? p) (same-node? p (at c 3)))
                    (set-at! stack 0 (dl-pair p (at stack 0))))))
              (while (ci-more stack) (set-at! todo 0 (dl-pair (ci-pop stack) (at todo 0))))))))
      (set-at! c 11 (node "t")))
    (node "values")))
(defun ir-delete-use ((s node) (x node)) node
  (let ((v (at x 8)))
    (when (ir-lvar? v)
      (ir-drop-use s x)
      (if (ci-null (at v 3))
        (let ((dest (at v 1)))
          (when (and (not (ci-null dest)) (not (ir-deleted? (at dest 4))))
            (ir-mark-delete s (ir-node-block dest)) (progn0)))
        (ir-reoptimize s v)))
    (node "values")))
(defun ir-immediate? ((v node) (x node) (single bool)) bool
  (let ((dest (at v 1)) (next (at x 3)) (b (ir-node-block x)))
    (if (ir-ctran? next) (same-node? (at next 2) dest)
      (and (ir-block? b) (not (ci-null dest)) (ci-pair (at b 3))
           (let ((succ (ci-car (at b 3))))
             (and (or (not single) (ci-null (ci-cdr (at succ 2))))
                  (same-node? (at succ 4) (at dest 4))))))))
(defun ir-split ((s node) (x node)) node
  (let ((b (ir-node-block x)) (start (at x 3)))
    (cond ((not (ir-block? b)) (ci-type-error s "node block"))
          ((same-node? (at b 5) x) (ci-nil))
          ((or (not (ir-ctran? start)) (/= (ci-kw (at start 1)) "inside-block") (ir-marked? b))
           (ci-error s "error" "cannot split IR1 block"))
          (else
           (let* ((c (at b 15)) (new (ir-block s start c)) (succ (dl-box (at b 3))) (p (dl-box start)))
             (ir-add-dfo s new b)
             (when (ci-ok s)
               (set-at! new 3 (at b 3)) (set-at! new 5 (at b 5))
               (set-at! new 8 (iv-num (logior 3 (logand 4 (pos (at b 8))))))
               (set-at! start 1 (ci-keyword s "block-start")) (set-at! start 3 (ci-nil))
               (set-at! b 5 x) (set-at! x 3 (ci-nil))
               (while (ci-more succ)
                 (let ((pred (dl-box (at (ci-pop succ) 2))))
                   (while (and (ci-more pred) (not (same-node? (ci-car (at pred 0)) b))) (ci-pop pred))
                   (when (ci-more pred) (set-at! (at pred 0) 0 new))))
               (set-at! b 3 (ci-nil)) (ir-link-blocks s b new)
               (set-at! c 11 (node "t"))
               (while (and (ir-ctran? (at p 0)) (ci-budget s))
                 (let ((edge (at p 0)))
                   (set-at! edge 4 new)
                   (set-at! p 0 (if (ci-null (at edge 2)) (ci-nil) (at (at edge 2) 3))))))
             new)))))
(defun ir-ensure-start ((s node) (edge node) (component node)) node
  (let ((kind (ci-kw (at edge 1))))
    (cond ((= kind "unused")
           (set-at! edge 4 (ir-block s edge component)) (set-at! edge 1 (ci-keyword s "block-start")))
          ((= kind "inside-block") (ir-split s (at edge 3)) (progn0))
          ((= kind "block-start") (progn0))
          (else (ci-type-error s "CTRAN kind") (progn0)))
    (node "values")))
