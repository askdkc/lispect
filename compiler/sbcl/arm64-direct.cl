; Probe original host sources in the SB-COLD order, using the configured
; reader. Only the verified prefix is loaded from the existing host cache.
; See SBCL 2.6.11 src/cold/{shared,defun-load-or-cload-xcompiler}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(in-package "SB-COLD")
(load "obj/lispect/arm64-adapter.cl")
(defvar *direct-mode* :load)
(defvar *direct-resume* 0)
(defvar *direct-compile-count* 0)
(assert (<= 0 *direct-resume* (length *direct-group*)))
(dolist (entry (subseq *direct-group* 0 *direct-resume*))
  (host-load-stem (car entry) (cdr entry)))
(let ((n *direct-resume*) (start (get-internal-real-time)))
  (dolist (entry (subseq *direct-group* *direct-resume*))
    (let ((file (stem-source-path (car entry))))
      (format t "~&DIRECT-BEGIN ~D ~A~%" (incf n) file)
      (if (or (eq *direct-mode* :compile) (<= n (+ *direct-resume* *direct-compile-count*)))
          (let ((*host-obj-prefix* "obj/lispect/host/"))
            (format t "~&DIRECT-COMPILE ~A~%" file)
            (host-cload-stem (car entry) (cdr entry)))
          (in-host-compilation-mode (lambda () (load file))))
      (format t "~&DIRECT-OK ~D ~A~%" n file)))
  (format t "~&DIRECT-TIME ~D ~D~%" (- (get-internal-real-time) start)
          internal-time-units-per-second))
