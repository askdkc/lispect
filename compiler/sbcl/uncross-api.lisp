; SBCL src/code/uncross.lisp and cross-misc.lisp. See COPYING and CREDITS.
; The cold host builds XC-STRICT-CL later. Do not cache package identity
; before its shadowing imports have run.
(defun ux-install ((s node)) unit
  (pe-functions s "sb-int" "uncross" "cross uncross")
  (pe-functions s "sb-xc" "uncross" "symbol-package package-name gensym")
  (ci-put (at s 18) "sb-impl::package-%name" (one "uncross" (node "package-name"))) (progn0))
(defun ux-symbol ((s node) (x node) (mode str)) node
  (let* ((strict (ci-package s "xc-strict-cl")) (common (ci-package s "common-lisp"))
         (host (if (found strict) strict common)) (xc (ci-package s "sb-xc"))
         (text (cs-spelling x)) (strict-sym (cs-intern host text false))
         (cross-sym (cs-intern xc text false)) (standard (cs-intern common text false))
         (shared (ux-cl-symbol? x strict-sym cross-sym standard)))
    (cond ((= mode "symbol-package")
           (if shared host (cf-call s (missing) "symbol-package" (one "args" x))))
          ((not shared) x)
          ((= mode "cross") (if (found cross-sym) cross-sym x))
          (else strict-sym))))
(defun ux-call ((s node) (op str) (args node) (x node)) node
  (let ((n (size args)))
    (cond ((= op "gensym")
           (if (> n 1) (ci-bad s op) (cf-make-symbol s (if (= n 0) (dl-text "G") x))))
          ((/= n 1) (ci-bad s op))
          ((= op "package-name")
           (if (and (= (tag x) "pkg") (= (ux-package-name (get x 0)) "common-lisp"))
             (dl-text "COMMON-LISP") (cf-package-name-value s args x)))
          ((= op "symbol-package")
           (if (dl-kind x "symbolp") (ux-symbol s x op) (ci-wrong s op x "symbol")))
          ((= op "cross") (if (dl-kind x "symbolp") (ux-symbol s x op) x))
          (else (ux-tree s x (lambda ((sym node)) node (ux-symbol s sym "uncross")))))))
