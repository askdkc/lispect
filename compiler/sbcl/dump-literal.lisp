; SBCL 2.6.11 src/compiler/dump.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS. Table numbers
; are allocated in FOP execution order. Save containers before their
; elements to preserve cycles and shared tails across a group.
(defun fw-new ((out node) (seen node)) node
  (add (two "fasl-output" out seen) (iv-num 0)))
(defun fw-add ((file node) (record node)) unit
  (each record (lambda ((v node)) unit (push! (at file 0) v))))
(defun fw-op ((file node) (opcode i64) (operand i64)) unit
  (push! (at file 0) (iv-num opcode))
  (when (>= operand 0) (dv-write (at file 0) operand) (progn0)))
(defun fw-terminate ((file node) (n i64) (dotted bool)) unit
  (let ((opcode (if dotted 144 128)))
    (if (< n 16) (fw-op file (+ opcode n) -1) (fw-op file opcode (- n 16)))))
(defun fw-reserve ((s node) (file node) (v node)) node
  (let ((id (iv-num (pos (at file 2)))))
    (move (at file 2) (+ (pos id) 1))
    (when (found v) (cf-hash-set s (at file 1) v id) (progn0)) id))
(defun fw-name ((s node) (file node) (opcode i64) (text str) (pkg node)) unit
  (let* ((record (tf-dump (dl-text text))) (base (= (get record 0) "100"))
         (field (fp-varint-read record 1)) (n (pos (at field 0))))
    (fw-op file opcode (+ (* 2 n) (if base 1 0)))
    (when (found pkg) (dv-write (at file 0) (pos pkg)) (progn0))
    (fold (i (pos (at field 1)) (size record)) (k 0) (push! (at file 0) (at record i)) k)
    (progn0)))
(defun fw-package ((s node) (file node) (pkg node)) node
  (let ((id (cf-hash-value s (at file 1) pkg)))
    (if (found id) id
      (progn (fw-op file 83 -1)
             (fw-add file (dv-string-octets (dialect-upper (ci-name pkg))))
             (fw-reserve s file pkg)))))
(defun fw-symbol ((s node) (file node) (x node)) unit
  (let ((home (get x 2)) (name (cs-spelling x)))
    (cond ((= home "common-lisp") (fw-name s file 77 name (missing)))
          ((= home "keyword") (fw-name s file 78 name (missing)))
          ((= home "") (fw-name s file 80 name (missing)))
          (else
           (let ((pkg (ci-package s home)))
             (if (found pkg) (fw-name s file 79 name (fw-package s file pkg))
               (progn (ci-error s "package-error" home) (progn0))))))
    (when (ci-ok s) (fw-reserve s file x) (progn0))))
(defun fw-container ((s node) (file node) (x node) (work node)) unit
  (let* ((pair (ci-pair x)) (n (if pair 2 (size x))))
    (fold (i 0 n) (k 0) (fw-op file 2 -1) k)
    (if pair (fw-terminate file 1 true) (fw-op file 92 n))
    (fw-op file 5 -1)
    (let ((id (fw-reserve s file x)))
      (fold (i 0 n) (k 0)
        (let* ((j (- (- n i) 1)) (opcode (if pair (+ 11 j) 13))
               (patch (add (two "patch" id (iv-num (if pair 0 j))) (iv-num opcode))))
          (set-at! work 0 (dl-pair (one "dump" (at x j)) (dl-pair patch (at work 0))))) k)
      (progn0))))
(defun fw-literal ((s node) (file node) (root node) (extra (fn (node node) unit))) node
  (let ((work (dl-box (ci-one (one "dump" root)))))
    (while (and (ci-more work) (ci-budget s))
      (let* ((job (ci-pop work)) (x (at job 0)) (kind (tag x)))
        (cond ((= (tag job) "patch") (fw-op file (pos (at job 2)) (pos x))
               (dv-write (at file 0) (pos (at job 1))) (progn0))
              ((ci-null x) (fw-op file 2 -1))
              ((= kind "t") (fw-op file 3 -1))
              ((dl-numeric? x)
               (fw-add file (if (> (nf-float-code x) 0) (nf-dump-float x) (nf-dump-exact x))))
              ((= kind "char") (fw-add file (tf-dump x)))
              (else
               (let ((known (cf-hash-value s (at file 1) x)))
                 (cond ((found known) (fw-op file 4 (pos known)))
                       ((= kind "sym") (fw-symbol s file x))
                       ((= kind "pkg") (fw-op file 4 (pos (fw-package s file x))))
                       ((or (ci-pair x) (= kind "vector")) (fw-container s file x work))
                       ((= kind "text")
                        (fw-add file (tf-dump x)) (fw-op file 5 -1) (fw-reserve s file x) (progn0))
                       (else (funcall extra file x))))))))
    (node "values")))
(defun fw-close ((file node)) node
  (fw-op file 64 (pos (at file 2))) (at file 0))
