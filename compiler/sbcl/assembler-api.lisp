; SBCL src/assembly/assemfile.lisp and src/compiler/generic/genesis.lisp.
; The cold loader takes explicit target addresses. They are never used
; as host pointers. Ordinary LOAD continues to reject FOP 22.
(defun ma64-write ((s node) (names node)) node
  (let* ((out (fh-header "\"src/assembly/master.lisp\"" "2.6.11" (fg-target-features s)))
         (file (fw-new out (cf-hash-create s (node "args") "eq"))) (assembly (ma64-assemble s names)))
    (when (ci-ok s) (ma64-dump s file assembly) (progn0))
    (if (ci-ok s) (ca-convert s "(unsigned-byte 8)" (fw-close file)) (ci-nil))))
(defun ma64-call ((s node) (op str) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "assemble-runtime-routine") (= n 1)) (tr64-assemble s (ci-name x)))
        ((and (= op "dump-runtime-routines") (= n 0)) (ma64-write s (ma64-names)))
        ((and (= op "load-cold-routines") (= n 3) (sx-fixnum? y) (= (tag z) "hash"))
         (let ((bytes0 (cf-sequence s x)))
           (if (not (and (ci-ok s) (fc-bytes? bytes0))) (ci-type-error s "assembler FASL octets")
             (let ((image (ma64-read s bytes0 (pos y)
                            (lambda ((name node)) node (cf-hash-value s z name)))))
               (if (not (ci-ok s)) (ci-nil)
                 (let ((entries (node "list")))
                   (each (at image 1) (lambda ((item node)) unit
                     (push! entries (dl-pair (at item 0) (at item 1)))))
                   (add (two "values" (ca-convert s "(unsigned-byte 8)" (at image 0))
                             (dl-suffix entries 0)) (at image 2))))))))
        (else (ci-bad s op))))
