; SBCL 2.6.11 src/code/cross-misc.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; MAKE-SYSTEM-HASH-TABLE strips only the cross-host options. Preserve
; the original plist and the order of the remaining keyword arguments.
(defun xm-hash-options ((s node) (args node)) node
  (let ((out (node "args")) (removed (node "seen"))
        (custom (dl-truth (ci-opt args 0 "hash-function" (ci-nil)))))
    (when (/= (rem (size args) 2) 0) (ci-bad s "make-system-hash-table") (progn0))
    (when (and custom (/= (ci-key (ci-opt args 0 "test" (ci-nil))) "eq"))
      (ci-error s "error" "cross hash function requires EQ") (progn0))
    (fold (i 0 (/ (size args) 2)) (k 0)
      (let* ((j (* 2 i)) (key (at args j)) (name (ci-kw key)))
        (if (and (or (ci-has " weakness synchronized " name) (and custom (= name "hash-function")))
                 (not (found (lookup removed name))))
          (put removed name)
          (progn (push! out key) (push! out (at args (+ j 1))))) 0))
    out))
(defun xm-alist ((s node) (table node)) node
  (if (/= (tag table) "hash") (ci-type-error s "%hash-table-alist")
    (let ((out (dl-box (ci-nil))))
      (each (at table 0) (lambda ((bucket node)) unit
        (each bucket (lambda ((entry node)) unit
          (when (and (found (at entry 0)) (ci-budget s))
            (dl-store out (dl-pair (dl-pair (at entry 1) (at entry 0)) (at out 0))))))))
      (at out 0))))
(defun xm-range ((s node) (op str) (lo node) (x node) (hi node)) node
  (cond ((and (= op "check-range<=") (not (sx-fixnum? x))) (ci-nil))
        ((not (and (dl-real? lo) (dl-real? x) (dl-real? hi))) (ci-type-error s op))
        (else
          (dl-bool (and (cn-bound? x lo true (ci-has " range<= range<=< check-range<= " op))
                        (cn-bound? x hi false (ci-has " range<= range<<= check-range<= " op)))))))
; VECTOR-SAP is a cross-host wrapper around a UB8 vector. No address
; into a moving heap escapes. Check the entire store before changing bytes.
(defun xm-sap-store ((s node) (n i64) (index node) (value node) (width i64)
                     (write (fn (i64 i64) unit))) node
  (cond ((not (and (integer? (tag index)) (>= (pos index) 0) (<= (pos index) (- n width))
                   (dl-number? value))) (ci-type-error s "assembler octet store"))
        (else
          (let ((word (cn-low-word value)))
            (fold (j 0 width) (k 0)
              (funcall write (+ (pos index) j) (logand (shr word (* 8 j)) 255)) 0)
            value))))
(defun xm-lambda ((cl (fn (str) node)) (form node)) node
  (if (= (ci-key (ci-car form)) "sb-int::named-lambda")
    (dl-pair (funcall cl "lambda") (ci-cdr (ci-cdr form))) form))
(defun xm-rest-form ((s node) (cl (fn (str) node)) (spec node) (body node)) node
  (let* ((binding (ci-car spec)) (var (ci-car binding)) (seq (ci-first spec 1))
         (start (ci-first spec 2)) (end (ci-first spec 3)))
    (if (or (not (ci-null (ci-first binding 1)))
            (and (ci-pair (ci-cdr (ci-cdr spec))) (/= (tag start) "0")))
      (ci-bad s "cross do-rest-arg")
      (let ((params (if (ci-null end) (ci-two var seq) (dl-pair var (ci-two seq end)))))
        (dl-pair (funcall cl "dolist") (dl-pair params body))))))
(defun xm-expand ((s node) (cl (fn (str) node)) (op str) (args node)) node
  (let ((a (ci-car args)) (b (ci-first args 1)) (body (ci-cdr args)))
    (cond ((= op "named-lambda") (ci-two (funcall cl "function") (dl-pair (funcall cl "lambda") body)))
          ((= op "truly-the") (dl-pair (funcall cl "the") args))
          ((= op "the*") (dl-pair (funcall cl "the") (ci-two (ci-car a) b)))
          ((= op "define-thread-local") (dl-pair (funcall cl "defvar") args))
          ((= op "with-single-package-locked-error")
           (dl-pair (funcall cl "progn") (dl-pair (ci-first a 1) body)))
          ((= op "with-source-form") b)
          ((= op "tokens") a)
          ((= op "do-rest-arg") (xm-rest-form s cl a body))
          ((= op "%with-output-to-string") (dl-pair (funcall cl "with-output-to-string") args))
          ((= op "%primitive")
           (if (= (ci-key a) "print")
             (dl-pair (funcall cl "format") (dl-pair (node "t") (ci-two (dl-text "~A~%") b)))
             (ci-bad s "unknown host primitive")))
          ((ci-has " with-system-mutex barrier " op) (dl-pair (funcall cl "progn") body))
          (else (ci-bad s op)))))
