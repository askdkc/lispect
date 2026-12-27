; SBCL 2.6.11 src/compiler/{dump,debug-dump}.lisp and src/code/load.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; COMPILED-DEBUG-INFO uses the stable layout FOP #x6D. The trailing
; SIMPLE-FUN metadata occupies four inline slots for each entry.
(defun fd-save ((s node) (file node) (keep bool)) node
  (fw-op file (if keep 5 1) -1) (fw-reserve s file (missing)))
(defun fd-spec ((file node) (data node)) unit
  (fw-add file (nf-dump-vector 157 (size data) (lambda ((i i64)) i64 (pos (at data i))))))
(defun fd-debug ((s node) (file node) (name node) (pkg node) (map0 node) (contexts node)
                 (headers node) (dump (fn (node) unit))) unit
  (funcall dump name)
  (fw-op file 2 -1) (fw-op file 2 -1)
  (fw-op file 4 (pos (fw-package s file pkg)))
  (fd-spec file map0)
  (funcall dump contexts)
  (each headers (lambda ((value node)) unit (when (ci-ok s) (funcall dump value))))
  (fw-op file 109 -1)
  (fw-op file 48 (+ 7 (size headers)))
  (fd-save s file true) (progn0))
(defun fd-load-code ((s node) (file node) (data node) (boxed i64) (count i64)
                     (fix node) (dump (fn (node) unit))) node
  (each fix (lambda ((v node)) unit (when (ci-ok s) (funcall dump v))))
  (if (not (ci-ok s)) (ci-nil)
    (let ((record (fc-dump s data boxed false (size fix) count)))
      (if (not (ci-ok s)) (ci-nil)
        (progn (fw-add file record) (fd-save s file false))))))
(defun fd-entry ((s node) (file node) (code node) (index i64)) node
  (fw-op file 4 (pos code))
  (fw-op file 21 index)
  (fd-save s file false))
(defun fd-toplevel ((file node) (entry node)) unit
  (fw-op file 4 (pos entry)) (fw-op file 56 0))
(defun fd-alter ((file node) (code node) (index node) (entry node)) unit
  (fw-op file 4 (pos code)) (fw-op file 4 (pos entry)) (fw-op file 20 (pos index)))
(defun fd-constant ((s node) (file node) (item node) (index i64) (named node)
                    (dump (fn (node) unit))) unit
  (cond ((ir-kind? item "sb-kernel::constant")
         (if (= (ci-key (at item 3)) "sb-c::.anonymous.") (funcall dump (at item 8))
           (progn (push! named (two "named" (at item 3) (iv-num index))) (fw-op file 66 -1))))
        ((ci-null item) (fw-op file 66 -1))
        ((= (ci-kw (ci-car item)) "load-time-value") (fw-op file 4 (pos (ci-first item 1))))
        ((= (ci-kw (ci-car item)) "fdefinition") (funcall dump (ci-first item 1)) (fw-op file 18 -1))
        ((= (ci-kw (ci-car item)) "known-fun") (funcall dump (ci-first item 1)) (fw-op file 19 -1))
        (else (ci-unsupported s "FASL code constant") (progn0))))
(defun fd-named ((s node) (file node) (code node) (named node) (dump (fn (node) unit))) unit
  (each named (lambda ((entry node)) unit
    (when (ci-ok s)
      (funcall dump (at entry 0)) (fw-op file 4 (pos code)) (fw-op file 121 (pos (at entry 1)))))))
