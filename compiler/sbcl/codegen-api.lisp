; Compiler entry for an allocated IR2 block. Keep *CURRENT-VOP* and the
; assembly destination dynamically scoped across all generator calls.
(defun ig-install ((s node)) unit
  (xm-private s "sb-c" "ir2-generate" "component-header-length component-n-jump-table-entries
     asm-routines-boxed-header-nwords")
  (xm-private s "lispect-sb" "ir2-generate" "generate-ir2-block")
  (xm-private s "lispect-sb" "runtime-routines" "assemble-runtime-routine dump-runtime-routines load-cold-routines"))
(defun ig-generate ((s node) (block node)) node
  (let* ((saved (at s 4)) (stream (am-stream s)) (section (at stream 2))
         (scope (ci-env saved "sb-assem::*asmstream*" stream))
         (dest (ci-env scope "sb-assem::*current-destination*" section)))
    (set-at! s 4 (ci-env dest "sb-assem::*current-vop*" (ci-nil)))
    (when (and (ve-block? block) (am-label? (at block 17)))
      (am-emit s section (ci-nil) (at block 17)) (progn0))
    (ig-block s block (lambda ((gen node) (vop node)) unit
      (ci-store s (missing) "sb-assem::*current-vop*" vop)
      (ce-call s (missing) gen (one "args" vop)) (progn0)))
    (let ((seg (if (ci-ok s) (am-assemble s (as-segment 0) section) (ci-nil))))
      (set-at! s 4 saved)
      (if (ci-ok s) (at seg 1) (ci-nil)))))
(defun ig-call ((s node) (op str) (n i64) (x node)) node
  (cond ((= op "generate-ir2-block") (if (= n 1) (ig-generate s x) (ci-bad s op)))
        ((and (= op "asm-routines-boxed-header-nwords") (= n 0)) (iv-num (ig-boxed-words 4)))
        ((and (= op "component-header-length") (= n 0))
         (if (not (found (ci-var s "sb-c::*component-being-compiled*"))) (iv-num (ig-header-bytes 4))
           (let ((component (ve-current s)))
             (if (ci-ok s) (iv-num (ig-header-bytes (pos (sh-count (at component 11))))) (ci-nil)))))
        ((and (= op "component-n-jump-table-entries") (<= n 1))
         (let ((c (cond ((= n 0) (ve-current s))
                        ((and (= (tag x) "struct") (= (get x 0) "sb-c::ir2-component")) x)
                        (else (vp-access s "component-info" x)))))
           (if (and (ci-ok s) (> (size c) 16)) (at c 16) (ci-type-error s op))))
        (else (ci-bad s op))))
