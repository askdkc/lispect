; SBCL 2.6.11 src/{compiler/dump,code/load}.lisp. CMUCL,
; Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The data-only group interface does not dispatch functions, evaluate
; forms, map code or alter the ordinary LPCF LOAD path.
(defun fg-install ((s node)) unit
  (xm-private s "lispect-sb" "fasl-group" "dump-literal-group load-literal-group check-target-fasl-header")
  (xm-private s "sb-fasl" "fasl-group" "compute-features-affecting-fasl-format"))
(defun fg-target-features ((s node)) str
  (fh-features (add (two "args" (ci-keyword s "gencgc") (ci-keyword s "sb-thread")) (ci-keyword s "sb-unicode"))))
(defun fg-specialized ((s node) (file node) (v node)) unit
  (cond ((and (ca-vector-view? v) (not (ca-view? v)) (sa-packed-storage? (at v 1)))
         (fw-add file (sa-dump-storage (at v 1)))
         (fw-op file 5 -1) (fw-reserve s file v) (progn0))
        (else (ci-unsupported s (cat "literal FOP writer for " (tag v))) (progn0))))
(defun fg-dump-literal ((s node) (x node) (where str)) node
  (let* ((header (fh-header (ci-quote-text where) "2.6.11" (fg-target-features s)))
         (file (fw-new header (cf-hash-create s (node "args") "eq"))))
    (fw-literal s file x (lambda ((f node) (v node)) unit (fg-specialized s f v)))
    (if (not (ci-ok s)) (ci-nil)
      (progn (fw-op file 1 -1) (fw-reserve s file (missing))
             (ca-convert s "(unsigned-byte 8)" (fw-close file))))))
(defun fg-spec-vector ((s node) (input node)) node
  (let* ((src (at input 0)) (p (at input 1)) (start (- (pos p) 1)) (n (fg-var s input)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (>= (pos p) (size src)) (>= (pos n) (ca-size-limit)))
           (ci-error s "invalid-fasl" "specialized vector bounds"))
          (else
           (let ((kind (pos (at src (pos p)))))
             (if (not (sb_lane_tag kind)) (ci-unsupported s "specialized FOP element type")
               (let ((end (+ (pos p) 1 (nf-byte-count kind (pos n)))))
                 (if (> end (size src)) (ci-error s "end-of-file" "truncated specialized vector")
                   (let ((store (sa-load-storage s (fg-slice src start end))))
                     (move p end) (two "array" (one "vector" n) store))))))))))
(defun fg-extension ((s node) (input node) (op i64)) unit
  (cond ((and (>= op 77) (<= op 84)) (fg-symbol-op s input op))
        ((= op 43) (fg-push input (fg-spec-vector s input)))
        (else (ci-unsupported s (cat "non-literal FOP " (decimal op))) (progn0))))
(defun fg-group ((s node) (x node) (check bool)) node
  (let* ((data (cf-sequence s x)) (cursor (iv-num 0)))
    (if (not (and (ci-ok s) (fc-bytes? data))) (ci-type-error s "FASL octet vector")
      (let ((meta (fh-read s data cursor "2.6.11" (fg-target-features s))))
        (cond ((not (ci-ok s)) (ci-nil))
              (check (add (two "values" (at meta 0) (ca-convert s "(unsigned-byte 8)" (at meta 1))) cursor))
              (else
               (let* ((input (fg-input data cursor))
                      (table (fg-read s input (lambda ((state node) (op i64)) unit (fg-extension s state op)))))
                 (cond ((not (ci-ok s)) (ci-nil))
                       ((/= (pos cursor) (size data)) (ci-error s "invalid-fasl" "trailing FASL data"))
                       (else (two "values" (if (= (size table) 0) (ci-nil) (at table (- (size table) 1)))
                                   (dl-vector table)))))))))))
(defun fg-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((and (= op "dump-literal-group") (or (= n 1) (and (= n 2) (= (tag y) "text"))))
         (fg-dump-literal s x (if (= n 1) "memory" (get y 0))))
        ((and (= op "load-literal-group") (= n 1)) (fg-group s x false))
        ((and (= op "check-target-fasl-header") (= n 1)) (fg-group s x true))
        ((and (= op "compute-features-affecting-fasl-format") (= n 0))
         (dl-text (fh-features (ci-pack s (ci-var s "*features*")))))
        (else (ci-bad s op))))
