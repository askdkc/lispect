; Assembly records and section order in src/compiler/{assem,codegen,vop}.lisp.
(defun at-install ((s node)) unit
  (vp-record s "assembly" "assembly-"
    "segment bytes text-length fun-table elsewhere-label fixup-notes eh-locs alloc-sites" " bytes text-length fun-table ")
  (vp-record s "entry-info" "entry-info-" "closure-tn offset name arguments form/doc type xref" " offset name ")
  (xm-private s "sb-c" "assembly-output" "make-entry-info")
  (pe-functions s "sb-assem" "assembly-output" "assemble-sections get-allocation-points"))
(defun at-entry ((s node)) node
  (let ((obj (tn-record "sb-c::entry-info" 7)))
    (set-at! obj 3 (dl-text "<not computed>")) (set-at! obj 4 (ci-keyword s "unknown"))
    (set-at! obj 6 (ci-cl-symbol s "function")) obj))
(defun at-points ((s node) (labels node)) node
  (let ((out (node "positions")))
    (each (ci-pack s labels) (lambda ((label node)) unit
      (if (and (am-label? label) (integer? (get label 2)))
        (push! out (at label 2)) (progn (ci-error s "error" "unresolved assembly label") (progn0)))))
    (dl-suffix out 0)))
(defun at-allocations ((s node) (stream node)) node
  (let ((points (at-points s (at stream 10))))
    (if (ci-null points) points (cf-call s (missing) "sb-c::pack-code-fixup-locs" (one "args" points)))))
(defun at-combine ((s node) (stream node) (count i64) (end node)) node
  (let* ((pkg (ci-package s "sb-assem")) (align (ci-intern pkg ".align"))
         (skip (ci-intern pkg ".skip")) (tail (at stream 3)))
    (am-emit s tail (ci-nil) end)
    (am-emit s tail (ci-nil) (ci-two align (iv-num 2)))
    (am-emit s tail (ci-nil) (ci-two skip (iv-num (at-length count))))
    (am-emit s tail (ci-nil) (ci-two align (iv-num 4)))
    (am-append s (am-append s (at stream 1) (at stream 2)) tail)))
(defun at-assemble ((s node) (stream node) (entries node) (seg node)) node
  (let ((items (ci-pack s entries)) (end (as-label (ci-nil))) (offsets (node "offsets")))
    (cond ((or (not (as-segment? seg)) (> (size items) 2047)) (ci-type-error s "assemble-sections"))
          (else
            (let ((section (at-combine s stream (size items) end)))
              (when (ci-ok s) (am-assemble s seg section) (progn0)))
            (each items (lambda ((entry node)) unit
              (when (ci-ok s)
                (if (and (= (tag entry) "struct") (= (get entry 0) "sb-c::entry-info")
                         (am-label? (at entry 2)))
                  (push! offsets (at (at entry 2) 2)) (progn (ci-type-error s "entry offset") (progn0))))))
            (if (not (ci-ok s)) (ci-nil)
              (let* ((length0 (at end 2)) (table (at-finish s seg length0 offsets))
                     (labels (at-points s (at stream 11)))
                     (eh (if (ci-null labels) labels (cq-sort s (missing) (two "args" labels (ci-cl-symbol s "<"))))))
                (if (ci-ok s) (at-component seg length0 table (at stream 6) eh (at-allocations s stream)) (ci-nil))))))))
(defun at-call ((s node) (op str) (n i64) (x node) (y node) (z node)) node
  (cond ((= op "make-entry-info") (if (= n 0) (at-entry s) (ci-bad s op)))
        ((not (and (= (tag x) "struct") (= (size x) 14) (= (get x 0) "sb-assem::asmstream"))) (ci-type-error s op))
        ((and (= op "get-allocation-points") (= n 1)) (at-allocations s x))
        ((and (= op "assemble-sections") (= n 3)) (at-assemble s x y z))
        (else (ci-bad s op))))
