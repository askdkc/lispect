; SBCL src/compiler/{policy,policies,node}.lisp. See COPYING and CREDITS.
; Keep declaration fields separate from the effective derived quality.
(defun po-install ((s node)) unit
  (let* ((pkg (ci-package s "sb-c")) (vm (ci-package s "sb-ext"))
         (primary (po-primary)) (secondary (po-dependent)) (names (node "names"))
         (base (po-baseline)))
    (vp-record s "policy" "policy-" "presence-bits primary-qualities dependent-qualities" "")
    (each primary (lambda ((item node)) unit
      (push! names (if (= (tag item) "inhibit-warnings")
                     (ci-export-name vm (tag item)) (ci-cl-symbol s (tag item))))))
    (each secondary (lambda ((item node)) unit
      (push! names (ci-export-name pkg (tag item)))))
    (ci-put (at s 21) "policy-names" names)
    (sv-special s (ci-intern pkg "**baseline-policy**") base)
    (sv-special s (ci-intern pkg "**zero-typecheck-policy**") (po-alter (copy base) 1 0 true))
    (sv-special s (ci-intern pkg "*policy*") (copy base))
    (each (read-all "*policy-min* *policy-max* *macro-policy*") (lambda ((name node)) unit
      (sv-special s (ci-intern pkg (tag name)) (ci-nil))))
    (pe-functions s "sb-ext" "policy" "restrict-compiler-policy")
    (xm-private s "sb-c" "policy" "make-policy copy-policy policy= policy-quality-name-p alter-policy
       %augment-policy %%policy-quality %policy-quality policy-quality policy-to-decl-spec
       process-optimize-decl %coerce-to-policy %effective-quality")
    (pe-macros s "sb-c" "policy-expand" "policy")))
(defun po-index ((names node) (sym node)) node
  (fold (i 0 (size names)) (id (ci-nil))
    (if (se-eq sym (at names i)) (iv-num (if (< i 6) (logxor i -1) (- i 6))) id)))
(defun po-name ((names node) (i i64)) node (at names (if (< i 0) (logxor i -1) (+ 6 i))))
(defun po-process ((s node) (spec node) (policy node)) node
  (let* ((base (if (ci-null policy) (ci-var s "sb-c::**baseline-policy**") policy))
         (p (copy base)) (specified (dl-box (ci-nil))) (names (ci-get (at s 21) "policy-names")))
    (if (or (not (po-policy? p)) (/= (ci-key (ci-car spec)) "optimize"))
      (ci-type-error s "optimize declaration")
      (progn
        (each (ci-pack s (ci-cdr spec)) (lambda ((item node)) unit
          (when (ci-ok s)
            (let* ((name (sd-first item)) (index (po-index names name))
                   (value (if (ci-pair item) (ci-first item 1) (iv-num 3))))
              (cond ((or (ci-null index) (not (bn-count? value 3))
                         (and (ci-pair item) (/= (pe-length item 2) 2)))
                     (cs-warn s (two "args" (dl-text "Ignoring invalid optimization quality ~S") item)) (progn0))
                    (else (po-alter p (pos index) (pos value) true)
                          (dl-store specified (dl-pair (dl-pair name value) (at specified 0))) (progn0)))))))
        (two "values" p (at specified 0))))))
; SB-COLD owns the target policy and packages. Keep CL optimization
; declarations in a private host binding, including DEFGENERIC scope.
(defun po-binding ((s node)) str
  (if (found (ci-get (at s 21) "sbcl-source-host")) "host:policy" "sb-c::*policy*"))
(defun po-current ((s node)) node
  (let* ((key (po-binding s)) (p (ci-var s key)))
    (if (and (= key "host:policy") (not (found p)))
      (let ((names (node "names")))
        (each (read-all "compilation-speed debug safety space speed") (lambda ((item node)) unit
          (push! names (ci-cl-symbol s (tag item)))))
        (ci-put (at s 21) "policy-names" names)
        (ci-global s key (po-baseline)))
      p)))
(defun po-proclaim ((s node) (spec node)) node
  (let ((p (po-process s spec (po-current s))))
    (when (ci-ok s) (ci-store s (missing) (po-binding s) (dl-primary p)) (progn0))
    (ci-nil)))
(defun po-spec ((s node) (p node) (raw bool) (all bool) (alist bool)) node
  (if (ci-null p) (ci-nil)
    (let* ((names (ci-get (at s 21) "policy-names")) (decls (node "decls"))
           (lo (ci-var s "sb-c::*policy-min*")) (hi (ci-var s "sb-c::*policy-max*")))
      (fold (k 0 (size names)) (unused 0)
        (let ((i (- k 6)))
          (when (or all (po-present? p i))
            (let ((name (po-name names i)) (v (iv-num (if raw (po-raw p i) (po-quality p i lo hi)))))
              (push! decls (if alist (dl-pair name v) (ci-two name v))))) 0))
      (dl-suffix decls 0))))
(defun po-restrict ((s node) (n i64) (x node) (y node) (z node)) node
  (let* ((id (po-index (ci-get (at s 21) "policy-names") x))
         (min0 (if (< n 2) (iv-num 0) y)) (max0 (if (< n 3) (iv-num 3) z))
         (lo (ci-var s "sb-c::*policy-min*")) (hi (ci-var s "sb-c::*policy-max*")))
    (cond ((> n 3) (ci-bad s "restrict-compiler-policy") (progn0))
          ((or (not (bn-count? min0 3)) (not (bn-count? max0 3))) (ci-type-error s "policy limit") (progn0))
          ((ci-null x) (progn0))
          ((or (ci-null id) (> (pos min0) (pos max0))) (ci-error s "error" "invalid policy restriction") (progn0))
          (else
            (let ((a (if (ci-null lo) (po-new 0 0 0) (copy lo)))
                  (b (if (ci-null hi) (po-new 4095 0 4503599627370495) (copy hi))))
              (ci-store s (missing) "sb-c::*policy-min*" (po-alter a (pos id) (pos min0) (> (pos min0) 0)))
              (ci-store s (missing) "sb-c::*policy-max*" (po-alter b (pos id) (pos max0) (< (pos max0) 3)))
              (progn0))))
    (two "values" (po-spec s (ci-var s "sb-c::*policy-min*") true false true)
                  (po-spec s (ci-var s "sb-c::*policy-max*") true false true))))

(defun po-coerce ((s node) (x node)) node
  (cond ((po-policy? x) x) ((ci-null x) (ci-var s "sb-c::**baseline-policy**"))
        ((= (tag x) "environment") (ci-var s "sb-c::*policy*"))
        (else (ci-type-error s "expected compiler policy"))))
(defun po-call ((s node) (op str) (n i64) (x node) (y node) (z node) (args node)) node
  (cond ((= op "restrict-compiler-policy") (po-restrict s n x y z))
        ((= op "make-policy")
         (if (and (>= n 1) (<= n 3) (bn-count? x 4095) (or (< n 2) (cn-word32? y false))
                  (or (< n 3) (bn-count? z 4503599627370495)))
           (po-new (pos x) (if (< n 2) 4227858432 (pos y)) (if (< n 3) 0 (pos z))) (ci-type-error s op)))
        ((= op "policy-quality-name-p") (if (= n 1) (po-index (ci-get (at s 21) "policy-names") x) (ci-bad s op)))
        ((= op "%coerce-to-policy") (if (= n 1) (po-coerce s x) (ci-bad s op)))
        ((= op "policy=") (if (= n 2) (dl-bool (po-equal? x y)) (ci-bad s op)))
        ((= op "process-optimize-decl") (if (= n 2) (po-process s x y) (ci-bad s op)))
        ((= op "%augment-policy")
         (if (and (= n 3) (po-index? x) (bn-count? y 3) (po-policy? z))
           (po-alter (copy z) (pos x) (pos y) true) (ci-type-error s op)))
        ((not (po-policy? x)) (ci-type-error s op))
        ((= op "copy-policy") (if (= n 1) (copy x) (ci-bad s op)))
        ((= op "policy-to-decl-spec")
         (if (and (> n 0) (<= n 3)) (po-spec s x (or (= n 1) (dl-truth y)) (dl-truth z) false) (ci-bad s op)))
        ((= op "alter-policy")
         (if (and (or (= n 3) (= n 4)) (po-index? y) (bn-count? z 3))
           (po-alter x (pos y) (pos z) (or (= n 3) (dl-truth (at args 3)))) (ci-type-error s op)))
        (else
          (let ((id (if (= op "policy-quality") (po-index (ci-get (at s 21) "policy-names") y) y))
                (lo (ci-var s "sb-c::*policy-min*")) (hi (ci-var s "sb-c::*policy-max*")))
            (if (or (/= n 2) (not (po-index? id))) (ci-type-error s op)
              (iv-num (cond ((= op "%%policy-quality") (po-raw x (pos id)))
                            ((= op "%effective-quality") (po-effective x (pos id) lo hi))
                            (else (po-quality x (pos id) lo hi)))))))))
(defun po-expand ((s node) (form node)) node
  (let* ((args (ci-pack s (ci-cdr form))) (n (size args)) (p (ci-gen s "policy"))
         (pkg (ci-package s "sb-c")) (names (ci-get (at s 21) "policy-names"))
         (getter (ci-intern pkg "%effective-quality")))
    (if (or (< n 2) (> n 3)) (ci-bad s "policy")
      (let* ((coerce0 (if (= n 3) (at args 2) (ci-intern pkg "%coerce-to-policy")))
             (bind (ci-two p (ci-two coerce0 (at args 0))))
             (aliases (fold (k 0 (size names)) (out (node "bindings"))
                        (add out (ci-two (po-name names (- k 6))
                                        (dl-pair getter (ci-two p (iv-num (- k 6))))))))
             (body (dl-pair (ci-cl-symbol s "symbol-macrolet") (ci-two (dl-suffix aliases 0) (at args 1)))))
        (dl-pair (ci-cl-symbol s "let") (ci-two (ci-one bind) body))))))

(defun po-scope ((s node) (saved node) (override bool)) node
  (let* ((lo (if override (ci-nil) (ci-var s "sb-c::*policy-min*")))
         (hi (if override (ci-nil) (ci-var s "sb-c::*policy-max*")))
         (base (ci-var s (if override "sb-c::**baseline-policy**" "sb-c::*policy*")))
         (env (ci-env (ci-env saved "sb-c::*policy-min*" lo) "sb-c::*policy-max*" hi)))
    (ci-env env "sb-c::*policy*" base)))
