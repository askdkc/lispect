; SBCL 2.6.11 src/compiler/arm64/{move,pred}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun mi64-name ((sc str)) str
  (cond ((ci-has " descriptor-reg any-reg " sc) "move-if/descriptor")
        ((ci-has " signed-reg unsigned-reg " sc) "move-if/word")
        ((= sc "double-reg") "move-if/double")
        ((= sc "single-reg") "move-if/single")
        ((= sc "character-reg") "move-if/char")
        ((= sc "sap-reg") "move-if/sap")
        (else "")))
(defun mi64-select ((op str) (rd i64) (yes i64) (no i64) (cc i64)) i64
  (if (ci-has " move-if/single move-if/double " op)
    (+ 505416704 (if (= op "move-if/double") 4194304 0) (shl no 16) (shl cc 12) (shl yes 5) rd)
    (fu64-csel rd yes no cc)))
(defun mi64-load-t ((rd i64)) i64
  (+ 2432696320 (shl (al-symbol-offset 0) 10) (shl 26 5) rd))
(defun mi64-flags ((s node) (op str) (rd i64) (yes i64) (no i64) (flags node)) node
  (let* ((neg (= (ci-key (ci-car flags)) "not"))
         (items (ci-pack s (if neg (ci-cdr flags) flags))) (out (node "words")))
    (when (or (= (size items) 0) (and (> (size items) 1) (ci-has " move-if/descriptor move-if/word " op)))
      (ci-bad s "invalid conditional move flags") (progn0))
    (each items (lambda ((item node)) unit
      (let ((cc (s64-cond-code (ci-kw item))))
        (if (or (< cc 0) (> cc 13)) (progn (ci-bad s "invalid ARM64 condition") (progn0))
          (push! out (iv-num (mi64-select op rd yes no (ib-invert cc neg))))))))
    out))
