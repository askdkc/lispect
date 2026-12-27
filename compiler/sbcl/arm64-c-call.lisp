; SBCL 2.6.11 src/compiler/arm64/c-call.lisp. Darwin AAPCS64.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
(defun cc64-scalar ((ty node)) str
  (cond ((ir-kind? ty "sb-alien-internals::alien-single-float-type") "single")
        ((ir-kind? ty "sb-alien-internals::alien-double-float-type") "double")
        (else "")))
(defun cc64-member ((s node) (ty node)) node
  (let ((base (cc64-scalar ty)))
    (cond ((/= base "") (one base (iv-num 1)))
          ((ax-record? ty) (cc64-hfa s ty))
          ((and (ir-kind? ty "sb-alien-internals::alien-array-type") (= (size ty) 6)
                (ci-pair (at ty 5)) (ci-null (ci-cdr (at ty 5))) (dl-number? (ci-car (at ty 5))))
           (let* ((element (at ty 4)) (kind (cc64-scalar element)) (n (ci-car (at ty 5))))
             (cond ((/= kind "") (one kind n))
                   ((ax-record? element)
                    (let ((nested (cc64-hfa s element)))
                      (if (found nested) (one (tag nested) (dl-mul n (at nested 0))) (missing))))
                   (else (missing)))))
          (else (missing)))))
(defun cc64-hfa ((s node) (ty node)) node
  (let ((p (dl-box (at ty 6))) (base (missing)) (count (dl-box (iv-num 0))))
    (while (and (ci-more p) (/= (tag base) "mixed") (ci-budget s))
      (let* ((field (ci-pop p)) (item (cc64-member s (at field 2))))
        (if (and (found item) (or (not (found base)) (= (tag base) (tag item))))
          (progn (set-tag! base (tag item)) (set-at! count 0 (dl-add (at count 0) (at item 0))))
          (set-tag! base "mixed"))))
    (if (and (ci-ok s) (found base) (/= (tag base) "mixed")
             (> (dl-cmp (at count 0) (iv-num 0)) 0) (<= (dl-cmp (at count 0) (iv-num 4)) 0))
      (one (tag base) (at count 0)) (missing))))
(defun cc64-classify ((s node) (ty node)) node
  (if (not (and (ax-record? ty) (integer? (get ty 2)) (>= (pos (at ty 2)) 0)
                (<= (pos (at ty 2)) 34359738360)))
    (ci-type-error s "complete alien record required")
    (let ((hfa (cc64-hfa s ty)) (n (/ (+ (pos (at ty 2)) 7) 8)) (align (at ty 3)))
      (cond ((not (ci-ok s)) (ci-nil))
            ((found hfa) (ax-classification s (tag hfa) (pos (at hfa 0)) n align))
            ((<= n 16) (ax-classification s "integer" (/ (+ n 7) 8) n align))
            (else (ax-classification s "memory" 1 n align))))))
(defun cc64-state ((results bool)) node
  (let ((v (tn-record (if results "sb-vm::result-state" "sb-vm::arg-state") (if results 1 3))))
    (fold (i 1 (size v)) (k 0) (set-at! v i (iv-num 0)) k) v))
(defun cc64-variadic ((state node)) unit (set-at! state 1 (iv-num 8)) (set-at! state 2 (iv-num 8)))
(defun cc64-stack-slot ((state node) (width i64)) i64
  (let ((start (logand (+ (pos (at state 3)) (- width 1)) (- width))))
    (set-at! state 3 (iv-num (+ start width))) start))
; Both INT-ARG and FLOAT-ARG advance their own bank before allocating
; stack bytes. A Darwin subword argument has a byte offset, not a TN slot.
(defun cc64-location ((state node) (bank i64) (width i64)) node
  (cond ((and (/= bank 0) (< (pos (at state bank)) 8))
         (let ((i (at state bank)))
           (set-at! state bank (iv-num (+ (pos i) 1))) (one "register" i)))
        (else
         (let ((start (cc64-stack-slot state width)))
           (if (and (/= bank 0) (/= width 8)) (one "store" (iv-num start))
             (one "stack" (iv-num (/ start width))))))))
(defun cc64-record-stack? ((state node) (classification node)) bool
  (let* ((slots (at classification 1)) (bank (if (= (ci-kw (ci-car slots)) "integer") 1 2))
         (p (dl-box slots)) (n (iv-num 0)))
    (while (ci-more p) (ci-next p) (move n (+ (pos n) 1)))
    (if (> (+ (pos (at state bank)) (pos n)) 8)
      (progn (set-at! state bank (iv-num 8)) true) false)))
(defun cc64-sign-extend ((x node) (bits i64)) node (bn-mask-signed x bits))
(defun cc64-sbfm ((dst i64) (src i64) (width i64)) i64
  (+ 2470445056 (shl (- width 1) 10) (shl src 5) dst))
