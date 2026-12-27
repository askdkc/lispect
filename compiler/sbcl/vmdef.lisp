; SBCL src/compiler/{vmdef,vop,backend,meta-vmdef}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING, CREDITS.
; The image uses DEFSTRUCT's ordinary accessors for SC and primitive
; records. A storage class owns its mutable cost and move vectors.
(defun vp-fields ((s node) (pkg node) (name node) (prefix str) (slots str) (public str) (fields node)) unit
    (each (read-all slots) (lambda ((slot node)) unit
      (let* ((reader (cat prefix (tag slot)))
             (access (if (ci-has public (tag slot)) (ci-export-name pkg reader) (ci-intern pkg reader))))
        (push! fields (ci-intern pkg (tag slot)))
        (ci-put (at s 1) (ci-key access)
          (add (two "structure-op" (node "get") (node (ci-key name))) (iv-num (size fields)))) (progn0)))))
(defun vp-describe ((s node) (pkg node) (type str) (prefix str) (slots str) (public str) (parent str)) unit
  (let ((name (ci-export-name pkg type)) (fields (node "fields")))
    (vp-fields s pkg name prefix slots public fields)
    (sd-describe s name parent (if (= parent "") (missing) (cf-structure-info s parent)) fields (missing))))
(defun vp-record ((s node) (type str) (prefix str) (slots str) (public str)) unit
  (let ((parent (cond ((= type "tn") "sb-int::sset-element")
                      ((= type "vop-info") "sb-c::template") (else ""))))
    (vp-describe s (ci-package s "sb-c") type prefix slots public parent)))
(defun vp-nils ((n i64)) node
  (dl-vector (fold (i 0 n) (xs (node "args")) (add xs (ci-nil)))))
(defun vp-vm-name ((s node) (name str)) node
  (cond ((ci-has " t fixnum integer bignum ratio complex character function list simple-vector simple-base-string simple-bit-vector single-float double-float " name)
         (ci-cl-symbol s name))
        ((= name "simd-pack") (ci-export-name (ci-package s "sb-ext") name))
        ((ci-has " instance funcallable-instance simple-character-string complex-single-float complex-double-float simd-pack-single simd-pack-double " name)
         (ci-intern (ci-package s "sb-kernel") name))
        (else (ci-intern (ci-package s "sb-vm") name))))
(defun vp-hash ((s node) (name str)) node
  (let ((table (cf-hash-create s (node "args") "eq")))
    (let ((pkg (ci-package s "sb-c")))
      (sv-special s (if (= name "*backend-sc-names*") (ci-export-name pkg name) (ci-intern pkg name)) table))
    table))
(defun vp-table-ref ((s node) (key str) (symbol node)) node
  (let ((table (ci-var s (cat "sb-c::" key))))
    (if (= (tag table) "hash") (cf-hash-value s table symbol) (missing))))
(defun vp-base ((s node) (key node)) node
  (let ((bases (ci-var s "sb-c::*backend-sbs*")))
    (fold (i 0 (size bases)) (old (missing))
      (let ((base (at bases i)))
        (if (and (> (size base) 1) (se-eq (at base 1) key)) base old)))))
(defun vp-bases ((s node)) node
  (let ((out (node "bases")))
    (each (vm64-bases) (lambda ((row node)) unit
      (let ((v (two "struct" (node "sb-c::storage-base") (vp-vm-name s (get row 0)))))
        (push! v (ci-keyword s (get row 1))) (push! v (at row 2)) (push! out v))))
    (dl-vector out)))
(defun vp-sc ((s node) (classes node) (id node) (row node)) node
  (let* ((name (get row 0)) (base (get row 1)) (sc (two "struct" (node "sb-c::storage-class") (vp-vm-name s name)))
         (has-alt (> (size row) 5))
         (alt (if has-alt (cf-hash-value s classes (vp-vm-name s (get row 5))) (missing)))
         (constant (fold (i 6 (size row)) (xs (node "args"))
                     (add xs (cf-hash-value s classes (vp-vm-name s (get row i))))))
         (num-stack (or (= base "non-descriptor-stack") (and has-alt (/= (get row 5) "control-stack")))))
    (push! sc id)
    (push! sc (vp-base s (vp-vm-name s base)))
    (push! sc (if (> (size row) 2) (at row 2) (iv-num 1)))
    (push! sc (iv-num (if (> (size row) 4) (vm64-mask (get row 4)) 0)))
    (push! sc (ci-nil))
    (push! sc (if has-alt (ci-one alt) (ci-nil)))
    (push! sc (dl-suffix constant 0)) (push! sc (dl-bool has-alt))
    (fold (i 0 5) (k 0)
      (let ((table (vp-nils 62)))
        (when (= i 1) (set-at! table (pos id) (iv-num 0)))
        (push! sc table) 0))
    (push! sc (dl-bool num-stack))
    (push! sc (if (> (size row) 3) (at row 3) (iv-num 1)))
    (push! sc (iv-num 0)) sc))
(defun vp-init-sc ((s node) (pkg node) (vm node)) unit
  (vp-record s "storage-base" "sb-" "name kind size" " name kind size ")
  (vp-record s "storage-class" "sc-" "name number sb element-size locations operand-size alternate-scs constant-scs
     save-p move-funs load-costs move-vops move-costs move-arg-vops number-stack-p alignment reserve-locations" " name number sb ")
  (vp-record s "primitive-type" "primitive-type-" "name scs specifier" " name ")
  (sv-special s (ci-export-name pkg "*backend-sbs*") (vp-bases s))
  (let* ((table (vp-hash s "*backend-sc-names*")) (by-number (vp-nils 62))
         (rows (vm64-classes true)) (ids (vm64-number rows)))
    (each rows (lambda ((row node)) unit
      (let* ((id (ci-get ids (get row 0))) (sc (vp-sc s table id row)))
        (cf-hash-set s table (at sc 1) sc) (set-at! by-number (pos id) sc)
        (sv-define s vm (cat (get row 0) "-sc-number") id))))
    (vm64-direct-costs (lambda ((from str) (to str) (cost i64)) unit
      (let* ((src (pos (ci-get ids from))) (dest (at by-number (pos (ci-get ids to)))))
        (set-at! (at dest 11) src (iv-num cost)))))
    (sv-special s (ci-export-name pkg "*backend-sc-numbers*") by-number)))
(defun vp-related? ((s node) (id node) (sc node)) bool
  (let ((numbers (ci-var s "sb-c::*backend-sc-numbers*")))
    (and (ca-subscript? id (iv-num (size numbers)))
         (let ((class (at numbers (pos id))))
           (and (> (size class) 8)
                (or (vp-member? (at class 7) sc) (vp-member? (at class 8) sc)))))))
