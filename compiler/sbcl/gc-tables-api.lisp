; SBCL 2.6.11 src/compiler/generic/{vm-macs,late-objdef,genesis}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun gc64-special ((s node) (name str)) node
  (cond ((= name "sb-thread:*current-thread*") (ci-export-name (ci-package s "sb-thread") "*current-thread*"))
        ((= name "sb-thread::*sprof-enable*") (ci-intern (ci-package s "sb-thread") "*sprof-enable*"))
        ((= name "*alien-stack-pointer*") (ci-export-name (ci-package s "sb-c") name))
        (else (ci-intern (ci-package s "sb-vm") name))))
(defun gc64-tls ((s node) (thread bool)) unit
  (let ((spec (pv-object (ci-get (at s 21) "primitive-objects") "thread")))
    (when (found spec)
      (each (at spec 6) (lambda ((slot node)) unit
        (let ((key (pv-option slot ":special")))
          (when (and (found key) (= (begins (tag key) "sb-thread:") thread))
            (let ((sym (gc64-special s (tag key))))
              (ci-put (at s 12) (ci-key sym) (ci-yes))
              (gd-write s sym (iv-num 27) (ci-keyword s "always-bound"))
              (gd-write s sym (iv-num 21) (iv-num (shl (pos (at slot 1)) 3))) (progn0)))))))))
(defun gc64-install ((s node)) unit
  (let ((vm (ci-package s "sb-vm")) (entries (node "entries")))
    (sv-define s vm "large-object-size" (iv-num (* 4 65536)))
    (vp-describe s vm "arena" "arena-" (gc64-arena-slots) " " "")
    (each (gc64-entries) (lambda ((row node)) unit
      (let ((items (one "entry" (at row 0))))
        (fold (i 1 (size row)) (k 0) (push! items (dl-text (get row i))) k)
        (push! entries (dl-suffix items 0)))))
    (sv-special s (ci-intern vm "*scav/trans/size*") (dl-suffix entries 0))
    (gc64-tls s false)
    (when (found (ci-package s "sb-thread")) (gc64-tls s true))
    (xm-private s "sb-vm" "gc-tables" "write-gc-tables")))
(defun gc64-call ((s node) (stream node)) node
  (let* ((file (ci-var s "common-lisp-user::*lispobj-h-namestring*"))
         (name (if (= (tag file) "text") (get file 0) "lispobj.h")))
    (ct-emit s stream (gc64-write name (s64-saetps) (gc64-entries))) (ci-nil)))
