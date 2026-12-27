; SBCL src/compiler/debug-dump.lisp and src/code/debug-info.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun dd-install ((s node)) unit
  (vp-record s "restart-location" "restart-location-" "label tn" " ")
  (vp-record s "debug-info" "debug-info-" "name source" " name source ")
  (ir-class s "compiled-debug-info" "compiled-debug-info-" "sb-c::debug-info" "eh-locs package fun-map contexts rest" " ")
  (vp-record s "debug-fun" "debug-fun-" "" " ")
  (ir-class s "compiled-debug-fun" "compiled-debug-fun-" "sb-c::debug-fun"
    "name kind vars blocks tlf-number arguments returns closure-save bsp-save start-pc elsewhere-pc" " ")
  (xm-private s "sb-c" "debug-dump" "make-restart-location encode-restart-location decode-restart-location
    entry-info-type/xref smallest-element-type coerce-to-smallest-eltype compact-vector tn-sc+offset
    dfun-from-fun compute-minimal-vars compute-debug-returns compute-packed-debug-funs debug-info-for-component
    !make-compiled-debug-info")
  (xm-private s "lispect-sb" "debug-dump" "dump-toplevel-group"))
(defun dd-compact ((s node) (items node) (compact bool)) node
  (if (and compact (= (size items) 1)
           (or (not (cf-array? (at items 0))) (cf-string-object? (at items 0))
               (/= (size (cq-shape (at items 0))) 1))) (at items 0)
    (ca-convert s (dd-smallest items) items)))
(defun dd-returns ((s node) (f node)) node
  (let* ((ret (at (at f 27) 6)) (items (node "items")))
    (each (ci-pack s (at ret 5)) (lambda ((tn node)) unit (push! items (dd-location s tn))))
    (dd-compact s items false)))
(defun dd-object ((name node) (eh node) (pkg node) (map0 node) (contexts node) (headers node)) node
  (let ((v (tn-record "sb-c::compiled-debug-info" 7)))
    (set-at! v 1 name) (set-at! v 3 eh) (set-at! v 4 pkg) (set-at! v 5 map0)
    (set-at! v 6 contexts) (set-at! v 7 headers) v))
(defun dd-component ((s node) (c node) (assembly node)) node
  (let* ((entries (ci-pack s (at (at c 13) 12))) (ordered (dd-ordered s (ci-pack s (at c 6))))
         (contexts (node "contexts")) (pairs (node "pairs")) (name (dl-box (ci-nil))))
    (each ordered (lambda ((pair node)) unit
      (when (ci-ok s)
        (let* ((f (ci-cdr pair)) (entry (at f 7)))
          (when (and (ci-null (at name 0)) (ir-kind? entry "sb-c::entry-info")) (set-at! name 0 (at entry 3)))
          (push! pairs (dl-pair (ci-car pair) (dd-minimal s f)))))))
    (let* ((stream (dd-map s pairs (at name 0) contexts (lambda ((v node)) node (cf-sequence s v))))
           (eh (if (ci-null (at assembly 7)) (ci-nil)
                 (ca-convert s "(unsigned-byte 32)" (ci-pack s (at assembly 7))))))
      (if (ci-ok s)
        (dd-object (at name 0) eh (ci-var s "*package*") (ca-convert s "(unsigned-byte 8)" stream)
                   (dd-compact s contexts true) (dd-headers entries)) (ci-nil)))))
(defun dd-call ((s node) (op str) (args node) (n i64) (x node) (y node)) node
  (cond ((and (= op "make-restart-location") (<= n 2))
         (add (two "struct" (node "sb-c::restart-location") x) y))
        ((and (= op "encode-restart-location") (= n 2) (sx-fixnum? x)) (dd-restart s x y))
        ((and (= op "decode-restart-location") (= n 1) (sx-fixnum? x)) (dd-decode (pos x)))
        ((and (= op "entry-info-type/xref") (= n 1) (ir-kind? x "sb-c::entry-info")) (dd-type-xref x))
        ((and (= op "smallest-element-type") (= n 2) (dl-number? x))
         (ci-two (ci-cl-symbol s (if (dl-truth y) "signed-byte" "unsigned-byte")) (iv-num (dd-width x (dl-truth y)))))
        ((and (= n 1) (ci-has " compact-vector coerce-to-smallest-eltype " op))
         (dd-compact s (cf-sequence s x) (= op "compact-vector")))
        ((and (= op "tn-sc+offset") (= n 1) (tn-valid? x)) (dd-location s x))
        ((and (= op "dfun-from-fun") (= n 1) (ir-kind? x "sb-c::clambda")) (dd-dfun s x))
        ((and (= op "compute-minimal-vars") (= n 1) (ir-kind? x "sb-c::clambda"))
         (ca-convert s "(unsigned-byte 8)" (dd-minimal-vars s x)))
        ((and (= op "compute-debug-returns") (= n 1) (ir-kind? x "sb-c::clambda")) (dd-returns s x))
        ((and (= op "compute-packed-debug-funs") (= n 1))
         (let ((bytes0 (dd-map s (ci-pack s x) (ir-special s "sb-c::*debug-component-name*") (node "contexts")
                           (lambda ((v node)) node (cf-sequence s v)))))
           (ca-convert s "(unsigned-byte 8)" bytes0)))
        ((and (= op "!make-compiled-debug-info") (= n 6)) (dd-object x y (at args 2) (at args 3) (at args 4) (at args 5)))
        ((and (= n 2) (ir-component? x) (ir-kind? (at x 13) "sb-c::ir2-component") (ir-kind? y "sb-c::assembly"))
         (cond ((= op "debug-info-for-component") (dd-component s x y))
               ((= op "dump-toplevel-group") (fd-toplevel-group s x y))
               (else (ci-bad s op))))
        (else (ci-type-error s op))))
