; SBCL 2.6.11 src/code/cross-condition.lisp. See COPYING and CREDITS.
; Each entry specifies a class, its direct superclasses, and optional
; (initarg reader) pairs. In the cross host both FORMAT warnings are
; full warnings. TYPE-STYLE-WARNING inherits the two independent branches.
(defun xc-condition-specs () node
  (read-all "((simple-style-warning (simple-condition style-warning))
              (format-too-few-args-warning (simple-warning))
              (format-too-many-args-warning (simple-warning))
              (encapsulated-condition (condition) (condition encapsulated-condition))
              (reference-condition (condition) (references reference-condition-references))
              (type-warning (reference-condition simple-warning))
              (type-style-warning (reference-condition simple-style-warning))
              (bug (simple-error))
              (compiler-macro-keyword-problem (condition) (argument compiler-macro-keyword-argument))
              (duplicate-definition (reference-condition warning) (name duplicate-definition-name))
              (inlining-dependency-failure (simple-warning)))"))
(defun xc-warning-args ((args node) (style node) (control node) (arguments node)) node
  (if (/= (get args 0) "text") args
    (add (add (add (two "args" style control) (at args 0)) arguments) (dl-suffix args 1))))
(defun xc-default-references ((kw (fn (str) node)) (kind str)) node
  (cond ((or (= kind "sb-int::type-warning") (= kind "sb-int::type-style-warning"))
         (ci-one (dl-pair (funcall kw "sbcl") (ci-two (funcall kw "node") (dl-text "Handling of Types")))))
        ((= kind "sb-int::duplicate-definition")
         (let ((section (dl-pair (iv-num 3) (dl-pair (iv-num 2) (ci-two (iv-num 2) (iv-num 3))))))
           (ci-one (dl-pair (funcall kw "ansi-cl") (ci-two (funcall kw "section") section)))))
        (else (missing))))
