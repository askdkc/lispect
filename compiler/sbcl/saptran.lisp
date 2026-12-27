; SBCL 2.6.11 src/compiler/saptran.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun ap64-function ((s node) (op str)) node
  (ci-export-name (ci-package s "sb-sys") op))
(defun ap64-result ((s node) (row node) (sap node)) node
  (let ((kind (get row 2)))
    (cond ((= kind "sap-reg") sap)
          ((= kind "descriptor-reg") (ci-yes))
          ((ci-has " double-reg single-reg " kind) (ci-cl-symbol s (get row 3)))
          (else (ci-two (ci-cl-symbol s (if (= (get row 6) "signed") "signed-byte" "unsigned-byte"))
                        (iv-num (* 8 (pos (at row 4)))))))))
(defun ap64-declare ((s node) (name node) (args node) (returns node)) unit
  (unless (found (gv-info s name 11 (missing)))
    (gd-write s name (iv-num 11) (dl-pair (ci-cl-symbol s "function") (ci-two args returns))) (progn0)))
(defun ap64-index-name ((s node) (row node)) node
  (ap64-function s (cat3 "%" (get row 0) "-indexed")))
(defun ap64-known ((s node)) unit
  (let* ((sap (ap64-function s "system-area-pointer")) (offset (ci-cl-symbol s "fixnum"))
         (word (ci-two (ci-cl-symbol s "unsigned-byte") (iv-num 64)))
         (signed (ci-two (ci-cl-symbol s "signed-byte") (iv-num 64)))
         (cas (ci-export-name (ci-package s "sb-ext") "cas"))
         (void (ci-two (ci-cl-symbol s "values") (ci-cl-symbol s "&optional")))
         (accesses (s64-accesses)) (cas-names (node "list")))
    (ap64-declare s (ap64-function s "sap+") (ci-two sap signed) sap)
    (ap64-declare s (ap64-function s "sap-") (ci-two sap sap) signed)
    (ap64-declare s (ap64-function s "sap-int") (ci-one sap) word)
    (ap64-declare s (ap64-function s "int-sap") (ci-one word) sap)
    (ap64-declare s (ap64-function s "vector-sap") (ci-one (ci-cl-symbol s "vector")) sap)
    (each (read-all "sap< sap<= sap= sap>= sap>") (lambda ((op node)) unit
      (ap64-declare s (ap64-function s (tag op)) (ci-two sap sap) (ci-cl-symbol s "boolean"))))
    (each accesses (lambda ((row node)) unit
      (let* ((fn (ap64-function s (get row 0))) (ty (ap64-result s row sap))
             (args (ci-two sap offset)) (setter (dl-pair ty args)))
        (ap64-declare s fn args ty)
        (ap64-declare s (ci-two (ci-cl-symbol s "setf") fn) setter ty)
        (ap64-declare s (ci-export-name (ci-package s "sb-kernel") (get row 1)) setter void)
        (when (ap64-cas-row? row)
          (push! cas-names fn) (ap64-declare s (ci-two cas fn) (dl-pair ty setter) ty))
        (when (and (ci-has " unsigned-reg signed-reg " (get row 2)) (> (pos (at row 4)) 1))
          (ap64-declare s (ap64-index-name s row) args ty)))))
    (ci-put (at s 21) "arm64-cas-sap-refs" (dl-suffix cas-names 0))
    (xm-private s "sb-vm" "sap-cas-ref" "implements-cas-sap-ref")))
(defun ap64-cas-refs ((s node) (name node)) node
  (let ((p (dl-box (ci-get (at s 21) "arm64-cas-sap-refs"))))
    (while (and (ci-more p) (not (se-eq (ci-car (at p 0)) name))) (ci-next p))
    (at p 0)))
