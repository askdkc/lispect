; Bind the target versions without exposing host pointers or invoking a
; host Lisp compiler. The compiler and function dispatcher share the index.
(defun mc-install ((s node)) unit
  (let ((kernel (ci-package s "sb-kernel")) (vm (ci-package s "sb-vm")) (classes (mc-arm64)))
    (ci-put (at s 21) "modular-classes" classes)
    (each classes (lambda ((class node)) unit
      (each (at class 1) (lambda ((bucket node)) unit
        (each bucket (lambda ((binding node)) unit
          (let ((sym (ci-intern vm (tag binding))))
            (ci-put (at s 18) (ci-key sym) (one "modular" (at binding 0))) (progn0))))))))
    (each (read-all "shift-towards-start shift-towards-end get-lisp-obj-address")
      (lambda ((name node)) unit
        (ci-put (at s 18) (ci-key (ci-export-name kernel (tag name))) (one "modular-shift" name)) (progn0)))
    (each (read-all "ash-left-mod64 ash-left-modfx")
      (lambda ((name node)) unit
        (ci-put (at s 18) (ci-key (ci-intern vm (tag name))) (one "modular-shift" name)) (progn0)))))
(defun mc-call ((s node) (info node) (n i64) (x node) (y node)) node
  (cond ((/= n (pos (at info 3))) (ci-bad s (get info 0)))
        ((not (and (dl-number? x) (or (= n 1) (dl-number? y)))) (ci-type-error s (get info 0)))
        (else (sx-integer (mc-eval info x y)))))
(defun mc-shift-call ((s node) (op str) (n i64) (x node) (y node)) node
  (cond ((= op "get-lisp-obj-address") (if (= n 1) (mc-immediate s x) (ci-bad s op)))
        ((/= n 2) (ci-bad s op))
        ((begins op "ash-left-") (mc-ash s x y (= op "ash-left-modfx")))
        ((not (and (sa-element-fits? "(unsigned-byte 64)" x) (sx-fixnum? y))) (ci-type-error s op))
        (else (shx-unsigned-word (mc-shift (cn-low-word x) (pos y) (= op "shift-towards-start"))))))
; A lexical function or macro of the same name must retain its own call.
(defun mc-fold ((s node) (env node) (operator node) (args node) (depth i64)) node
  (let* ((entry (ci-get (at s 18) (ci-key operator))) (x (ci-car args)) (y (ci-first args 1)))
    (if (and (= (tag entry) "modular") (dl-number? x)
             (if (= (get (at entry 0) 3) "1") (ci-null (ci-cdr args))
               (and (dl-number? y) (ci-null (ci-cdr (ci-cdr args)))))
             (xb-unshadowed? s env operator))
      (sx-reference "constant" (sx-integer (mc-eval (at entry 0) x y)))
      (sx-combination s env operator args depth))))

(defun sv-define ((s node) (pkg node) (name str) (value node)) unit
  (let ((key (ci-key (ci-export-name pkg name))))
    (ci-global s key (sx-integer value))
    (ci-put (at s 21) (cat "constant:" key) (ci-yes)) (progn0)))
(defun sv-install ((s node)) unit
  (let* ((old (ci-package s "sb-vm")) (vm (if (found old) old (ci-new-pkg s "sb-vm")))
         (ext (ci-package s "sb-ext")) (kernel (ci-package s "sb-kernel"))
         (exact (lambda ((name str) (n i64)) unit (sv-define s kernel name (iv-num n)))))
    (sv-constants (lambda ((name str) (n i64)) unit (sv-define s vm name (iv-num n))))
    (sv-exact-limits exact "single") (sv-exact-limits exact "double")
    (sv-define s ext "most-positive-word" (shx-unsigned-word -1))
    (sv-define s (ci-package s "sb-bignum") "maximum-bignum-length" (iv-num 4294967295))
    ; WORD and SIGNED-WORD are external in SB-VM but homed in SB-EXT.
    (each (read-all "word signed-word") (lambda ((name node)) unit
      (let ((sym (ci-export-name ext (tag name))))
        (ci-put (at vm 1) (cat "=" (tag name)) sym)
        (ci-put (at vm 1) (cat "." (tag name)) sym) (progn0))))))
