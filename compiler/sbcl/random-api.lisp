; SBCL src/code/random.lisp and src/code/target-random.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun mt-state-vector? ((v node)) bool
  (and (sa-simple-packed? v "(unsigned-byte 32)") (= (size (sa-raw-data v)) 627)))
(defun mt-ready? ((state node)) bool
  (and (mt-state? state) (mt-state-vector? (at state 1))))
(defun mt-from-vector ((s node) (v node)) node
  (if (mt-state-vector? v) (mt-state v) (ci-type-error s "expected a simple 627-element UB32 vector")))
(defun mt-seed-vector ((s node) (v node) (bytesp bool)) node
  (let* ((data (sa-raw-data v)) (n (size data)) (get-word (lambda ((i i64)) i64 (sb-lane-get-raw data i))))
    (cond ((= n 0) (ci-error s "error" "empty random seed"))
          (bytesp (mt-byte-seed n get-word))
          (else (mt-key-seed n get-word)))))
; Keep the existing Darwin entropy input. SBCL OS-RANDOM-SEED asks for
; eight native 32-bit words. Do not silently reuse the default state.
(defun mt-fresh ((s node)) node
  (let* ((cmd (add (add (add (two "/usr/bin/od" (node "-An") (node "-N32")) (node "-tu4")) (node "-v"))
                   (node "/dev/urandom")))
         (reply (run-process cmd "")) (words (read-all (get reply 0))))
    (if (and (= (tag reply) "0") (= (size words) 8)
             (fold (i 0 8) (ok true) (and ok (cn-word32? (at words i) false))))
      (mt-key-seed 8 (lambda ((i i64)) i64 (pos (at words i))))
      (ci-error s "error" "random-state entropy unavailable"))))
(defun mt-make ((s node) (x node) (extended bool)) node
  (cond ((ci-null x)
         (let ((current (ci-var s "*random-state*")))
           (if (mt-ready? current) (mt-copy current)
             (ci-wrong s "make-random-state" current "random-state"))))
        ((mt-ready? x) (mt-copy x))
        ((= (tag x) "t") (mt-fresh s))
        ((not extended) (cf-random-type-error s "make-random-state" x))
        ((and (dl-number? x) (not (dl-neg? (tag x)))) (mt-integer-seed x))
        ((sa-simple-packed? x "(unsigned-byte 8)") (mt-seed-vector s x true))
        ((sa-simple-packed? x "(unsigned-byte 32)") (mt-seed-vector s x false))
        (else (ci-type-error s "seed-random-state"))))
(defun mt-read-state ((s node) (args node)) node
  (let ((vector (ci-opt args 0 "state" (missing))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((= (size args) 0) (mt-seed 5489))
          ((or (not (found vector)) (/= (size args) 2)) (ci-bad s "random-state :state"))
          (else (mt-from-vector s vector)))))
(defun mt-print ((s node) (state node)) str
  (if (and (dl-truth (ci-var s "*print-readably*")) (ci-null (ci-var s "*read-eval*")))
    (progn (ci-error s "print-not-readable" "random-state requires *read-eval*") "")
    (let* ((raw (mt-storage state)) (words (node "words"))
           (size-form (ci-print-rational s (iv-num 627))) (width (ci-print-rational s (iv-num 32))))
      (fold (i 0 627) (k 0)
        (put words (ci-print-rational s (iv-num (sb-lane-get-raw raw i)))) 0)
      (cat4 "#S(CL:RANDOM-STATE :STATE #.(CL:MAKE-ARRAY " size-form
            (cat3 " :ELEMENT-TYPE '(CL:UNSIGNED-BYTE " width ") :INITIAL-CONTENTS '(")
            (cat (join words " ") ")))")))))
; Install the frozen one-slot descriptor during cold initialization.
; This uses the same class, field and layout tables as DEFSTRUCT.
(defun mt-register-structure ((s node) (kernel node)) unit
  (let* ((name (ci-cl-symbol s "random-state"))
         (element (ci-two (ci-cl-symbol s "unsigned-byte") (iv-num 32)))
         (type (dl-pair (ci-cl-symbol s "simple-array") (ci-two element (ci-one (iv-num 627)))))
         (opts (dl-pair (ci-keyword s "type") (dl-pair type (ci-two (ci-keyword s "read-only") (ci-yes)))))
         (init (ci-one (ci-intern kernel "init-random-state")))
         (field (dl-pair (ci-intern kernel "state") (dl-pair init opts)))
         (fields (one "fields" field)))
    (sd-describe s name "" (missing) fields (ci-intern kernel "%%make-random-state"))))
(defun mt-register ((s node)) unit
  (let ((kernel (ci-package s "sb-kernel")))
    (mt-register-structure s kernel)
    (ci-export-name (ci-package s "sb-ext") "seed-random-state")
    (each (read-all "random-chunk big-random-chunk n-random-chunk-bits")
      (lambda ((name node)) unit (ci-export-name kernel (tag name)) (progn0)))
    (ci-global s "sb-kernel::n-random-chunk-bits" (iv-num 32))
    (ci-put (at s 21) "constant:sb-kernel::n-random-chunk-bits" (ci-yes))
    (cf-register s "random" "random make-random-state random-state-p sb-ext::seed-random-state")
    (cf-register s "random-kernel" "sb-kernel::random-chunk sb-kernel::big-random-chunk
      sb-kernel::random-state-state sb-kernel::init-random-state sb-kernel::random-mt19937-update
      sb-kernel::%make-random-state sb-kernel::%%make-random-state")))
(defun mt-kernel ((s node) (op str) (args node) (x node) (y node)) node
  (let ((n (size args)))
    (cond ((= op "sb-kernel::%%make-random-state") (mt-read-state s args))
          ((= op "sb-kernel::init-random-state")
           (cond ((> n 2) (ci-bad s op))
                 ((and (> n 0) (not (cn-word32? x false))) (ci-type-error s op))
                 ((and (not (ci-null y)) (not (mt-state-vector? y))) (ci-type-error s op))
                 (else (mt-init (if (ci-null y) (mt-vector) y) (if (= n 0) 5489 (pos x))))))
          ((/= n 1) (ci-bad s op))
          ((= op "sb-kernel::%make-random-state") (mt-from-vector s x))
          ((= op "sb-kernel::random-mt19937-update")
           (if (mt-state-vector? x) (progn (mt-update (sa-raw-data x)) (node "values")) (ci-type-error s op)))
          ((not (mt-ready? x)) (ci-wrong s op x "random-state"))
          ((= op "sb-kernel::random-state-state") (at x 1))
          ((= op "sb-kernel::random-chunk") (iv-num (mt-chunk x)))
          (else (sx-integer (shx-unsigned-word (mt-big-chunk x)))))))
