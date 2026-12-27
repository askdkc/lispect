; Native Lispect units using the SBCL ARM64 entry convention. Retain
; ordinary unit metadata for cached closures and serialization. Only
; compiler-owned or fully verified code reaches these entry points.
(defun ab-literal ((f node) (ir node)) node
  (if (and (ci-null (ci-car (at f 1))) (= (tag ir) "sequence") (= (size ir) 1)
           (= (get ir 0) "constant") (= (size (at ir 0)) 1) (sx-fixnum? (at (at ir 0) 0)))
    (at (at ir 0) 0) (missing)))
(defun ab-link-unit ((s node) (data node) (value node)) node
  (cond ((not (ci-ok s)) (missing))
        ((not (ab-fixnum-code? data value)) (ci-error s "error" "unexpected ARM64 fixnum leaf") (missing))
        (else
         (let* ((text (cat "; SBCL ARM64 fixnum leaf " (tag value)))
                (words (ab-link s data false))
                (entry (sn-link-code text words)))
           (if (= (tag entry) "machine-code")
             (progn (move (at s 44) (+ 1 (pos (at s 44))))
                    (add (add (add (two "unit" entry (node "args")) (node "fragments"))
                              (node words)) (node text)))
             (progn (ci-error s "error" (tag entry)) (missing)))))))
(defun ab-native-unit ((s node) (value node)) node
  (let ((packet (tr-assemble s value)))
    (if (ci-ok s) (ab-link-unit s (ca-view-sequence s (at (at packet 0) 2)) value) (missing))))
(defun ab-thaw ((s node) (data node)) node
  (let* ((pending (fl-read s data "2.6.11" (fg-target-features s)
                    (lambda ((input node) (op i64)) unit (fg-extension s input op))))
         (code (node "code")))
    (when (ci-ok s)
      (each pending (lambda ((entry node)) unit
        (when (ci-ok s)
          (let ((unit0 (ab-link-unit s (at entry 1) (at entry 0))))
            (when (ci-ok s) (push! code (one "load-component" unit0))))))))
    (if (ci-ok s) code (ci-nil))))

(defun ab-argument ((s node) (f node) (ir node)) node
  (let* ((params (ci-car (at f 1))) (arg (ci-car params)) (body (ci-cdr (at f 1))))
    (if (and (= (tag arg) "sym") (not (ci-keyword? arg)) (ci-null (ci-cdr params))
             (not (begins (ci-name arg) "&")) (ci-pair body) (ci-null (ci-cdr body))
             (se-eq (ci-car body) arg) (= (tag ir) "sequence") (= (size ir) 1)
             (= (get ir 0) "variable") (se-eq (at (at ir 0) 0) arg)
             (not (found (ci-get (at s 12) (ci-key arg))))
             (not (found (ci-get (at s 21) (cat "constant:" (ci-key arg))))))
      arg (missing))))
(defun ab-unary-unit ((s node) (param node)) node
  (let* ((form (dl-pair (ci-cl-symbol s "lambda") (ci-two (ci-one param) param)))
         (packet (tx-assemble s form)) (words (node "words"))
         (f (add (add (two "entry" (ci-nil) (ci-nil)) (ci-nil)) words)))
    (when (ci-ok s) (ab-unary-entry s (ca-view-sequence s (at (at packet 0) 2)) f))
    (if (not (ci-ok s)) (missing)
      (let* ((text "; SBCL ARM64 unary argument") (code (cat "// lispect-arm64-v1\n" (join words "\n")))
             (entry (sn-link-code text code)) (pool (one "args" (one "sbcl-argument" param))))
        (if (= (tag entry) "machine-code")
          (progn (move (at s 44) (+ 1 (pos (at s 44))))
                 (add (add (add (two "unit" entry pool) (node "fragments")) (node code)) (node text)))
          (progn (ci-error s "error" (tag entry)) (missing)))))))

; The unary entry needs the bound argument as P_SB_RUN's second root.
; Its immutable pool holds only the variable name, never the current
; argument or a pointer borrowed from the caller's lexical frame.
(defun ab-input ((s node) (env node) (pool node)) node
  (if (not (and (= (size pool) 1) (= (get pool 0) "sbcl-argument"))) pool
    (let* ((marker (at pool 0)) (name (ci-arg marker 0))
           (cell (if (= (tag name) "sym") (ci-cell s env (ci-key name)) (missing))))
      (if (and (found cell) (> (size cell) 0) (found (at cell 0))) (at cell 0)
        (ci-error s "error" "missing native entry parameter")))))
