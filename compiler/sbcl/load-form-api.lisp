; Separate allocation from initialization so references to the original
; object in the second form can be relocated by the FASL loader.
(defun ml-object ((s node) (obj node) (selected node)) node
  (let* ((model (at obj 0)) (order (cg-precedence s model)) (seen (ci-table 15))
         (cl (lambda ((key str)) node (ci-cl-symbol s key)))
         (find-form (ci-two (funcall cl "find-class") (ci-two (funcall cl "quote") (at model 1))))
         (alloc (ci-two (funcall cl "allocate-instance") find-form)) (inits (node "inits")))
    (each order (lambda ((entry node)) unit
      (let ((class (at entry 0)))
        (when (> (size class) 3)
          (each (at class 3) (lambda ((raw node)) unit
            (let* ((name (sd-first raw)) (key (ci-key name)) (cell (ci-get (at obj 1) key)))
              (when (and (found cell) (not (found (ci-get seen key))))
                (ci-put seen key (ci-yes))
                (let ((shared (= (ci-kw (ci-opt (ci-pack s (ci-cdr raw)) 0 "allocation" (missing))) "class")))
                  (when (ml-include? selected name (not shared))
                    (push! inits (ml-object-init cl obj name (at cell 0)))))))))))))
    (ml-packet cl alloc inits)))
(defun ml-call ((s node) (args node) (obj node)) node
  (if (not (sp-valid s args "make-load-form-saving-slots" 1 -1 "slot-names environment")) (ci-nil)
    (let* ((names (ci-opt args 1 "slot-names" (missing)))
           (selected (if (found names) (ci-pack s names) (missing))))
      (cond ((not (ci-ok s)) (ci-nil))
            ((= (tag obj) "object") (ml-object s obj selected))
            ((/= (tag obj) "struct") (ci-type-error s "make-load-form-saving-slots"))
            (else
              (let* ((key (get obj 0)) (info (cf-structure-info s key))
                     (name (ci-get (at s 21) (cat "type:" key))))
                (if (or (not (found info)) (not (found name)) (/= (size obj) (+ 1 (size (at info 1)))))
                  (ci-error s "error" "missing or changed structure description")
                  (ml-structure (lambda ((op str)) node (ci-cl-symbol s op))
                    (lambda ((op str)) node (ci-intern (ci-package s "sb-kernel") op))
                    name obj (at info 1) (at (at info 2) 0) selected
                    (lambda ((i i64)) node (sd-value obj i))))))))))
