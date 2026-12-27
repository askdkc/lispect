; SBCL 2.6.11 src/compiler/dump.lisp FASL-DUMP-COMPONENT and
; FASL-DUMP-TOPLEVEL-LAMBDA-CALL. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS.
(defun fd-object ((s node) (file node) (x node)) unit
  (fw-literal s file x (lambda ((f node) (v node)) unit (fg-specialized s f v))) (progn0))
(defun fd-entries ((s node) (file node) (assembly node) (entries node) (code node) (table node)) unit
  (let ((n (size entries)) (offsets (ci-pack s (at assembly 4))))
    (if (/= n (size offsets)) (progn (ci-bad s "entry count mismatch") (progn0))
      (progn
        (fold (i 0 n) (k 0)
          (when (ci-ok s)
            (let* ((entry (at entries i)) (j (- (- n 1) i)))
              (if (not (ci-eql (at (at entry 2) 2) (at offsets j)))
                (progn (ci-bad s "entry order mismatch") (progn0))
                (progn (cf-hash-set s table entry (fd-entry s file code j)) (progn0))))) k)
        (progn0)))))
(defun fd-component ((s node) (file node) (c node) (assembly node) (table node)) node
  (let* ((ic (at c 13)) (constants (at ic 11)) (boxed (pos (sh-count constants)))
         (debug (dd-component s c assembly)) (entries (ci-pack s (at ic 12)))
         (dump (lambda ((v node)) unit (fd-object s file v))) (named (node "patches")))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (ci-null (at debug 3))) (ci-unsupported s "debug exception locations in external FASL"))
          (else
           (fold (i 4 boxed) (k 0)
             (when (ci-ok s) (fd-constant s file (at (at constants 1) i) i named dump)) k)
           (when (ci-ok s)
             (fd-debug s file (at debug 1) (at debug 4) (ca-view-sequence s (at debug 5))
                       (at debug 6) (at debug 7) dump))
           (let* ((fix (fc-fixups s (at assembly 6) (at assembly 8)))
                  (code (if (ci-ok s)
                          (fd-load-code s file (ca-view-sequence s (at assembly 2)) boxed (size entries) fix dump)
                          (ci-nil))))
             (when (ci-ok s)
               (fd-named s file code named dump)
               (fd-entries s file assembly entries code table))
             code)))))
(defun fd-toplevel-group ((s node) (c node) (assembly node)) node
  (let* ((header (fh-header "\"memory\"" "2.6.11" (fg-target-features s)))
         (file (fw-new header (cf-hash-create s (node "args") "eq")))
         (table (cf-hash-create s (node "args") "eq"))
         (functions (ci-pack s (at c 6))))
    (fd-component s file c assembly table)
    (each functions (lambda ((fun node)) unit
      (when (and (ci-ok s) (= (get fun 9) "16"))
        (let ((handle (cf-hash-value s table (at fun 7))))
          (if (found handle) (fd-toplevel file handle)
            (progn (ci-error s "error" "unregistered toplevel entry") (progn0)))))))
    (if (ci-ok s) (ca-convert s "(unsigned-byte 8)" (fw-close file)) (ci-nil))))
