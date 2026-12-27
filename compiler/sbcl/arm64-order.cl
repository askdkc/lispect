; Run in SB-COLD after loading the pinned loader.lisp and src/cold/shared.lisp.
; Keep the upstream XC reader, feature selection, path remapping and suffixes.
; See SBCL 2.6.11 src/cold/{shared,defun-load-or-cload-xcompiler,compile-cold-sbcl}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(let ((*host-obj-prefix* "obj/from-host/") (*target-obj-prefix* "obj/from-xc/")
      (*print-pretty* nil) (*print-length* nil) (*print-level* nil))
  (unless (every (lambda (f) (member f sb-xc:*features*)) '(:darwin :arm64 :64-bit :little-endian))
    (error "Expected a Darwin ARM64 configuration"))
  (dolist (phase '(1 2))
    (let ((i 0))
      (dolist (entry (get-stems-and-flags phase))
        (let ((name (car entry)) (flags (cdr entry)))
          (unless (member (if (= phase 1) :not-host :not-target) flags)
            (format t "~&(stem ~D ~D ~S ~S ~S)~%" phase (incf i)
                    (stem-source-path name)
                    (stem-object-path name flags (if (= phase 1) :host-compile :target-compile))
                    flags)))))))
