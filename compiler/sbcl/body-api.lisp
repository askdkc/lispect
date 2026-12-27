; Earliest cross-host declarations. Preserve the lexical scope of all
; executable forms and route parsing diagnostics through Lisp conditions.
(defun pb-install ((s node)) unit
  (pe-functions s "sb-int" "parse-body" "parse-body")
  (pe-macros s "sb-int" "bang-type" "def!type")
  (pe-macros s "sb-xc" "bang-type" "deftype")
  (sv-special s (ci-intern (ci-package s "sb-kernel") "*delayed-def!types*") (ci-nil))
  (ci-export-name (ci-package s "sb-int") "sfunction")
  (ci-put (at s 21) "deftype:sb-int::sfunction" (one "builtin" (node "sb-impl::%sfunction")))
  (cf-register s "sfunction" "sb-impl::%sfunction"))
(defun pb-body ((s node) (body node) (docs bool) (silent bool)) node
  (pb-parse s body docs silent (lambda ((kind str) (form node)) unit
    (if (= kind "duplicate")
      (cs-warn s (two "args" (dl-text "Duplicate doc string ~S") form))
      (xc-style-warn s (one "args" (dl-text "DECLAIM where DECLARE was probably intended"))))
    (progn0))))
(defun pb-code ((s node) (body node)) node
  (if (or (= (tag (ci-car body)) "text") (ci-has " declare declaim " (ci-key (ci-car (ci-car body)))))
    (at (pb-body s body true false) 0) body))
(defun pb-declarations ((s node) (body node)) node
  (if (or (= (tag (ci-car body)) "text") (= (ci-key (ci-car (ci-car body))) "declare"))
    (at (pb-parse s body true true (lambda ((kind str) (form node)) unit (progn0))) 1)
    (ci-nil)))
(defun bt-expand ((s node) (op str) (form node)) node
  (let* ((name (ci-first form 1)) (args (ci-cdr form))
         (cl (lambda ((key str)) node (ci-cl-symbol s key)))
         (delay (ci-intern (ci-package s "sb-kernel") "*delayed-def!types*")))
    (cond ((or (not (ci-pair args)) (/= (tag name) "sym")) (ci-bad s op))
          ((= op "deftype") (dl-pair (funcall cl "deftype") args))
          ((ci-has " common-lisp xc-strict-cl " (get name 2)) (ci-error s "error" "DEF!TYPE of a CL symbol"))
          (else
            (bt-form cl (ci-intern (ci-package s "sb-xc") "deftype") delay args
              (ss-feature? (ci-pack s (ci-var s "*features*")) "sb-xc-host")
              (found (ci-var s (ci-key delay))))))))
(defun bt-sfunction ((s node) (args node) (x node) (y node)) node
  (if (or (= (size args) 0) (> (size args) 2)) (ci-bad s "sfunction")
    (let ((type (bt-values-type s (lambda ((key str)) node (ci-cl-symbol s key)) y)))
      (dl-pair (ci-cl-symbol s "function") (ci-two x type)))))
