; SBCL src/code/backq.lisp and cold-init-helper-macros.lisp. See
; COPYING and CREDITS. COMMA is a two-slot structure in the host image.
(defun bq-describe ((s node) (impl node)) unit
  (let* ((name (ci-intern impl "comma")) (key (ci-key name))
         (readonly (ci-two (ci-keyword s "read-only") (ci-yes)))
         (expr (dl-pair (ci-intern impl "expr") (dl-pair (ci-nil) readonly)))
         (ty (dl-pair (ci-cl-symbol s "member") (dl-pair (iv-num 0) (ci-two (iv-num 1) (iv-num 2)))))
         (opts (dl-pair (ci-keyword s "type") (dl-pair ty readonly)))
         (kind (dl-pair (ci-intern impl "kind") (dl-pair (ci-nil) opts)))
         (fields (two "fields" expr kind)))
    (sd-describe s name "" (missing) fields (ci-intern impl "%default-comma-constructor"))
    (ci-put (at s 21) "builtin-comma" (cf-structure-info s key)) (progn0)))
(defun bq-layout? ((info node)) bool
  (and (found info) (= (size (at info 1)) 2)
       (= (cf-field-name (at (at info 1) 0)) "expr")
       (= (cf-field-name (at (at info 1) 1)) "kind")))
(defun bq-alias-name ((name str)) str
  (cond ((= name "list") "List") ((= name "list*") "List*")
        ((= name "append") "Append") (else "Vector")))
(defun bq-symbol ((s node) (name str) (compiler bool)) node
  (cond ((= name "unquote") (ci-intern (ci-package s "sb-int") name))
        ((begins name "unquote") (ci-intern (ci-package s "sb-impl") name))
        ((and compiler (ci-has " list list* append vector " name))
         (cs-intern (ci-package s "sb-impl") (bq-alias-name name) true))
        (else (ci-cl-symbol s name))))
(defun bq-form ((s node) (template node) (compiler bool)) node
  (bq-expand s (lambda ((name str)) node (bq-symbol s name compiler)) template))
