; SBCL src/compiler/generic/utils.lisp and arm64/vm.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; X18 is reserved on Darwin. A fixed call tracks three independent
; banks. Overflow uses the next descriptor location, then the stack.
(defun al-standard ((n i64)) i64
  (if (< n 4) (so-pack 0 (+ n 10)) (so-pack 1 n)))
(defun al-state () node
  (let ((state (tn-record "sb-vm::fixed-call-args-state" 3)))
    (fold (i 1 4) (k 0) (set-at! state i (iv-num -1)) 0) state))
(defun al-next ((state node) (bank i64)) i64
  (let ((n (+ (pos (at state bank)) 1))) (set-at! state bank (iv-num n)) n))
(defun al-descriptor ((state node)) i64
  (let ((i (al-next state 1)))
    (cond ((< i 8) (so-pack 0 (+ i 10)))
          ((< i 10) (so-pack 0 (+ i 11)))
          (else (so-pack 1 (+ 4 (- i 10)))))))
(defun al-fixed ((state node) (type str) (sc i64)) i64
  (cond ((ci-has " double-float single-float " type)
         (let ((i (al-next state 3))) (if (< i 32) (so-pack sc i) (al-descriptor state))))
        ((ci-has " system-area-pointer unsigned-byte-64 signed-byte-64 " type)
         (let ((i (al-next state 2))) (if (< i 9) (so-pack sc i) (al-descriptor state))))
        (else (al-descriptor state))))
(defun al-symbol-offset ((posn i64)) i64
  (+ (* posn (vm64-pad 6)) (+ (vm64-pad 5) (- 15 7))))
(defun al-fresh-tn ((s node) (location i64) (call bool) (allocate (fn (node node) node))) node
  (let ((tn (funcall allocate (iv-num (so-scn location)) (iv-num (so-offset location)))))
    (when (and call (= (so-scn location) 1) (tn-valid? tn))
      (set-at! tn 2 (ci-keyword s "arg-pass")))
    tn))
