; SBCL 2.6.11 src/compiler/generic/{vm-macs,objdef,late-objdef}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun pv-object ((table node) (name str)) node
  (fold (i 0 (size table)) (obj (missing))
    (if (= (get (at table i) 0) name) (at table i) obj)))
(defun pv-option ((slot node) (key str)) node
  (fold (i 0 (/ (- (size slot) 3) 2)) (v (missing))
    (if (= (get slot (+ 3 (* i 2))) key) (at slot (+ 4 (* i 2))) v)))
(defun pv-offset-name ((obj node) (slot node)) str
  (cat (cat3 (get obj 0) "-" (get slot 0))
       (if (found (pv-option slot ":rest-p")) "-offset" "-slot")))
(defun pv-accessors ((objects node)) node
  (let ((out (node "hooks")))
    (each objects (lambda ((obj node)) unit
      (each (at obj 6) (lambda ((slot node)) unit
        (each (read-all ":ref-trans :set-trans :cas-trans") (lambda ((key node)) unit
          (let ((fn (pv-option slot (tag key))))
            (when (found fn)
              (let ((kind (cond ((= (tag key) ":ref-trans") "reffer") ((= (tag key) ":cas-trans") "casser")
                                ((= (tag fn) "(") "setfer") (else "setter"))))
                (push! out (add (add (two "hook" (node kind) fn) (at slot 1)) (at obj 2))))))))))))
    out))
(defun pv-accessor-symbol ((s node) (name str)) node
  (cond ((ci-has " car cdr symbol-name " name) (ci-cl-symbol s name))
        ((= name "sb-c::vector-length") (ci-intern (ci-package s "sb-c") "vector-length"))
        ((= name "sb-impl::cas-symbol-%info") (ci-intern (ci-package s "sb-impl") "cas-symbol-%info"))
        ((ci-has " %closure-callee %code-boxed-size %code-fixups %simple-fun-self %symbol-fdefn %weak-pointer-value cas-symbol-fdefn " name)
         (ci-intern (ci-package s "sb-vm") name))
        (else (ci-intern (ci-package s "sb-kernel") name))))
(defun pv-name ((s node) (name node)) node
  (if (= (tag name) "(")
    (ci-two (ci-cl-symbol s "setf") (pv-accessor-symbol s (get name 1)))
    (pv-accessor-symbol s (tag name))))
(defun pv-constants ((s node) (objects node)) unit
  (let ((vm (ci-package s "sb-vm")))
    (each objects (lambda ((obj node)) unit
      (unless (dl-truth (at obj 5)) (sv-define s vm (get obj 7) (at obj 1)))
      (each (at obj 6) (lambda ((slot node)) unit
        (sv-define s vm (pv-offset-name obj slot) (at slot 1))))))))
