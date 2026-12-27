; SBCL 2.6.11 src/compiler/generic/generic-vops.lisp and arm64/move.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun gv64-old-nfp ((rd i64) (reg i64) (slot i64)) node
  (let ((out (node "words")))
    (if (>= slot 0) (av-append out (mv-stack true rd 29 slot)) (av-move out rd reg))
    (av-append out (mv-stack true rd rd 2))
    out))
(defun gv64-words ((entry node) (x i64) (rd i64) (width node)) node
  (let ((op (get entry 0)) (words (node "words")))
    (cond ((ci-has " function-header-word instance-header-word " op)
           (rr64-load words rd x (- (pos (at entry 1)))))
          ((= op "alien-sap") (rr64-load words rd x 5))
          ((and (= op "sign-extend-word-move") (= (tag width) "64")) (av-move words rd x))
          ((and (= op "sign-extend-fixnum-move") (= (tag width) "63"))
           (push! words (iv-num (ch64-shift rd x 1 false))))
          ((= op "touch-object") (progn0))
          (else (set-tag! words "")))
    words))
