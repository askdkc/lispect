; Resolve the native heap service overrides in the bootstrap driver's AST.
; Keep host arithmetic, root frames and host allocation as defined upstream.
(defun sb-runtime ((src str)) str
  (let ((out (node ""))
        (drop (read-all "shade scan_values collect p_tag p_size p_at p_set"))
        (rename (read-all "p_join p_push p_retag label_at")))
    (each (read-all src) (lambda ((form node)) unit
      (let ((name (get form 1)))
        (unless (found (lookup drop name))
          (when (= name "program_capacity") (set-at! form 4 (node (decimal (sb-image-capacity)))))
          (when (= name "call_depth_limit") (set-at! form 4 (node "4096")))
          (when (found (lookup rename name))
            (set-at! form 1 (node (cat "host_" (if (begins name "p_") (slice name 2 (bytes name)) name)))))
          (when (= name "append_value")
            (set-at! form 4 (iv-bin "progn" (iv-bin "sb_host_barrier" (node "o") (node "v")) (at form 4))))
          (when (= name "start")
            (let* ((body (at form (- (size form) 1))) (end (- (size body) 1)))
              (require (and (= (head body) "let*") (= (get body end) "0")) "unexpected runtime exit")
              (require (and (= (head (at body (- end 4))) "flush_output")
                            (= (head (at body (- end 3))) "collect")) "unexpected runtime cleanup")
              (set-at! body (- end 3) (one "(" (node "sb_exit_collect")))
              (set-at! body end (iv-bin "progn" (one "(" (node "sb_release")) (iv-num 0)))))
          (when (= name "p_process")
            (set-at! form 4 (iv-bin "progn"
              (iv-bin "when" (iv-binding "sb_managed" (iv-binding "obj" (node "command")))
                (iv-binding "die" (iv-binding "addr" (one "\"" (node "invalid CL command")))))
              (at form 4))))
          (when (= name "p_shownode")
            (set-at! form 4 (iv-bin "progn"
              (iv-bin "when" (iv-binding "sb_managed" (iv-binding "obj" (node "v")))
                (iv-binding "die" (iv-binding "addr" (one "\"" (node "use the CL printer for tagged objects")))))
              (at form 4))))
          (put out (repl-text form))))))
    ; CI-BUCKET and the fused table read must use the same SBCL mixer.
    (each (read-all (read-file "compiler/sbcl/generated.lisp")) (lambda ((form node)) unit
      (when (= (get form 1) "sp-hmix") (set-tag! (at form 1) "sb_hmix") (put out (repl-text form)))))
    (let ((tags (node "")))
      (each (read-all (read-file "compiler/sbcl/arm64.tags")) (lambda ((row node)) unit
        (require (and (= (size row) 2) (integer? (get row 1))
                      (not (found (lookup tags (head row))))) "invalid VM tag table")
        (push! tags (one (head row) (at row 1)))))
      (each (read-all "regions pinning gc objects code lanes layout packed division") (lambda ((name node)) unit
        (each (read-all (read-file (cat3 "runtime/sbcl/" (tag name) ".lisp"))) (lambda ((form node)) unit
          (sb-resolve-tags tags form)
          (put out (repl-text form)))))))
    (join out "\n")))
(defun sb-resolve-tags ((tags node) (form node)) unit
  (cond ((group? form) (each form (lambda ((x node)) unit (sb-resolve-tags tags x))))
        ((begins (tag form) "vm:")
         (let* ((key (slice (tag form) 3 (bytes (tag form)))) (entry (lookup tags key)))
           (require (found entry) (cat "undefined VM tag " key))
           (set-tag! form (get entry 0))))
        (else (progn0))))
