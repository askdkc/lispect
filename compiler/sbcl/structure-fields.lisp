; SBCL src/code/defstruct.lisp FROB-DD-INCLUSION-STUFF and PARSE-1-DSD.
; CMUCL, Carnegie Mellon University, public domain. See COPYING, CREDITS.
(defun sd-field-options ((s node) (field node)) node
  (ci-pack s (ci-cdr (ci-cdr field))))
(defun sd-slot-type ((s node) (field node)) node
  (if (ci-pair field) (ci-opt (sd-field-options s field) 0 "type" (node "t")) (node "t")))
(defun sd-readonly? ((s node) (field node)) bool
  (and (ci-pair field) (dl-truth (ci-opt (sd-field-options s field) 0 "read-only" (ci-nil)))))
(defun sd-merge-field ((s node) (field node) (change node)) node
  (if (not (sd-explicit-default? change)) field
    (let* ((opts (sd-field-options s change)) (ro (ci-opt opts 0 "read-only" (missing)))
           (prior (sd-slot-type s field)) (decl (ci-opt opts 0 "type" (missing)))
           (ty (cond ((not (found decl)) prior) ((= (tag prior) "t") decl)
                     (else (dl-pair (ci-cl-symbol s "and") (ci-two prior decl)))))
           (readonly (sd-readonly? s field)))
      (when (and readonly (ci-null ro))
        (ci-error s "error" "cannot make an inherited read-only slot writable") (progn0))
      (dl-pair (sd-first change)
        (dl-pair (ci-first change 1)
          (dl-pair (ci-keyword s "type")
            (dl-pair ty (ci-two (ci-keyword s "read-only") (if (found ro) ro (dl-bool readonly))))))))))
(defun sd-check-field ((s node) (field node)) unit
  (cond ((not (dl-kind (sd-first field) "symbolp")) (ci-bad s "invalid DEFSTRUCT slot name") (progn0))
        ((ci-pair field)
         (let ((opts (sd-field-options s field)))
           (when (or (and (not (ci-null (ci-cdr field))) (not (ci-pair (ci-cdr field))))
                     (/= (logand (size opts) 1) 0)
                     (not (fold (i 0 (/ (size opts) 2)) (ok true)
                            (and ok (ci-has " type read-only " (ci-kw (at opts (* i 2))))))))
             (ci-bad s "invalid DEFSTRUCT slot options") (progn0))))
        (else (progn0))))
(defun sd-add-field ((s node) (fields node) (names node) (field node)) unit
  (let ((name (cf-field-name field)))
    (if (found (ci-get names name))
      (progn (ci-bad s (cat "duplicate DEFSTRUCT slot " name)) (progn0))
      (progn (ci-put names name (iv-num (size fields))) (push! fields field)))))
(defun cf-structure-fields ((s node) (parent node) (overrides node) (slots node)) node
  (let ((fields (node "fields")) (names (ci-table 31)) (seen (ci-table 7)))
    (when (found parent)
      (each (at parent 1) (lambda ((field node)) unit (sd-add-field s fields names field)))
      (each overrides (lambda ((change node)) unit
        (when (ci-ok s)
          (sd-check-field s change)
          (let* ((name (cf-field-name change)) (index (ci-get names name)))
            (cond ((not (found index)) (ci-bad s (cat "unknown included slot " name)) (progn0))
                  ((found (ci-get seen name)) (ci-bad s (cat "duplicate included slot " name)) (progn0))
                  (else (ci-put seen name change)
                        (set-at! fields (pos index) (sd-merge-field s (at fields (pos index)) change)))))))))
    (each slots (lambda ((field node)) unit
      (when (ci-ok s) (sd-check-field s field) (sd-add-field s fields names field))))
    fields))
