; SBCL 2.6.11 src/code/cross-modular.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS. The ARM64 host
; folds operations modulo 2^64 before converting the result to a CL node.
(defun mc-word-op ((op str) (a i64) (b i64)) i64
  (cond ((= op "+") (+ a b)) ((= op "-") (- a b)) ((= op "*") (* a b))
        ((= op "%negate") (- a)) ((= op "lognot") (logxor a -1))
        ((= op "logandc2") (logand a (logxor b -1)))
        (else (error "unknown ARM64 modular operation") 0)))
(defun mc-result ((word i64) (tagged bool)) node
  (if tagged (iv-num (shx-from-fixnum-bits (shl word 1))) (shx-unsigned-word word)))
(defun mc-eval ((info node) (x node) (y node)) node
  (let* ((unary (= (get info 3) "1"))
         (bits (mc-word-op (tag info) (cn-low-word x) (if unary 0 (cn-low-word y)))))
    (mc-result bits (= (get info 2) "tagged"))))
(defun mc-shift ((word i64) (count i64) (toward-start bool)) i64
  (let ((k (logand count 63)))
    (if toward-start (bn-two-words 0 word k) (shl word k))))
(defun mc-ash ((s node) (x node) (y node) (tagged bool)) node
  (cond ((not (and (dl-number? x) (dl-number? y))) (ci-type-error s "modular shift"))
        ((dl-neg? (tag y)) (mc-result (cn-low-word (bn-ash s x y)) tagged))
        ((or (not (integer? (tag y))) (>= (pos y) (if tagged 63 64))) (iv-num 0))
        (else (mc-result (shl (cn-low-word x) (pos y)) tagged))))
; Only immediate fixnums and standard characters have a host-independent
; representation. An address for an arbitrary host object is not a target value.
(defun mc-immediate ((s node) (x node)) node
  (cond ((sx-fixnum? x) (shx-unsigned-word (shl (pos x) 1)))
        ((and (= (tag x) "char") (sc-standard-code? (pos (dl-char-code x))))
         (iv-num (logior (shl (pos (dl-char-code x)) 8) 81)))
        (else (ci-type-error s "cross immediate"))))
