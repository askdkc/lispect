; SBCL bit-bash.lisp and array.lisp. Select the word path only for a
; simple native bit vector. Views and user predicates retain their normal
; CL sequence semantics.
(defun bb-vector? ((v node)) bool
  (and (= (tag v) "bits") (= (sb-kind-raw v) 141)))
(defun bb-bit? ((v node)) bool (or (= (tag v) "0") (= (tag v) "1")))
(defun bb-search? ((op str) (args node) (v node)) bool
  (and (or (= op "position") (= op "find")) (bb-vector? v)
       (ci-null (ci-opt args 2 "key" (ci-nil)))
       (not (found (ci-opt args 2 "test" (missing))))
       (not (found (ci-opt args 2 "test-not" (missing))))))
(defun bb-edit ((s node) (op str) (args node) (v node) (bit node)) node
  (let* ((opts (dx-tail args 2)) (start (cq-limit s opts "start" 0 (size v)))
         (end (cq-limit s opts "end" (size v) (size v))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((> start end) (ci-bad s op))
          ((= op "fill") (bb-fill v start end (pos bit)))
          ((not (bb-bit? bit)) (ci-nil))
          (else (let* ((back (dl-truth (ci-opt opts 0 "from-end" (ci-nil))))
                       (index (bb-position (pos bit) v back start end)))
                  (if (and (= op "find") (not (ci-null index))) bit index))))))
(defun bb-replace ((s node) (args node) (dst node) (src node)) node
  (let* ((opts (dx-tail args 2)) (to (cq-limit s opts "start1" 0 (size dst)))
         (end1 (cq-limit s opts "end1" (size dst) (size dst)))
         (from (cq-limit s opts "start2" 0 (size src)))
         (end2 (cq-limit s opts "end2" (size src) (size src))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (> to end1) (> from end2)) (ci-type-error s "sequence bounds"))
          (else (bb-copy src from dst to (dt-min (- end1 to) (- end2 from)))))))
