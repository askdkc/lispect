; SBCL cross-host condition classes use the Lispect class and slot tables.
(defun xc-condition-parent ((s node) (name str)) node
  (if (ci-has " condition simple-condition style-warning simple-warning simple-error warning " name)
    (ci-cl-symbol s name) (ci-intern (ci-package s "sb-int") name)))
(defun xc-condition-slot ((s node) (spec node)) node
  (let* ((key (get spec 0)) (reader (get spec 1))
         (pkg (ci-package s (if (= reader "compiler-macro-keyword-argument") "sb-kernel" "sb-int")))
         (slot (ci-intern (ci-package s "sb-kernel") key))
         (read-option (ci-two (ci-keyword s "reader") (ci-export-name pkg reader))))
    (dl-pair slot (dl-pair (ci-keyword s "initarg") (dl-pair (ci-keyword s key) read-option)))))
(defun xc-condition-register ((s node) (spec node)) unit
  (let* ((name (get spec 0)) (pkg (if (= name "inlining-dependency-failure") "sb-c" "sb-int"))
         (sym (ci-export-name (ci-package s pkg) name)) (supers (at spec 1))
         (parents (fold (i 0 (size supers)) (xs (node "supers"))
                    (add xs (xc-condition-parent s (get supers i)))))
         (slots (fold (i 2 (size spec)) (xs (node "slots")) (add xs (xc-condition-slot s (at spec i))))))
    (cg-class s (missing) sym (ci-two (dl-suffix parents 0) (dl-suffix slots 0)) true)
    (progn0)))
(defun xc-condition-install ((s node)) unit
  (each (at (xc-condition-specs) 0) (lambda ((spec node)) unit (xc-condition-register s spec)))
  (pe-functions s "sb-int" "style-warn" "style-warn"))
(defun xc-condition-args ((s node) (key str) (args node)) node
  (let ((refs (xc-default-references (lambda ((name str)) node (ci-keyword s name)) key)))
    (if (or (not (found refs)) (found (ci-opt args 1 "references" (missing)))) args
      (add (add (copy args) (ci-keyword s "references")) refs))))
(defun xc-style-warn ((s node) (args node)) node
  (if (= (size args) 0) (ci-bad s "style-warn")
    (let ((values0 (if (cf-string-object? (at args 0))
                     (let ((xs (copy args))) (set-at! xs 0 (cf-string-text s (at args 0))) xs)
                     args)))
      (cs-warn s (xc-warning-args values0 (ci-intern (ci-package s "sb-int") "simple-style-warning")
                   (ci-keyword s "format-control") (ci-keyword s "format-arguments"))))))
