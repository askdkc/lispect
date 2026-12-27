; SBCL 2.6.11 src/compiler/globaldb.lisp and packed-info.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The source XC host shares packed info through the upstream plist
; convention. A normal image keeps its compiler metadata private so
; user property updates cannot overwrite or expose it.
; SETF and other two-symbol names use the same root and an auxiliary key.
(defun gd-symbol-info ((s node) (sym node)) node
  (if (found (ci-get (at s 21) "sbcl-source-host"))
    (cf-get s (two "args" sym (ci-keyword s "sb-xc-globaldb-info")))
    (let ((packed (ci-get (at s 21) (cat "symbol-info:" (ci-key sym)))))
      (if (found packed) packed (ci-nil)))))
(defun gd-root ((s node) (key node)) node
  (cond ((= (tag key) "symbol")
         (gd-symbol-info s (at key 0)))
        ((= (tag key) "compound")
         (cf-hash-value s (ci-var s "sb-int::*info-environment*") (at key 0)))
        (else (missing))))
(defun gd-publish ((s node) (key node) (packed node)) unit
  (when (ci-ok s)
    (if (= (tag key) "symbol")
      (if (found (ci-get (at s 21) "sbcl-source-host"))
        (cf-put-symbol-property s (two "args" (at key 0) (ci-keyword s "sb-xc-globaldb-info")) packed)
        (ci-put (at s 21) (cat "symbol-info:" (ci-key (at key 0))) packed))
      (cf-hash-set s (ci-var s "sb-int::*info-environment*") (at key 0) packed))
    (progn0)))
(defun gd-write ((s node) (name node) (id node) (value node)) node
  (let ((key (gd-key name)))
    (cond ((not (gp-number? id)) (ci-type-error s "info number"))
          ((or (= (tag key) "specialized") (sx-fixnum? name)) (ci-error s "error" "invalid globaldb name"))
          (else
            (let ((new (gd-augment s (gd-root s key) key id value)))
              (gd-publish s key new) value)))))
(defun gd-clear ((s node) (name node) (ids node)) node
  (let* ((key (gd-key name)) (obj (gd-root s key)))
    (cond ((= (tag key) "specialized") (ci-error s "error" "cannot clear specialized globaldb name"))
          ((not (fold (i 0 (size ids)) (ok true) (and ok (gp-number? (at ids i)))))
           (ci-type-error s "info number"))
          ((not (gd-packed? obj)) (ci-nil))
          (else
            (let ((next (gp-remove s (at obj 1) (at key 1) ids)))
              (if (ci-null next) next (progn (gd-publish s key (gd-wrap (dl-vector next))) (ci-yes))))))))
(defun gd-kind-entries ((s node) (kind node)) node
  (let ((key (gd-key kind))) (gd-lookup s (gd-root s key) key (iv-num 0))))
(defun gd-find-meta ((s node) (category node) (kind node)) node
  (let ((items (gd-kind-entries s kind)))
    (cond ((gd-match? items category kind) items)
          ((ci-pair items)
           (let ((p (dl-box items)) (answer (dl-box (missing))))
             (while (and (ci-more p) (ci-ok s) (not (found (at answer 0))) (ci-budget s))
               (let ((item (ci-pop p)))
                 (when (gd-match? item category kind) (dl-store answer item) (progn0))))
             (at answer 0)))
          (else (missing)))))
(defun gd-register-meta ((s node) (info node)) node
  (let* ((kind (at info 3)) (items (gd-kind-entries s kind))
         (new (cond ((or (not (found items)) (ci-null items)) info)
                    ((ci-pair items) (dl-pair info items))
                    (else (ci-two info items)))))
    (gd-write s kind (iv-num 0) new)))
(defun gd-define ((s node) (args node)) node
  (let ((types (ci-var s "sb-impl::*info-types*")))
    (if (or (/= (size args) 7) (not (gp-number? (at args 0))) (not (ci-keyword? (at args 1)))
            (not (ci-keyword? (at args 2))) (/= (tag types) "vector") (/= (size types) 64))
      (ci-bad s "!%define-info-type")
      (let* ((id (pos (at args 0))) (old (gd-find-meta s (at args 1) (at args 2))))
        (cond ((found old)
               (if (= (pos (at old 1)) id) old (ci-error s "error" "info number changed")))
              ((gd-entry? (at types id)) (ci-error s "error" "occupied info number"))
              (else
                (let ((meta (gd-meta args)))
                  (gd-register-meta s meta)
                  (when (ci-ok s) (set-at! types id meta)) meta)))))))
(defun gd-default ((s node) (name node) (id node)) node
  (let ((types (ci-var s "sb-impl::*info-types*")))
    (if (not (and (= (tag types) "vector") (< (pos id) (size types)) (gd-entry? (at types (pos id)))))
      (ci-error s "error" "undefined info type")
      (let ((v (at (at types (pos id)) 7)))
        (if (cf-type s v (node "function")) (dl-primary (ce-call s (missing) v (one "args" name))) v)))))
(defun gd-read ((s node) (name node) (id node)) node
  (if (not (gp-number? id)) (ci-type-error s "info number")
    (let* ((key (gd-key name)) (v (gd-lookup s (gd-root s key) key id))
           (value (if (found v) v (gd-default s name id)))
           (observer (ci-var s "sb-impl::*globaldb-observer*")))
      (when (and (ci-ok s) (ci-pair observer) (dl-number? (ci-car observer))
                 (bn-bit? (sp-words (ci-car observer)) (pos id)))
        (ce-call s (missing) (ci-cdr observer) (add (add (two "args" name id) value) (dl-bool (found v)))) (progn0))
      (two "values" value (dl-bool (found v))))))
(defun gd-set-meta ((s node) (name node) (meta node) (v node)) node
  (let ((check (at meta 5)) (validate (at meta 6)))
    (ce-call s (missing) check (one "args" v))
    (when (and (ci-ok s) (not (ci-null validate)))
      (ce-call s (missing) validate (two "args" name v)) (progn0))
    (if (ci-ok s) (gd-write s name (at meta 1) v) (ci-nil))))
