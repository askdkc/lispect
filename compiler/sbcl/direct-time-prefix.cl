; The ordinary CL image supplies these package bindings. The XC host
; establishes its own SB-UNIX package later in SET-UP-COLD-PACKAGES.
(defpackage "SB-UNIX" (:use "COMMON-LISP") (:export "NANOSLEEP"))
(in-package "LISPECT-XC-PRINT")
(import 'sb-int::defconstant-eqx)
(import '(sb-int::named-let sb-int::proper-list-of-length-p sb-int::with-unique-names
          sb-int::dx-let sb-int::memq sb-int::acond sb-int::awhen sb-int::it
          sb-int::info sb-int::gensymify*))
; The read-time fixnum test in SPLIT-RATIO-FOR-SLEEP runs on the ARM64 host.
(import 'cl:typep "SB-XC")
(export 'cl:typep "SB-XC")
(import 'sb-kernel::internal-time-bits)
(defvar *deadline* nil)
; src/compiler/srctran.lisp when dynamic-extent stack allocation is disabled.
(defmacro unaligned-dx-cons (arg) `(list ,arg))

; SBCL src/runtime/wrap.c. Use the exact binary fraction of the input
; before truncating to nanoseconds. The native boundary takes a timespec.
(defun sb-unix::nanosleep-double (seconds)
  (when (plusp seconds)
    (multiple-value-bind (whole fraction) (truncate (rational seconds))
      (%nanosleep whole (truncate (* fraction 1000000000)))))
  nil)
(defun sb-unix::nanosleep-float (seconds)
  (sb-unix::nanosleep-double seconds))

; SBCL src/code/deadline.lisp. The native CL image signals synchronously.
; Clear the active deadline before running condition handlers.
(defun signal-deadline ()
  (let* ((deadline *deadline*) (seconds (and deadline (deadline-seconds deadline))))
    (setf *deadline* nil)
    (restart-case (error 'deadline-timeout :seconds seconds)
      (defer-deadline (&optional (seconds seconds))
        :report "Defer the deadline for SECONDS more."
        :interactive (lambda () (read-evaluated-form "By how many seconds shall the deadline be deferred?: "))
        (let ((stop (and seconds (seconds-to-internal-time-deadline seconds))))
          (setf *deadline* (and stop (make-deadline stop seconds)))))
      (cancel-deadline ()
        :report "Cancel the deadline and continue."
        (setf *deadline* nil))))
  nil)