(defun bq-install ((s node)) unit
  (let* ((internal (ci-package s "sb-int")) (old (ci-package s "sb-impl"))
         (impl (if (found old) old (ci-new-pkg s "sb-impl")))
         (hook (one "macro-hook" (one "builtin" (node "sb-impl::%bq-expand")))))
    (bq-describe s impl)
    (each (read-all "quasiquote unquote comma-p comma-expr comma-kind")
      (lambda ((name node)) unit (ci-export-name internal (tag name)) (progn0)))
    (each (read-all "list list* append vector") (lambda ((op node)) unit
      (ci-put (at s 18) (ci-key (bq-symbol s (tag op) true)) (one "bq-alias" op)) (progn0)))
    (each (read-all "quasiquote sb-int::quasiquote") (lambda ((op node)) unit
      (ci-put (at s 2) (tag op) hook)
      (ci-put (at s 21) (cat "define-compiler-macro:" (tag op)) (one "builtin" (node "sb-impl::%bq-compile")))
      (progn0)))
    (ci-global s "sb-impl::*backquote-depth*" (iv-num 0))
    (ci-put (at s 12) "sb-impl::*backquote-depth*" (ci-yes))
    (cf-register s "backquote" "sb-int::unquote sb-int::comma-p sb-int::comma-expr sb-int::comma-kind
      sb-impl::unquote-nsplice sb-impl::unquote-splice sb-impl::unquote* sb-impl::unquote*-splice
      sb-impl::comma-constructor sb-impl::comma-splicing-p sb-impl::%default-comma-constructor
      sb-impl::expand-quasiquote sb-impl::%bq-expand sb-impl::%bq-compile")))
(defun bq-checked ((s node) (expr node) (kind node)) node
  (if (ci-has " 0 1 2 " (tag kind)) (bq-comma expr (pos kind)) (ci-type-error s "comma kind")))
(defun bq-call ((s node) (op str) (args node) (x node) (y node)) node
  (let ((n (size args)))
    (cond ((= op "sb-impl::%default-comma-constructor")
           (bq-checked s (ci-opt args 0 "expr" (ci-nil)) (ci-opt args 0 "kind" (ci-nil))))
          ((= op "sb-int::unquote")
           (if (or (= n 1) (= n 2)) (bq-checked s x (if (= n 1) (iv-num 0) y)) (ci-bad s op)))
          ((= op "sb-impl::expand-quasiquote")
           (if (= n 2) (bq-form s x (dl-truth y)) (ci-bad s op)))
          ((or (= op "sb-impl::%bq-expand") (= op "sb-impl::%bq-compile"))
           (if (and (= n 2) (ci-pair (ci-cdr x)) (ci-null (ci-cdr (ci-cdr x))))
             (bq-form s (ci-first x 1) (= op "sb-impl::%bq-compile")) (ci-bad s op)))
          ((/= n 1) (ci-bad s op))
          ((= op "sb-impl::unquote-nsplice") (bq-comma x 1))
          ((= op "sb-impl::unquote-splice") (bq-comma x 2))
          ((or (= op "sb-impl::unquote*") (= op "sb-impl::unquote*-splice"))
           (let ((xs (ci-pack s x)) (kind (if (= op "sb-impl::unquote*") 0 2)))
             (fold (i 0 (size xs)) (tail (ci-nil))
               (dl-pair (bq-comma (at xs (- (- (size xs) i) 1)) kind) tail))))
          ((= op "sb-int::comma-p") (dl-bool (>= (bq-kind x) 0)))
          ((< (bq-kind x) 0) (ci-type-error s "comma"))
          ((= op "sb-int::comma-expr") (bq-expr x))
          ((= op "sb-int::comma-kind") (iv-num (bq-kind x)))
          ((= op "sb-impl::comma-splicing-p") (dl-bool (> (bq-kind x) 0)))
          (else (bq-symbol s (bq-ctor (bq-kind x)) false)))))
; Preserve dynamic depth across recursive reads and restore it on all
; Lisp exits. In particular a comma consumes one level, not the entire stack.
(defun bq-read-depth ((s node) (src str) (p node) (level i64) (off bool) (depth i64)) node
  (let ((saved (at s 4)))
    (set-at! s 4 (ci-env saved "sb-impl::*backquote-depth*" (iv-num depth)))
    (let ((expr (cr-required s src p level off)))
      (set-at! s 4 saved) expr)))
 ; Keep reader templates in ordinary readable conses. The native
; expansion and FASL paths also accept SBCL COMMA records.
(defun bq-reader-comma ((s node) (expr node) (kind i64)) node
  (let ((marker (cond ((= kind 0) "%comma") ((= kind 1) "%comma-dot") (else "%comma-at"))))
    (ci-two (ci-intern (ci-package s "lispect-sb") marker) expr)))
(defun bq-read ((s node) (src str) (p node) (level i64) (off bool) (comma bool)) node
  (let* ((d (ci-var s "sb-impl::*backquote-depth*")) (depth (if (integer? (tag d)) (pos d) 0)))
    (cond ((not comma)
           (let ((expr (bq-read-depth s src p level off (+ depth 1))))
             (cond (off (ci-nil))
                   ((> (bq-kind expr) 0) (ci-error s "reader-error" "splicing comma at top level"))
                   ; SB-COLD replaces SB-INT:QUASIQUOTE with the target macro,
                   ; which expects its own comma structures. Keep reader syntax
                   ; paired with the host expander even across FASL reloads.
                   ((found (ci-get (at s 21) "sbcl-source-host"))
                    (ci-two (ci-sym "quasiquote" "quasiquote" "lispect-reader") expr))
                   (else (ci-two (ci-intern (ci-package s "sb-int") "quasiquote") expr)))))
          ((<= depth 0) (if off (ci-nil) (ci-error s "reader-error" "comma outside backquote")))
          (else
            (let* ((next (peek src (pos p))) (kind (cond ((= next 64) 2) ((= next 46) 1) (else 0))))
              (when (> kind 0) (move p (+ (pos p) 1)))
              (let ((expr (bq-read-depth s src p level off (- depth 1))))
                (if (or off (not (ci-ok s))) (ci-nil) (bq-reader-comma s expr kind))))))))
