; SBCL src/compiler/arm64/values.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; SP in these VOPs means the Lisp control stack X27, not the system SP.
(defun av-append ((words node) (more node)) unit
  (each more (lambda ((word node)) unit (push! words word))))
(defun av-move ((words node) (dst i64) (src i64)) unit
  (unless (= dst src) (av-append words (mv-word dst src))))
; src/compiler/arm64/nlx.lisp CURRENT-STACK-POINTER
(defun av-current ((s node) (tn node)) node
  (cond ((mv-stack? tn) (mv-stack false 27 29 (pos (at tn 17))))
        ((mv-gpr? tn) (mv-word (pos (at tn 17)) 27))
        (else (ci-type-error s "CURRENT-STACK-POINTER location"))))
; ARM64 NLX.LISP and MACROS.LISP. On threaded ARM64 the binding
; pointer is word 2 of THREAD. MOV-SP is ADD with an immediate zero.
(defun av-pointer-words ((s node) (op str) (tn node)) node
  (if (not (and (mv-gpr? tn) (ci-has " any-reg descriptor-reg " (mv-sc tn)) (< (pos (at tn 17)) 31)))
    (ci-type-error s "dynamic environment register")
    (let ((reg (pos (at tn 17))))
      (cond ((= op "current-fp") (mv-word reg 29))
            ((= op "current-binding-pointer") (mv-stack true reg 21 2))
            ((= op "current-nsp") (one "words" (iv-num (+ 2432696320 (shl 31 5) reg))))
            ((= op "set-nsp") (one "words" (iv-num (+ 2432696320 (shl reg 5) 31))))
            (else (ci-bad s op))))))
(defun av-reset ((s node) (tn node)) node
  (cond ((mv-stack? tn) (mv-stack true 27 29 (pos (at tn 17))))
        ((mv-gpr? tn) (mv-word 27 (pos (at tn 17))))
        (else (ci-type-error s "RESET-STACK-POINTER location"))))
(defun av-post-store ((reg i64)) i64
  (+ 4160750592 (shl 8 12) (shl 27 5) reg))
(defun av-push ((s node) (table node) (values0 node) (start node) (count node) (temp node)) node
  (let ((words (node "words")) (previous (dl-box (missing))))
    (unless (it-unused? start)
      (if (mv-gpr? start) (av-move words (pos (at start 17)) 27)
        (progn (ci-type-error s "PUSH-VALUES start register") (progn0))))
    (each values0 (lambda ((tn node)) unit
      (when (ci-ok s)
        (let ((reg (iv-num -1)))
          (cond ((mv-gpr? tn) (move reg (pos (at tn 17))))
                ((= (mv-sc tn) "zero") (move reg 31))
                ((not (mv-gpr? temp)) (ci-type-error s "PUSH-VALUES temporary") (progn0))
                ((mv-stack? tn)
                 (set-at! previous 0 (missing)) (move reg (pos (at temp 17)))
                 (av-append words (mv-stack true (pos reg) 29 (pos (at tn 17)))))
                ((and (= (mv-sc tn) "immediate") (ir-kind? (at tn 5) "sb-kernel::constant"))
                 (let ((v (at (at tn 5) 8)))
                   (if (= (tag v) "0") (move reg 31)
                     (progn
                       (unless (ci-eql v (at previous 0))
                         (av-append words (mv-immediate s table tn temp))
                         (set-at! previous 0 v))
                       (move reg (pos (at temp 17)))))))
                (else (ci-unsupported s "PUSH-VALUES constant addressing") (progn0)))
          (when (ci-ok s) (push! words (iv-num (av-post-store (pos reg)))))))))
    (unless (it-unused? count)
      (if (mv-gpr? count) (av-append words (mv-wide (pos (at count 17)) (* 2 (size values0)) true))
        (progn (ci-type-error s "PUSH-VALUES count register") (progn0))))
    words))
(defun av-nip ((s node) (args node) (src i64) (dest i64) (temp i64)) node
  (let ((words (node "words")))
    (cond ((or (< (size args) 2) (not (mv-gpr? (at args 0))) (not (mv-gpr? (at args 1)))
               (= src dest) (= src temp) (= dest temp)) (ci-type-error s "%%NIP-VALUES registers"))
          (else
            (av-move words src (pos (at (at args 1) 17)))
            (av-move words dest (pos (at (at args 0) 17)))
            (push! words (iv-num (ib-compare 27 src)))
            ; B.LE done points seven instructions ahead. B.GT loop
            ; returns five instructions to the load, in word units.
            (push! words (iv-num (+ 1409286144 (shl 7 5) 13)))
            (av-append words (mv-stack true temp src 0))
            (push! words (iv-num (+ 2432704512 (shl dest 5) dest)))
            (push! words (iv-num (+ 2432704512 (shl src 5) src)))
            (push! words (iv-num (+ 4162813952 (shl dest 5) temp)))
            (push! words (iv-num (ib-compare 27 src)))
            (push! words (iv-num (+ 1409286144 (shl (logand -5 524287) 5) 12)))
            (av-move words 27 dest)
            (push! words (iv-num (s64-alu "sub" true src src dest)))
            (fold (i 2 (size args)) (k 0)
              (let ((tn (at args i)))
                (cond ((mv-gpr? tn)
                       (let ((reg (pos (at tn 17)))) (push! words (iv-num (s64-alu "sub" true reg reg src)))))
                      ((mv-stack? tn)
                       (av-append words (mv-stack true temp 29 (pos (at tn 17))))
                       (push! words (iv-num (s64-alu "sub" true temp temp src)))
                       (av-append words (mv-stack false temp 29 (pos (at tn 17)))))
                      (else (ci-type-error s "%%NIP-VALUES moved location") (progn0)))) k)
            words))))
