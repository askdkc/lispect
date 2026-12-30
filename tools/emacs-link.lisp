; Five high-level inputs accompany the typed modules. Feed the scalar
; instructions and checked ABI definitions straight to the two encoders.
(defun eb-port-operation ((env node) (op str) (src str) (data str)) str
  (let ((cmd (two (eb-tool env "core") (node op) (node src))))
    (when (and (eb-flag env "project") (not (eb-flag env "adopt-export"))
                 (eb-file (eb-in env "runtime" "memory.lisp")))
      (put cmd (eb-val env "runtime")))
    (eb-run cmd data)))
(defun eb-abi ((files node)) str
  (let ((header "(native-module 1)\n") (out (node "")))
    (each files (lambda ((path node)) unit
      (let ((text (read-file (tag path))))
        (require (begins text header) (cat "Invalid native ABI file: " (tag path)))
        (put out (eb-tail text (bytes header))))))
    (cat header (join out "\n"))))
(defun eb-lower-port ((env node) (op str) (lp node) (abi node)) str
  (if (= (size abi) 0)
    (eb-port-operation env op (if (= (size lp) 0) "-" (get lp 0)) "")
    (let ((body (node "")))
      (each lp (lambda ((path node)) unit (put body (read-file (tag path)))))
      ; Separate the scalar and ABI streams even for an older project
      ; whose last declaration did not have a newline marker.
      (cat3 (eb-run (two (eb-tool env "core") (node op) (node "-")) (join body "\n")) "\n"
            (eb-run (one (eb-tool env "unit") (node "-")) (eb-abi abi))))))
(defun eb-build-port ((env node) (op str) (name str) (lp node) (abi node)) unit
  (let ((inputs (node ""))
        (out (eb-in env "objects" (cat3 "core/" name ".o"))))
    (put inputs op)
    (put inputs (eb-val env "tool-object")) (put inputs (eb-val env "tool-core"))
    (if (= (size abi) 0)
      (when (and (eb-flag env "project") (not (eb-flag env "adopt-export"))
                 (eb-file (eb-in env "runtime" "memory.lisp")))
        (put inputs (eb-sha (eb-in env "runtime" "memory.lisp")))
        (unless (= op "assembly") (put inputs (eb-sha (eb-in env "runtime" "emacs.lisp")))))
      (put inputs (eb-val env "tool-unit")))
    (each lp (lambda ((p node)) unit (put inputs (eb-sha (tag p)))))
    (each abi (lambda ((p node)) unit (put inputs (eb-sha (tag p)))))
    (let ((key (eb-hash (join inputs "\n"))))
      (unless (ea-check-object env out key false)
        (let ((cmd (two (eb-tool env "object") (node (if (= (size abi) 0) "--asm" "--port")) (node "-"))))
          (put cmd out) (eb-unlink out)
          (eb-run cmd (eb-lower-port env op lp abi))
          (ea-commit-object env out key))))))
(defun eb-ports ((env node)) unit
  (eb-build-port env "assembly" "core" (one "" (node (eb-in env "native" "core.lisp"))) (node ""))
  (eb-build-port env "posix-assembly" "lispect-posix"
    (one "" (node (eb-in env "native" "posix.lisp"))) (node ""))
  (eb-build-port env "emacs-base" "lispect-port" (node "") (node ""))
  (eb-build-port env "sort-ir" "lispect-sort"
    (one "" (node (eb-in env "runtime" "timsort.lisp")))
    (one "" (node (eb-in env "runtime" "sort-abi.lisp"))))
  (eb-build-port env "defun-ir" "lispect-primitives"
    (add (two "" (node (eb-in env "runtime" "primitives.lisp"))
                 (node (eb-in env "native" "primitives.lisp")))
         (node (eb-in env "runtime" "closure.lisp")))
    (two "" (node (eb-in env "runtime" "defun-abi.lisp"))
            (node (eb-in env "runtime" "closure-abi.lisp")))))
(defun eb-objects ((env node) (units node) (group str)) node
  (let ((out (node "")))
    (each units (lambda ((u node)) unit
      (when (begins (tag u) group) (put out (eb-in env "objects" (tag u))))))
    out))
(defun eb-link-all ((env node) (units node)) unit
  (each (ea-link-plans env units) (lambda ((plan node)) unit
    (let ((out (eb-in env "bin" (tag plan))) (key (get plan 0)))
      (unless (eb-hit out key)
        (unless (eb-hit out (get plan 2))
          (eb-unlink out)
          (eb-run (two (eb-tool env "link") (node "-") (node out)) (get plan 1)))
        (eb-commit out key))))))
(defun eb-native ((env node) (units node)) unit
  (eb-set env "bin" (eb-in env "work" "bin"))
  (eb-mkdir (eb-val env "bin"))
  (ed-stage env)
  (eb-build-units env units)
  (eb-ports env)
  (eb-link-all env units))
