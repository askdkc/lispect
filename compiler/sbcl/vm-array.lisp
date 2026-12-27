; SBCL 2.6.11 src/compiler/generic/{vm-array,primtype}.lisp.
; Derived from CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun saetp-shift ((bits i64)) i64
  (if (= bits 0) 63 (if (= bits 1) 0 (+ 1 (saetp-shift (shr bits 1))))))
(defun saetp-octets ((n i64) (bits i64) (padding i64)) i64
  (let ((length (+ n padding)))
    (if (>= bits 8) (* length (shr bits 3)) (shr (+ (* length bits) 7) 3))))
(defun saetp-bit-bash? ((entry node)) bool
  (let ((bits (pos (at entry 5))))
    (and (/= (get entry 1) "t") (> bits 0) (<= bits 64))))
(defun saetp-random? ((code i64)) bool
  (or (= code 141) (= code 225) (= code 229) (= code 145) (= code 149)
      (= code 157) (= code 165) (= code 173) (= code 185) (= code 189)
      (= code 193) (= code 197) (= code 205)))
(defun saetp-spec ((s node) (form node)) node
  (if (= (tag form) "(")
    (ci-two (ci-cl-symbol s (get form 0))
            (if (integer? (get form 1)) (at form 1) (ci-cl-symbol s (get form 1))))
    (ci-cl-symbol s (tag form))))
(defun saetp-initial ((s node) (spec node)) node
  (let ((name (ci-key spec)))
    (cond ((= name "nil") (ci-gen s "mu"))
          ((ci-has " base-char character " name) (ca-char-scalar s (iv-num 0)))
          ((= name "single-float") (one "single" (iv-num 0)))
          ((= name "double-float") (one "double" (iv-num 0)))
          ((= (ci-key (ci-car spec)) "complex")
           (let ((zero (saetp-initial s (ci-first spec 1)))) (two "complex" zero zero)))
          (else (iv-num 0)))))
(defun saetp-record ((s node) (row node)) node
  (let* ((v (tn-record "sb-vm::specialized-array-element-type-properties" 9))
         (spec (saetp-spec s (at row 3))))
    (set-at! v 1 spec)
    ; CTYPE is initialized by the target type system after cold init.
    (set-at! v 3 (at row 6)) (set-at! v 4 (saetp-initial s spec))
    (set-at! v 5 (at row 2)) (set-at! v 6 (at row 1)) (set-at! v 7 (at row 5))
    (set-at! v 8 (vp-vm-name s (get row 0))) (set-at! v 9 (at row 4)) v))
(defun saetp-predicate ((s node) (spec node)) node
  (let ((name (if (ci-pair spec) (cat3 (ci-name (ci-car spec)) "-" (ci-name (ci-first spec 1))) (ci-name spec))))
    (ci-intern (ci-package s "sb-vm") (cat3 "vector-" name "-p"))))
(defun saetp-array-spec ((s node) (spec node)) node
  (dl-pair (ci-cl-symbol s "simple-array") (ci-two spec (ci-one (ci-cl-symbol s "*")))))
(defun saetp-install ((s node) (table node)) unit
  (let* ((vm (ci-package s "sb-vm")) (rows (s64-saetps)) (entries (node "vector"))
         (shifts (fold (i 0 256) (v (node "vector")) (add v (iv-num -1)))) (infos (node "infos"))
         (fields "specifier ctype fixnum-p initial-element-default n-bits typecode complex-typecode primitive-type-name n-pad-elements"))
    (vp-describe s vm "specialized-array-element-type-properties" "saetp-" fields (cat3 " " fields " ") "")
    (each rows (lambda ((row node)) unit
      (let* ((v (saetp-record s row)) (spec (at v 1)) (code (pos (at v 6)))
             (prim (two "struct" (node "sb-c::primitive-type") (at v 8))))
        (push! entries v)
        (set-at! shifts code (iv-num (saetp-shift (pos (at v 5)))))
        (when (ci-null (at v 7)) (push! infos (ci-two (saetp-predicate s spec) spec)))
        (push! prim (ci-one (vp-ref s "sc-number-or-lose" (vp-vm-name s "descriptor-reg"))))
        (push! prim (saetp-array-spec s spec))
        (cf-hash-set s table (at v 8) prim) (progn0))))
    (sv-special s (ci-export-name vm "*specialized-array-element-type-properties*") entries)
    (sv-special s (ci-intern vm "*vector-without-complex-typecode-infos*") (dl-suffix infos 0))
    (sv-define s vm "%%simple-array-n-bits-shifts%%" shifts)
    (pe-functions s "sb-vm" "vm-array" "valid-bit-bash-saetp-p saetp-n-bits-shift")
    (xm-private s "sb-vm" "vm-array" "vector-n-data-octets array-may-contain-random-bits-p simple-array-widetag->bits-per-elt canonicalize-widetags canonicalize-widetags+exceptions")
    (xm-private s "sb-c" "vm-array" "find-saetp find-saetp-by-ctype")))

; SAETP specifiers are atoms or two-element lists of atoms.
(defun saetp-equal? ((a node) (b node)) bool
  (if (ci-pair a)
    (and (ci-pair b) (ci-pair (ci-cdr b)) (ci-null (ci-cdr (ci-cdr b)))
         (ci-eql (ci-car a) (ci-car b)) (ci-eql (ci-first a 1) (ci-first b 1)))
    (ci-eql a b)))
(defun saetp-find ((s node) (element node)) node
  (let ((entries (ci-var s "sb-vm::*specialized-array-element-type-properties*")))
    (fold (i 0 (size entries)) (match (ci-nil))
      (let ((item (at entries i)))
        (if (and (ci-null match) (saetp-equal? (at item 1) element)) item match)))))
(defun saetp-primitive ((s node) (spec node)) node
  (let* ((name (ci-key (if (ci-pair spec) (ci-car spec) spec)))
         (dims (ci-first spec 2)) (arg (ci-first spec 1)))
    (cond ((ci-has " simple-base-string simple-bit-vector simple-vector " name) (vp-vm-name s name))
          ((and (= name "simple-array") (ci-pair dims) (ci-null (ci-cdr dims)) (/= (ci-key arg) "*"))
           (let ((v (saetp-find s arg))) (if (ci-null v) (missing) (at v 8))))
          (else (missing)))))
