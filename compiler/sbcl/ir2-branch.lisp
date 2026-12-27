; SBCL src/compiler/ir2tran.lisp, arm64/{pred,call,macros,insts}.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; A branch whose taken destination is next in emission order swaps
; destinations and negates its condition. NOT-P on input (IF-EQ NIL)
; swaps destinations before selecting the fall-through.
(defun ib-targets ((x node) (negate bool)) node
  (let ((a (at x (if negate 10 8))) (b (at x (if negate 8 10))))
    (if (bw-drop? x a) (add (two "targets" b a) (node "t"))
      (add (two "targets" a b) (ci-nil)))))
(defun ib-flags ((flags node)) node (two "struct" (node "sb-c::conditional-flags") flags))
(defun ib-invert ((code i64) (negate bool)) i64
  (if negate (logxor code 1) code))
(defun ib-compare ((rn i64) (rm i64)) i64 (s64-alu "subs" true 31 rn rm))
(defun ib-compare-imm ((rn i64) (v i64)) i64
  (let* ((abs0 (if (< v 0) (- v) v)) (shift (if (>= abs0 4096) 12 0)))
    (if (or (not (s64-gpr? rn)) (< abs0 0) (not (s64-add-immediate? abs0))) -1
      (+ (if (< v 0) 2969567232 4043309056) (if (= shift 0) 0 4194304)
         (shl (shr abs0 shift) 10) (shl rn 5) 31))))
; LISP-RETURN for an ARM64 frame with no outstanding number stack.
; The single-value convention sets carry by comparing NIL against 0.
(defun ib-return-words ((single bool)) node
  (let ((words (one "words" (iv-num (s64-alu "orr" true 27 31 29))))
        (restore (+ 2839543808 (shl 30 10) (shl 29 5) 29)))
    (when single (push! words (iv-num (ib-compare-imm 26 0))))
    (push! words (iv-num restore))
    (push! words (iv-num (s64-branch-reg "ret" 30))) words))
