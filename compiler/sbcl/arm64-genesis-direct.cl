; Use this in a private SB-COLD session with the host prerequisites
; loaded. Follow make-genesis-2.lisp through HOST-CLOAD-STEM only.
; SBCL 2.6.11. See compiler/sbcl/COPYING and CREDITS.
(in-package "SB-COLD")
(defun lispect-load-genesis (mode)
  ; MAKE-COLD-LAYOUT must see the macro when compiling, not just at run time.
  (assert (macro-function 'sb-vm::id-bits-offset))
  (let ((*host-obj-prefix* "obj/lispect/host/"))
    (load "tools-for-build/corefile.lisp" :verbose nil)
    (with-math-journal
      (ecase mode
        (:source (in-host-compilation-mode
                  (lambda () (load "src/compiler/generic/genesis.lisp"))))
        (:compile (host-cload-stem "src/compiler/generic/genesis" nil))
        (:reload (host-load-stem "src/compiler/generic/genesis" nil))))
    (assert (compiled-function-p #'genesis))
    (assert (compiled-function-p #'sb-fasl::cold-load))
    (assert (eq (svref sb-fasl::**fop-funs** 100) #'sb-fasl::cold-fop-base-string))
    t))

; Same target ordering and object paths as make-genesis-2.lisp. Exercise
; completed stage-4 groups without writing a core or touching build outputs.
(defun lispect-genesis-inputs (prefix count)
  (check-type count (integer 1 *))
  (let ((*target-obj-prefix* prefix)
        (*stems-and-flags* nil)
        (objects nil))
    (do-stems-and-flags (stem flags 2)
      (unless (member :not-target flags)
        (let ((path (stem-object-path stem flags :target-compile)))
          (unless (probe-file path)
            (error "Missing cold load input ~A" path))
          (push path objects)
          (when (zerop (decf count))
            (return-from lispect-genesis-inputs (nreverse objects))))))
    (error "Requested ~D more targets than the build order contains" count)))

; Header-only GENESIS leaves FDEFN-FUN zero instead of target NIL. Use
; real core initialization, returning after the requested COLD-LOAD,
; before finalization or writing a partial core. Use a private host.
(defun lispect-cold-load-prefix (prefix count descriptions tls-init &optional checkpoint)
  (let ((objects (lispect-genesis-inputs prefix count))
        (sb-fasl::*genesis-tls-counter* sb-vm::primitive-thread-object-length)
        (sb-fasl::*package-id-count* sb-impl::+last-stable-package-id+)
        (sb-fasl::*uninterned-symbol-table* (make-hash-table :test #'equal))
        (sb-fasl::*dsd-index-cache* nil)
        (sb-fasl::*funaddr-range-table* nil)
        (original (symbol-function 'sb-fasl::cold-load))
        (done (gensym)))
    (assert (compiled-function-p #'sb-vm:fixup-code-object))
    (assert (eq (svref sb-fasl::**fop-funs** 22) #'sb-fasl::cold-fop-assembler-code))
    (let ((pending objects))
      (unwind-protect
           (progn
             (setf (symbol-function 'sb-fasl::cold-load)
                   (lambda (path verbose tracep)
                     (assert (equal path (first pending)))
                     (funcall original path verbose tracep)
                     (pop pending)
                     (unless pending
                       (when checkpoint (funcall checkpoint objects))
                       (throw done (list count path)))))
             (progv '(sb-fasl::*vacuous-slot-table*) nil
               (catch done
                 (genesis :object-file-names objects :verbose t
                        :tls-init tls-init :defstruct-descriptions descriptions
                        :core-file-name "obj/lispect/prefix-only.core")
                 (error "GENESIS returned before the last input"))))
        (setf (symbol-function 'sb-fasl::cold-load) original)))))
