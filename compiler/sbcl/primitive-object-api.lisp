; SBCL 2.6.11 src/compiler/generic/{vm-macs,vm-ir2tran}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun pv-def ((s node) (kind str) (name node) (offset node) (lowtag node)) node
  (cond ((not (and (or (dl-kind name "symbolp") (sx-setter? name))
                   (bn-count? offset 2097151) (bn-count? lowtag 15)))
         (ci-type-error s "primitive slot specification"))
        (else
         (let* ((old (vg-info-for s name)) (info (if (fi-valid? old) old (tn-record "sb-c::fun-info" 25)))
                (key (cat "%slot-converter:" (sx-name name))) (hook (two "slot-converter" (node kind) name)))
           (unless (fi-valid? old) (set-at! info 1 (iv-num 0)))
           (push! hook offset) (push! hook lowtag)
           (set-at! info 6 (one "builtin" (node key)))
           (ci-put (at s 18) key hook)
           (unless (fi-valid? old) (gd-write s (gd-name s name) (iv-num 2) info) (progn0))
           (if (= kind "casser") (at info 6) name)))))
(defun pv-bind ((s node) (impl bool)) unit
  (each (ci-get (at s 21) "primitive-accessors") (lambda ((row node)) unit
    (when (and (ci-ok s) (= impl (= (get row 1) "sb-impl::cas-symbol-%info")))
      (pv-def s (get row 0) (pv-name s (at row 1)) (at row 2) (at row 3)) (progn0)))))
(defun pv-install ((s node)) unit
  (let ((objects (s64-objects)))
    (ci-put (at s 21) "primitive-objects" objects)
    (ci-put (at s 21) "primitive-accessors" (pv-accessors objects))
    (pv-constants s objects)
    (each (s64-vector-vops) (lambda ((row node)) unit (when (ci-ok s) (is64-template s row "vector-generator"))))
    (each (s64-raw-slots) (lambda ((row node)) unit (is64-template s row "raw-slot-generator")))
    (xm-private s "sb-c" "primitive-slot"
      "def-reffer def-setter def-casser ir2-convert-reffer ir2-convert-setter ir2-convert-setfer ir2-convert-casser")
    (pv-bind s false)
    (when (found (ci-package s "sb-impl")) (pv-bind s true))))
(defun pv-convert ((s node) (call node) (block node) (hook node)) node
  (if (not (and (ir-kind? call "sb-c::combination") (ve-block? block))) (ci-type-error s "slot IR2 conversion")
    (let ((template (vp-ref s "template-or-lose" (is64-symbol s (vi-slot-name (get hook 0))))))
      (if (ci-ok s) (vi-slot s call block template hook) (ci-nil)))))
(defun pv-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= n 3) (begins op "def-"))
         (pv-def s (if (and (= op "def-setter") (sx-setter? x)) "setfer" (slice op 4 (bytes op))) x y z))
        ((and (= n 5) (begins op "ir2-convert-") (bn-count? (at args 3) 2097151) (bn-count? (at args 4) 15))
         (pv-convert s x y (add (add (two "slot-converter" (node (slice op 12 (bytes op))) z) (at args 3)) (at args 4))))
        (else (ci-bad s op))))
