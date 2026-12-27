; SBCL src/compiler/{ir1tran-lambda,ir1tran,locall}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The fixed-arity branch constructs ordinary LAMBDA-VAR leaves. Do not
; mistake an unhandled lambda-list keyword for a required parameter.
(defun tx-position ((vars node) (name node)) i64
  (fold (i 0 (size vars)) (index -1)
    (if (se-eq (at (at vars i) 3) name) i index)))
(defun tx-vars ((s node) (params node)) node
  (let ((names (ci-pack s params)) (vars (node "vars")))
    (each names (lambda ((name node)) unit
      (when (ci-ok s)
        (cond ((or (/= (tag name) "sym") (ci-keyword? name)
                   (ci-has " t nil " (ci-key name)) (>= (tx-position vars name) 0))
               (ci-bad s "invalid or repeated lambda parameter") (progn0))
              ((ci-has " &optional &rest &key &allow-other-keys &aux &body &whole &environment " (ci-key name))
               (ci-unsupported s "non-required lambda parameter") (progn0))
              ((or (found (ci-get (at s 12) (ci-key name))) (found (ci-get (at s 21) (cat "constant:" (ci-key name)))))
               (ci-unsupported s "special or constant parameter") (progn0))
              (else (push! vars (gt-var s name (one "args" name))))))))
    vars))
(defun tx-declare-type ((s node) (vars node) (ty node) (names node)) unit
  (let ((p (dl-box names)))
    (while (and (ci-more p) (ci-budget s))
      (let ((index (tx-position vars (ci-pop p))))
        (if (< index 0) (progn (ci-unsupported s "free type declaration") (progn0))
          (let* ((var (at vars index)) (old (at var 4)))
            (set-at! var 4 (if (= (ci-key old) "t") ty
                            (dl-pair (ci-cl-symbol s "and") (ci-two old ty))))
            (set-at! var 2 (iv-num (logand (pos (at var 2)) -8)))))))))
(defun tx-declarations ((s node) (vars node) (decls node)) unit
  (let ((ds (dl-box decls)))
    (while (and (ci-more ds) (ci-budget s))
      (let ((p (dl-box (ci-cdr (ci-pop ds)))))
        (while (and (ci-more p) (ci-budget s))
          (let* ((item (ci-pop p)) (key (ci-car item)) (name (ci-key key)) (args (ci-cdr item)))
            (cond ((and (= name "type") (ci-pair args)) (tx-declare-type s vars (ci-car args) (ci-cdr args)))
                  ((ci-has " ignore ignorable " name) (progn0))
                  ((ci-has " fixnum integer bit unsigned-byte signed-byte float single-float double-float character base-char string symbol list cons vector array number real rational function " name)
                   (tx-declare-type s vars key args))
                  (else (ci-unsupported s (cat "lambda declaration " name)) (progn0)))))))))
(defun tx-convert ((s node) (c node) (form node) (options node)) node
  (if (not (and (= (ci-key (ci-car form)) "lambda") (ci-pair (ci-cdr form))
                (dl-kind (ci-first form 1) "listp"))) (ci-bad s "lambda expression")
    (let* ((params (ci-first form 1)) (vars (tx-vars s params))
           (body (pb-parse s (ci-cdr (ci-cdr form)) true true (lambda ((op str) (item node)) unit (progn0)))))
      (when (ci-ok s) (tx-declarations s vars (at body 1)))
      (if (not (ci-ok s)) (ci-nil)
        (let* ((opts (two "args" (at body 0) (dl-suffix vars 0)))
               (fn (progn (each options (lambda ((a node)) unit (push! opts a)))
                          (tr-lambda-body s c (at opts 0) (at opts 1) opts))))
          (when (ci-ok s)
            (set-at! fn 13 params) (set-at! fn 14 (at body 2))
            (when (ci-null (at fn 8)) (set-at! fn 8 form)))
          fn)))))
(defun tx-xep-expression ((s node) (fn node)) node
  (let* ((count (ci-gen s "n-supplied")) (params (one "parameters" count))
         (args (node "args")) (vars (ci-pack s (at fn 18))) (pkg (ci-package s "sb-c"))
         (type (ci-cl-symbol s "type"))
         (decls (add (two "declarations" (ci-cl-symbol s "declare")
                       (dl-pair type (ci-two (ci-intern (ci-package s "sb-int") "index") count)))
                     (ci-two (ci-cl-symbol s "ignore") count)))
         (name (at fn 3)) (info (vg-info-for s name))
         (fixed (and (fi-valid? info) (integer? (get info 1)) (/= (logand (pos (at info 1)) 32768) 0)))
         (types (dl-box (en-required name (if fixed (gv-info s name 11 (ci-nil)) (ci-nil))))))
    (each vars (lambda ((v node)) unit
      (let ((temp (ci-gen s "arg")))
        (push! params temp) (push! args temp)
        (when (ci-more types) (push! decls (dl-pair type (ci-two (ci-pop types) temp)))))))
    (dl-pair (ci-cl-symbol s "lambda")
      (dl-pair (dl-suffix params 0)
        (ci-two (dl-suffix decls 0) (dl-pair (ci-intern pkg "%funcall") (dl-pair fn (dl-suffix args 0))))))))
; Fuse the single local callee into its external entry. The hidden
; supplied-count TN still precedes all ordinary argument locations.
(defun tx-external ((s node) (fn node)) node
  (let* ((hidden (ci-gen s "n-supplied"))
         (args (add (two "args" hidden (ci-keyword s "type")) (ci-cl-symbol s "fixnum")))
         (count (gt-var s hidden args)) (internal (copy fn)))
    (set-at! count 9 fn)
    (set-at! fn 18 (dl-pair count (at fn 18)))
    (set-at! fn 9 (iv-num 8)) (set-at! fn 2 (iv-num (logior (pos (at fn 2)) 16)))
    (set-at! fn 10 internal) (set-at! internal 10 fn)
    fn))
