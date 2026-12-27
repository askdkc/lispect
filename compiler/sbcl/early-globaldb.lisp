; SBCL src/compiler/{early-globaldb,globaldb,packed-info}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Prior IDs are part of the compiler/core contract. Reserve number 0
; for metadata carried on the kind symbol, and 63 for FDEFN.
(defun gd-priority () node
  (read-all "(type builtin) (function info) (function ir1-convert) (function source-transform)
    (function kind) (variable kind) (type classoid-cell) (function compiler-macro-function)
    (function deprecated) (function inlinep) (function type) (function macro-function)
    (function where-from) (type kind) (function inlining-data) (function assumed-type)
    (type deprecated) (type expander) (setf expander) (type compiler-layout) (variable wired-tls)
    (function walker-template) (variable deprecated) (variable macro-expansion)
    (variable where-from) (variable type) (variable always-bound) (source-location declaration)
    (alien-type translator) (alien-type kind)"))
(defun gd-entry? ((entry node)) bool
  (and (= (tag entry) "struct") (= (size entry) 8) (= (get entry 0) "sb-int::meta-info")))
(defun gd-match? ((entry node) (category node) (kind node)) bool
  (cond ((gd-entry? entry) (and (se-eq category (at entry 2)) (se-eq kind (at entry 3))))
        ((ci-pair entry) (and (se-eq category (ci-car entry)) (se-eq kind (ci-cdr entry))))
        (else false)))
(defun gd-pick ((priority node) (types node) (category node) (kind node)) node
  (let* ((a (ci-kw category)) (b (ci-kw kind))
         (known (fold (i 0 (size priority)) (id (ci-nil))
                  (let ((pair (at priority i)))
                    (if (and (= (get pair 0) a) (= (get pair 1) b)) (iv-num (+ i 1)) id)))))
    (cond ((not (ci-null known)) known)
          ((and (= a "function") (= b "definition")) (iv-num 63))
          (else
            (fold (i (+ (size priority) 1) 63) (id (ci-nil))
              (if (and (ci-null id) (or (ci-null (at types i)) (gd-match? (at types i) category kind)))
                (iv-num i) id))))))
(defun gd-meta ((args node)) node
  (fold (i 0 7) (v (one "struct" (node "sb-int::meta-info"))) (add v (at args i))))
(defun gd-key ((name node)) node
  (cond ((dl-kind name "symbolp") (two "symbol" name (iv-num 0)))
        ((and (ci-pair name) (ci-has " sb-int::specialized-xep sb-pcl::slow-method sb-pcl::fast-method " (ci-key (ci-car name))))
         (two "specialized" name (iv-num 0)))
        ((and (ci-pair name) (ci-pair (ci-cdr name)) (ci-null (ci-cdr (ci-cdr name)))
              (dl-kind (ci-car name) "symbolp") (dl-kind (ci-first name 1) "symbolp"))
         (two "symbol" (ci-first name 1) (ci-car name)))
        (else (two "compound" name (iv-num 0)))))
(defun gd-packed? ((obj node)) bool
  (and (= (tag obj) "struct") (= (size obj) 2)
       (= (get obj 0) "sb-int::packed-info") (= (get obj 1) "vector")))
(defun gd-wrap ((cells node)) node (two "struct" (node "sb-int::packed-info") cells))
(defun gd-lookup ((s node) (obj node) (key node) (id node)) node
  (if (not (gd-packed? obj)) (missing)
    (let* ((cells (at obj 1)) (index (gp-index s cells (at key 1) (pos id))))
      (if (ci-null index) (missing) (at cells (pos index))))))
; SET-INFO-VALUE creates a fresh vector even if only one value changes.
; Readers of the previous version must see a consistent snapshot.
(defun gd-augment ((s node) (obj node) (key node) (id node) (value node)) node
  (let* ((cells (if (gd-packed? obj) (at obj 1) (one "vector" (iv-num 0))))
         (index (gp-index s cells (at key 1) (pos id))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((ci-null index)
           (let ((new (gp-insert s cells (at key 1) id value)))
             (if (ci-ok s) (gd-wrap (dl-vector new)) (ci-nil))))
          (else
            (let ((new (dl-vector cells)))
              (set-at! new (pos index) value) (gd-wrap new))))))
