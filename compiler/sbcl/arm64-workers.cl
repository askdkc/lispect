; Called after LOAD-OR-CLOAD-XCOMPILER and before COMPILE-COLD-SBCL.
; SBCL 2.6.11, src/cold/shared.lisp. See compiler/sbcl/COPYING.
(in-package "SB-COLD")
; Host side of src/cold/shared.lisp. Fork, wait and exit are supplied by
; the opt-in Darwin source host. The upstream loop owns UNWIND-PROTECT.
; Enter the adapters only once the upstream target policy exists.
(defun lispect-prepare-workers ()
  (let ((reader (copy-readtable nil)))
    (funcall *in-target-compilation-mode-fn*
      (lambda ()
        (let ((*readtable* reader))
          (load "obj/lispect/arm64-target-adapter.cl")
          (load "obj/lispect/arm64-read-adapter.cl"))))))
(load "obj/lispect/arm64-worker-replay.cl")
(defvar *lispect-joined-prefix* nil)
(defmacro with-subprocesses (&rest body)
  `(progn
     (lispect-prepare-workers)
     (let ((*stems-and-flags*
             (if *lispect-joined-prefix*
                 (lispect-replay-joined-prefix *lispect-joined-prefix*)
                 *stems-and-flags*)))
       ,@body)))
(setq *make-host-parallelism* (cons nil (lispect-worker-limit)))
; Observe the completed rename in COMPILE-STEM. Effect-only passes in
; the parent have no object and must never produce a receipt.
(let ((original (symbol-function 'target-compile-stem))
      (log *error-output*))
  (setf (symbol-function 'target-compile-stem)
        (lambda (stem flags)
          (if *compile-for-effect-only*
              (funcall original stem flags)
              (let ((object (stem-object-path stem flags :target-compile)))
                (multiple-value-prog1 (funcall original stem flags)
                  (unless (probe-file object)
                    (error "Missing XC object ~A" object))
                  (format log "~&XC-PUBLISHED ~D ~S ~S~%" (getpid)
                          (stem-source-path stem) object)
                  (finish-output log)))))))
