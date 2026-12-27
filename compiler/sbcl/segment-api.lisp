; SBCL src/compiler/assem.lisp deferred label and fixup processing.
(defun sg-install ((s node) (pkg node)) unit
  (vp-describe s pkg "chooser" "chooser-" "index posn size alignment maybe-shrink worst-case-fun"
               " size alignment " "sb-assem::annotation")
  (vp-describe s pkg "filler" "filler-" "index posn bytes" "" "sb-assem::annotation")
  (pe-functions s "sb-assem" "segment" "emit-chooser finalize-segment segment-contents-as-vector
     write-segment-contents any-alignment-between-p")
  (xm-private s "sb-assem" "segment" "find-alignment %emit-postit %emit-filler compact-segment-buffer"))
(defun sg-postits ((s node) (seg node)) unit
  (let ((pending (at seg 15)))
    (set-at! seg 15 (ci-nil))
    (each (ci-pack s pending) (lambda ((fn node)) unit
      (when (ci-ok s) (as-back-patch s seg (iv-num 0) fn) (progn0))))))
(defun sg-label ((s node) (segment node) (note node)) node
  (sg-postits s segment)
  (if (ci-ok s) (as-note s segment note) (ci-nil)))
(defun sg-chooser ((s node) (seg node) (args node)) node
  (let ((note (tn-record "sb-assem::chooser" 6)))
    (fold (i 1 5) (k 0) (set-at! note (+ i 2) (at args i)) 0)
    (sg-reserve s seg note)))
(defun sg-between? ((s node) (segment node) (from node) (to node)) bool
  (let ((items (ci-pack s (at segment 7))))
    (fold (i 0 (size items)) (yes false)
      (let ((index (pos (at (at items i) 1))))
        (or yes (and (<= (pos (at from 1)) index) (<= index (pos (at to 1)))))))))
(defun sg-close ((s node) (seg node)) node
  (sg-postits s seg)
  (if (not (ci-ok s)) (ci-nil)
    (sg-finalize s seg
      (lambda ((dst node) (note node) (delta i64)) bool
        (cond ((= (get note 5) "arm64-constant") (ac-shrink s dst note delta))
              ((= (get note 5) "arm64-test-bit") (tb64-shrink s dst note delta))
              (else
               (let ((args (add (add (two "args" dst note) (at note 2)) (iv-num delta))))
                 (dl-truth (dl-primary (ce-call s (missing) (at note 5) args)))))))
      (lambda ((dst node) (fn node) (position node)) unit
        (cond ((= (tag fn) "arm64-label-fixup") (s64-label-fixup s dst fn position))
              ((ci-has " arm64-test-bit arm64-test-bit-short " (tag fn)) (tb64-patch s dst fn position))
              ((ci-has " arm64-constant arm64-constant-short " (tag fn)) (ac-patch s dst fn position))
              ((or (= (tag fn) "ir2-fixup") (= (tag fn) "ir2-label-address")) (fx-patch s dst fn position))
              ((= (tag fn) "arm64-fun-header") (ae-patch s dst fn position))
              (else (ce-call s (missing) fn (two "args" dst position)) (progn0)))))))
(defun sg-call ((s node) (op str) (args node) (seg node) (y node) (z node)) node
  (let ((n (size args)))
    (cond ((and (= op "find-alignment") (= n 1) (dl-number? seg))
           (iv-num (dt-min 5 (cn-trailing-zeros (cn-low-word seg)))))
          ((not (as-segment? seg)) (ci-type-error s op))
          ((and (= op "finalize-segment") (= n 1)) (sg-close s seg))
          ((and (= op "compact-segment-buffer") (= n 1)) (sg-compact s seg))
          ((and (= op "segment-contents-as-vector") (= n 1))
           (if (= (get seg 13) (get seg 14)) (at seg 1) (ci-error s "error" "uncompacted segment")))
          ((and (= op "write-segment-contents") (= n 2))
           (let ((v (at seg 1)))
             (sf-call s "write-sequence" (two "args" v y) v y)
             (if (ci-ok s) (at (at v 0) 0) (ci-nil))))
          ((and (= op "emit-chooser") (= n 5) (bn-count? y (- (ca-size-limit) 1)) (bn-count? z 5)
                (cf-type s (at args 3) (node "function")) (cf-type s (at args 4) (node "function")))
           (sg-chooser s seg args))
          ((and (= op "any-alignment-between-p") (= n 3) (> (size y) 1) (> (size z) 1)
                (integer? (get y 1)) (integer? (get z 1))) (dl-bool (sg-between? s seg y z)))
          ((and (= op "%emit-postit") (= n 2)) (set-at! seg 15 (dl-pair y (at seg 15))) (node "values"))
          ((and (= op "%emit-filler") (= n 2) (bn-count? y (- (ca-size-limit) 1)))
           (sg-filler s seg (pos y)) (node "values"))
          (else (ci-bad s op)))))
