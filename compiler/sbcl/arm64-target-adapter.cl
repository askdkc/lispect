; This file runs only inside the retry child, before the first target
; Lisp source. Do not substitute or rewrite the selected compiler input.
(in-package "COMMON-LISP-USER")
(setf *lispect-target-active* t)
(load "obj/lispect/arm64-adapter.cl")
(in-package "SB-COLD")
(in-host-compilation-mode (lambda ()
                            (load "obj/lispect/refresh.cl")
                            (load "obj/lispect/host-conditions.cl")))
(load "obj/lispect/arm64-host-macros.cl")
; A pre-frame host needs the inherited readers restored and the XC
; literal type cache populated before entering the deep conversion.
(when (and (boundp 'cl-user::*lispect-legacy-host*)
           (symbol-value 'cl-user::*lispect-legacy-host*))
  (in-host-compilation-mode (lambda () (load "obj/lispect/inherited.cl"))))
; Only pre-sequence binaries require the generated DEFTYPE bridge.
(when (and (boundp 'cl-user::*lispect-legacy-sequences*)
           (symbol-value 'cl-user::*lispect-legacy-sequences*))
  (in-host-compilation-mode (lambda () (load "obj/lispect/sequence.cl"))))
(load "obj/lispect/arm64-ir1-inline.cl")
(load "obj/lispect/arm64-host-handlers.cl")
(load "obj/lispect/arm64-blocks.cl")
(load "obj/lispect/arm64-host-loop.cl")
(load "obj/lispect/arm64-literal-types.cl")
(when (and (boundp 'cl-user::*lispect-legacy-subseq*)
           (symbol-value 'cl-user::*lispect-legacy-subseq*))
  (load "obj/lispect/arm64-host-sequences.cl"))
(load "obj/lispect/arm64-reader-tail.cl")
(load "obj/lispect/arm64-translators.cl")
