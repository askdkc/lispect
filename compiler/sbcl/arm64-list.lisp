; SBCL src/compiler/arm64/{alloc,macros}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun ao64-unaligned ((rd i64)) node
  (two "words" (iv-num (+ 4160750592 (shl 8 12) (shl 27 5) 26))
       (iv-num (+ 3506438144 (shl 9 10) (shl 27 5) rd))))
(defun ao64-stack-cons ((a i64) (b i64) (rd i64)) node
  (two "words" (iv-num (+ 2826960896 (shl 2 15) (shl b 10) (shl 27 5) a))
       (iv-num (+ 3506438144 (shl 9 10) (shl 27 5) rd))))
(defun ao64-store ((reg i64) (base i64) (off i64)) i64
  (+ 4160749568 (shl (logand off 511) 12) (shl base 5) reg))
(defun ao64-maybe-load ((s node) (dest node) (tn node) (temp node) (previous node)) i64
  (let* ((sc (mv-sc tn)) (rd (pos (at temp 17))) (leaf (at tn 5))
         (v (if (ir-kind? leaf "sb-kernel::constant") (at leaf 8) (missing))))
    (cond ((and (mv-gpr? tn) (ch64-boxed? sc)) (pos (at tn 17)))
          ((mv-stack? tn)
           (set-at! previous 0 (missing))
           (if (< (pos (at tn 17)) 4096)
             (co64-words s dest (mv-stack true rd 29 (pos (at tn 17))))
             (progn
               (co64-words s dest (mv-wide rd (shl (pos (at tn 17)) 3) false))
               (ib-word s dest (+ 4167067648 (shl rd 16) (shl 29 5) rd)) (progn0))) rd)
          ((= (tag v) "0") 31)
          ((ci-null v) 26)
          ((and (found v) (found (at previous 0)) (ci-eql (at previous 0) v)) (pos (at previous 1)))
          (else
           (cond ((and (= sc "constant") (integer? (get tn 17)))
                  (en-instruction s dest "load-constant" (two "args" temp (iv-num (shl (pos (at tn 17)) 3)))) (progn0))
                 ((and (found v) (= sc "immediate"))
                  (co64-words s dest (mv-immediate s (ci-get (at s 21) "static-symbol-indices") tn temp)))
                 (else (ci-type-error s "LIST value location") (progn0)))
           (set-at! previous 0 v) (set-at! previous 1 (iv-num rd)) rd))))
(defun ao64-cells ((s node) (dest node) (items node) (n i64) (star bool) (res i64)
                   (ptr i64) (load (fn (node bool) i64))) unit
  (if (= n 1)
    (let* ((a (funcall load (at items 0) false)) (b (if star (funcall load (at items 1) true) 26)))
      (when (ci-ok s) (ib-word s dest (co64-pair a b 9 0)) (progn0)))
    (progn
      (co64-words s dest (mv-word ptr res))
      (fold (i 0 n) (k 0)
        (when (ci-ok s)
          (let ((a (funcall load (at items i) false)))
            (ib-word s dest (ao64-store a ptr -7))
            (if (< (+ i 1) n)
              (progn (ib-word s dest (ar-add ptr ptr 16)) (ib-word s dest (ao64-store ptr ptr -15)))
              (ib-word s dest (ao64-store (if star (funcall load (at items n) false) 26) ptr 1)))
            (progn0))) k) (progn0))))
(defun ao64-list ((s node) (dest node) (vop node) (dx node) (system bool)) node
  (let* ((args (av-tns s (at vop 5))) (temps (av-tns s (at vop 7))) (out (av-tns s (at vop 6)))
         (star (dl-truth (ci-car (at vop 9)))) (count (ci-first (at vop 9) 1))
         (aligned (= (ci-kw dx) "aligned-stack")) (prev (two "previous" (missing) (iv-num 0))))
    (if (not (and (= (size temps) 4) (= (size out) 1) (bn-count? count 4095) (> (pos count) 0)
                  (= (size args) (+ (pos count) (if star 1 0))))) (ci-bad s "LIST operands")
      (let* ((n (pos count)) (rd (vg-reg s out 0)) (res (vg-reg s temps 1)) (ptr (vg-reg s temps 3))
             (load (lambda ((tn node) (second bool)) i64
                     (ao64-maybe-load s dest tn (at temps (if second 3 2)) prev))))
        (cond ((and (= n 1) aligned)
               (let* ((a (funcall load (at args 0) false)) (b (if star (funcall load (at args 1) true) 26)))
                 (when (ci-ok s) (co64-words s dest (ao64-stack-cons a b rd)))))
              (else
               (if (ci-null dx) (ao64-heap s dest vop res (* 16 n) -1 7 true system)
                 (co64-words s dest (ao64-stack res (* 16 n) 7 aligned)))
               (ao64-cells s dest args n star res ptr load)
               (when (ci-null dx) (co64-words s dest (ao64-end false)))
               (unless (= res rd) (co64-words s dest (mv-word rd res)))))
        (node "values")))))
