; SBCL 2.6.11 src/compiler/meta-vmdef.lisp. CMUCL public domain.
; See COPYING and CREDITS. Operand lifetimes use a phase and subphase.
(defun ve-time ((s node) (spec node)) node
  (let* ((k (ci-kw (sd-first spec)))
         (phase (cond ((= k "load") 0) ((= k "argument") 1) ((= k "eval") 2)
                      ((= k "result") 3) ((= k "save") 4) (else -1)))
         (sub (if (ci-pair spec) (ci-first spec 1) (iv-num 0))))
    (if (or (< phase 0) (not (dl-number? sub)) (dl-neg? (tag sub))
            (and (ci-pair spec) (not (ci-null (ci-cdr (ci-cdr spec))))))
      (ci-bad s "invalid VOP time specifier")
      (dl-add (iv-num (shl phase 16)) sub))))
(defun ve-operand? ((op node)) bool
  (and (= (tag op) "struct") (= (size op) 13) (= (get op 0) "sb-c::operand-parse")))
(defun ve-target-index ((s node) (ops node) (name node) (args i64) (results i64)) node
  (let* ((end (+ args results))
         (found-at (fold (i args (size ops)) (num (missing))
                     (let ((op (at ops i)))
                       (if (and (not (found num)) (ve-operand? op) (se-eq (at op 1) name)
                                (ci-has " result temporary " (ci-kw (at op 2))))
                         (iv-num (if (< i end) i (+ end 1 (* 2 (- i end))))) num)))))
    (if (found found-at) found-at (ci-bad s "unknown VOP target"))))
; Stable order at equal times is reads before writes, preserving the
; original operand order when both references have the same direction.
(defun ve-before? ((event node) (other node)) bool
  (let ((cmp (dl-cmp (at event 0) (at other 0))))
    (or (< cmp 0) (and (= cmp 0) (= (tag event) "read") (= (tag other) "write")))))
(defun ve-event ((s node) (events node) (time node) (write bool)) unit
  (if (or (not (dl-number? time)) (>= (size events) 256))
    (progn (ci-bad s "invalid VOP lifetime or reference count") (progn0))
    (let* ((pos0 (iv-num (size events))) (item (two (if write "write" "read") time pos0))
           (cursor (iv-num (size events))))
      (push! events item)
      (while (and (> (pos cursor) 0) (ve-before? item (at events (- (pos cursor) 1))))
        (set-at! events (pos cursor) (at events (- (pos cursor) 1)))
        (move cursor (- (pos cursor) 1)))
      (set-at! events (pos cursor) item))))
(defun ve-ordering ((s node) (ops node) (args i64) (results i64)) node
  (let ((events (node "events")) (targets (node "targets")))
    (each ops (lambda ((op node)) unit
      (when (ci-ok s)
        (if (not (ve-operand? op)) (progn (ci-type-error s "operand-parse") (progn0))
          (let ((kind (ci-kw (at op 2))) (target (at op 3)))
            (unless (ci-null target)
              (if (ci-has " argument temporary " kind)
                (let ((id (ve-target-index s ops target args results)))
                  (when (ci-ok s) (push! targets (iv-num (+ (shl (size events) 8) (pos id))))))
                (progn (ci-bad s "invalid VOP target source") (progn0))))
            (cond ((ci-has " argument more-argument " kind) (ve-event s events (at op 6) false))
                  ((ci-has " result more-result " kind) (ve-event s events (at op 5) true))
                  ((= kind "temporary") (ve-event s events (at op 6) false) (ve-event s events (at op 5) true))
                  (else (ci-bad s "unknown VOP operand kind") (progn0))))))))
    (two "ordering" (fold (i 0 (size events)) (refs (node "order")) (add refs (at (at events i) 1))) targets)))
