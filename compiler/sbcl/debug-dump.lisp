; SBCL 2.6.11 src/compiler/{debug-dump,vop}.lisp and src/code/debug-info.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun dd-width ((x node) (signed bool)) i64
  (se-power-ceiling (dt-max 8 (+ (bn-length (sp-words x)) (if signed 1 0)))))
(defun dd-smallest ((items node)) str
  (let ((mode (node "")) (max0 (dl-box (iv-num 0))) (signed (missing)))
    (each items (lambda ((v node)) unit
      (cond ((= (tag mode) "t") (progn0))
            ((= (tag v) "char")
             (cond ((= (tag mode) "number") (set-tag! mode "t"))
                   ((>= (pos (dl-char-code v)) 128) (set-tag! mode "character"))
                   ((not (found mode)) (set-tag! mode "base-char"))
                   (else (progn0))))
            ((and (dl-number? v) (or (not (found mode)) (= (tag mode) "number")))
             (set-tag! mode "number")
             (when (dl-neg? (tag v)) (set-tag! signed "signed"))
             (let ((abs0 (if (dl-neg? (tag v)) (dl-sub (dl-neg v) (iv-num 1)) v)))
               (when (> (dl-cmp abs0 (at max0 0)) 0) (set-at! max0 0 abs0))))
            (else (set-tag! mode "t")))))
    (cond ((not (found mode)) "t")
          ((/= (tag mode) "number") (tag mode))
          (else
           (let ((width (dd-width (at max0 0) (found signed))))
             (if (> width 64) "t"
               (cat3 (if (found signed) "(signed-byte " "(unsigned-byte ") (decimal width) ")")))))))
(defun dd-location ((s node) (tn node)) node
  (cond ((ci-null tn) (ci-nil))
        ((and (tn-valid? tn) (not (ci-null (at tn 16))) (integer? (get tn 17)))
         (iv-num (so-pack (pos (at (at tn 16) 2)) (pos (at tn 17)))))
        (else (ci-type-error s "unallocated debug TN"))))
(defun dd-restart ((s node) (pc node) (x node)) node
  (let ((r (if (ci-pair x) (ci-car x) x)))
    (if (not (ir-kind? r "sb-c::restart-location")) x
      (let ((label (at r 1)) (tn (at r 2)))
        (if (not (and (ir-kind? label "sb-assem::label") (integer? (get label 2)))) (ci-type-error s "restart label")
          (let* ((offset (- (pos (at label 2)) (pos pc)))
                 (value (iv-num (if (ci-null tn) offset (logior (shl offset 6) (pos (at tn 17)))))))
            (if (ci-pair x) (dl-pair value (ci-cdr x)) value)))))))
(defun dd-decode ((v i64)) node
  (two "values" (iv-num (so-pack 0 (logand v 63))) (iv-num (shr v 6))))
(defun dd-type-xref ((entry node)) node
  (let ((ty (at entry 6)) (xref (at entry 7)))
    (cond ((ci-null ty) xref) ((ci-null xref) ty) (else (dl-pair ty xref)))))
(defun dd-headers ((entries node)) node
  (let ((v (node "headers")))
    (fold (i 0 (size entries)) (k 0)
      (let ((entry (at entries (- (- (size entries) i) 1))))
        (push! v (at entry 3)) (push! v (at entry 4))
        (push! v (at entry 5)) (push! v (dd-type-xref entry))) k)
    (dl-vector v)))
(defun dd-kind ((x node)) i64
  (let ((k (ci-kw x)))
    (cond ((ci-null x) 0) ((= k "optional") 1) ((= k "external") 2)
          ((= k "toplevel") 3) ((= k "cleanup") 4) ((= k "more") 5) (else -1))))
(defun dd-var ((s node) (out node) (n i64)) unit
  (if (or (< n 0) (> n 4294967295)) (progn (ci-type-error s "debug varint") (progn0))
    (progn (dv-write out n) (progn0))))
(defun dd-text ((out node) (name str)) unit
  (each (dv-string-octets name) (lambda ((octet node)) unit (push! out octet))))
(defun dd-arg ((s node) (out node) (x node)) unit
  (let ((name (ci-key x)))
    (cond ((integer? (tag x)) (dd-var s out (+ 8 (pos x))))
          ((= name "sb-c::%deleted") (dd-var s out 0))
          ((= name "sb-c::%supplied-p") (dd-var s out 1))
          ((= name "sb-c::%optional") (dd-var s out 2))
          ((= name "sb-c::%rest") (dd-var s out 3))
          ((= name "sb-c::%more") (dd-var s out 4))
          ((= (tag x) "sym")
           (let* ((pkg (get x 2)) (code (cond ((ci-keyword? x) 5) ((= pkg "") 7) (else 6))))
             (dd-var s out code) (dd-text out (cs-spelling x))
             (when (= code 6) (dd-text out (dialect-upper pkg)))))
          (else (ci-type-error s "debug argument") (progn0)))))
(defun dd-context ((s node) (contexts node) (x node)) i64
  (let ((n (fold (i 0 (size contexts)) (id -1)
             (if (and (< id 0) (ci-equal s x (at contexts i))) i id))))
    (if (>= n 0) n (progn (push! contexts x) (- (size contexts) 1)))))
; Convert sequence slots to logical elements before serializing. In
; particular a signed-byte block stream contributes only its low octets.
(defun dd-pack ((s node) (out node) (contexts node) (previous node) (f node)
                (prev-start i64) (start i64) (prev-elsewhere i64) (items (fn (node) node))) unit
  (let* ((same (se-eq (at previous 0) (at f 1))) (kind (dd-kind (at f 2)))
         (args (at f 6)) (returns (at f 7)) (full (not (or (ci-null args) (= (ci-kw args) "minimal"))))
         (style (cond ((= (ci-kw returns) "standard") 0) ((= (ci-kw returns) "fixed") 2) (else 1)))
         (flags (+ (if (ci-null (at f 3)) 0 1) (if (ci-null (at f 4)) 0 2) (if full 4 0)
                   (if (ci-null (at f 5)) 0 8) (if (ci-null (at f 8)) 0 16)
                   (if (ci-null (at f 9)) 0 32) (if same 64 0))))
    (when (< kind 0) (ci-type-error s "debug function kind") (progn0))
    (push! out (iv-num (+ (shl kind 2) (shl style 5)))) (push! out (iv-num flags))
    (unless same
      (set-at! previous 0 (at f 1))
      (dd-var s out (dd-context s contexts (at f 1))))
    (fold (i 3 5) (k 0)
      (unless (ci-null (at f i))
        (let ((v (funcall items (at f i))))
          (dd-var s out (size v))
          (each v (lambda ((b node)) unit (push! out (iv-num (logand (pos b) 255))))))) k)
    (unless (ci-null (at f 5)) (dd-var s out (pos (at f 5))))
    (when full
      (let ((v (funcall items args)))
        (dd-var s out (size v)) (each v (lambda ((x node)) unit (dd-arg s out x)))))
    (when (= style 1)
      (let ((v (funcall items returns)))
        (dd-var s out (size v)) (each v (lambda ((x node)) unit (dd-var s out (pos x))))))
    (unless (ci-null (at f 8)) (dd-var s out (pos (at f 8))))
    (unless (ci-null (at f 9)) (dd-var s out (pos (at f 9))))
    (dd-var s out (- start prev-start))
    (dd-var s out (- (pos (at f 10)) start))
    (dd-var s out (- (pos (at f 11)) prev-elsewhere))))
