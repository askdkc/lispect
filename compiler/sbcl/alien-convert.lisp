; SBCL 2.6.11 src/compiler/aliencomp.lisp, %ALIEN-FUNCALL.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun ax-hook ((s node) (name str)) node
  (let ((key (cat "%alien-funcall:" name)))
    (ci-put (at s 18) key (one "alien-ir2" (node name)))
    (one "builtin" (node key))))
(defun ax-install ((s node)) unit
  (let* ((sym (ci-export-name (ci-package s "sb-c") "%alien-funcall"))
         (old (vg-info-for s sym)) (info (if (fi-valid? old) old (tn-record "sb-c::fun-info" 25))))
    (unless (fi-valid? old) (set-at! info 1 (iv-num 0)))
    (set-at! info 5 (ax-hook s "ltn-annotate"))
    (set-at! info 6 (ax-hook s "ir2-convert"))
    (unless (fi-valid? old) (gd-write s sym (iv-num 2) info) (progn0))))
(defun ax-named ((v node)) node
  (let ((fn (ir-ref-value (at v 3)))) (if (= (tag fn) "text") fn (missing))))
(defun ax-annotate ((s node) (call node)) node
  (let* ((args (at call 10)) (fn (ci-car args)) (p (dl-box (ci-cdr (ci-cdr args)))))
    (if (not (and (ir-lvar? fn) (ir-lvar? (ci-first args 1)))) (ci-bad s "%ALIEN-FUNCALL")
      (progn
        (set-at! call 13 (ci-keyword s "funny")) (lb-clear-tail call)
        (unless (found (ax-named fn)) (lt-ordinary s fn true) (progn0))
        (while (and (ci-more p) (ci-budget s)) (lt-ordinary s (ci-pop p) true) (progn0))
        (node "values")))))
(defun ax-source ((s node) (call node) (block node) (v node)) node
  (if (and (ir-lvar? v) (ir-kind? (at v 6) "sb-c::ir2-lvar"))
    (it-lvar-tn s call block v (at v 6)) (ci-type-error s "alien argument LVAR")))
(defun ax-stack? ((tn node)) bool
  (ci-has " signed-stack unsigned-stack sap-stack single-stack double-stack " (mv-sc tn)))
(defun ax-move ((s node) (call node) (block node) (v node) (nsp node) (to node)) unit
  (let ((src (ax-source s call block v)))
    (when (ci-ok s)
      (if (ax-stack? to)
        (let* ((kind (mv-sc to)) (reg (cat (slice kind 0 (- (bytes kind) 6)) "-reg"))
               (tmp (gt-representation s (at to 3) (cc64-sc s reg) (ci-yes))))
          (set-at! to 2 (ci-keyword s "arg-pass"))
          (it-move s call block src tmp)
          (cc64-emit s call block "move-alien-arg" (two "args" tmp nsp) (one "args" to) (ci-nil)))
        (progn (it-move s call block src to) (progn0))))))
(defun ax-pass ((s node) (call node) (block node) (v node) (nsp node) (entry node) (inputs node)) unit
  (let ((tns (ci-pack s (ax-extract s entry))))
    (each tns (lambda ((tn node)) unit
      (when (ax-stack? tn) (set-at! tn 2 (ci-keyword s "arg-pass")))
      (push! inputs tn)))
    (cond ((tn-valid? entry) (ax-move s call block v nsp entry))
          ((or (ir-kind? entry "sb-c::arg-tn-loader") (= (tag entry) "alien-mover"))
           (let ((fn (if (= (tag entry) "alien-mover") entry (at entry 2))))
             (ce-call s (missing) fn (add (add (two "args" v call) block) nsp)) (progn0)))
          (else (ci-type-error s "alien argument location") (progn0)))))
(defun ax-emit-call ((s node) (call node) (block node) (fn node) (args node) (ty node) (layout node)) node
  (let* ((nsp (at layout 0)) (bytes0 (at layout 1)) (locations (ci-pack s (at layout 2)))
         (outputs (ci-pack s (pe-ensure-list (at layout 3)))) (args0 (dl-box args))
         (sret (if (dl-truth (at layout 4)) (ax-source s call block (ci-pop args0)) (ci-nil)))
         (name (ax-named fn)) (inputs (node "args")))
    (when (ci-ok s)
      (av-emit s call block "alloc-number-stack-space" (node "args") (one "args" nsp) (ci-one bytes0))
      (unless (found name) (push! inputs (ax-source s call block fn)))
      (each locations (lambda ((entry node)) unit
        (when (ci-ok s) (ax-pass s call block (ci-pop args0) nsp entry inputs))))
      (when (and (ci-ok s) (tn-valid? sret))
        (cc64-emit s call block "set-struct-return-pointer" (one "args" sret) (node "args") (ci-nil)))
      (when (ci-ok s)
        (av-emit s call block (if (found name) "call-out-named" "call-out") inputs outputs
                 (if (found name) (ci-two name (at ty 6)) (ci-nil)))
        (av-emit s call block "dealloc-number-stack-space" (node "args") (node "args") (ci-one bytes0))
        (progn0)))
    (if (ci-ok s) (it-result s call block (dl-suffix outputs 0) (at call 8)) (ci-nil))))
(defun ax-convert ((s node) (call node) (block node)) node
  (let* ((all (at call 10)) (v (ci-first all 1)) (args (ci-cdr (ci-cdr all)))
         (ty (if (ir-lvar? v) (ir-ref-value (at v 3)) (missing))))
    (if (not (and (found ty) (ir-kind? ty "sb-alien-internals::alien-fun-type")))
      (ci-type-error s "constant alien function type required")
      (let ((layout (cc64-call-out s ty)))
        (cond ((not (ci-ok s)) (ci-nil))
              ((/= (size (ci-pack s args)) (+ (size (ci-pack s (at layout 2))) (if (dl-truth (at layout 4)) 1 0)))
               (ci-bad s "alien argument count"))
              (else (ax-emit-call s call block (ci-car all) args ty layout)))))))
