; SBCL 2.6.11 src/compiler/arm64/insts.lisp. See COPYING and CREDITS.
; Labels carry byte positions. ARM64 branch displacements count words
; relative to the address of the instruction, including backward jumps.
(defun s64-cond-code ((name str)) i64
  (let ((names (read-all "eq ne hs lo mi pl vs vc hi ls ge lt gt le al")))
    (cond ((= name "cs") 2) ((= name "cc") 3)
          (else (fold (i 0 (size names)) (id -1) (if (= (get names i) name) i id))))))
(defun s64-cond-name ((id i64)) str
  (if (and (>= id 0) (< id 15)) (get (read-all "eq ne hs lo mi pl vs vc hi ls ge lt gt le al") id) ""))
(defun s64-reserve-branch ((s node) (seg node) (kind str) (label node) (opcode i64)) node
  (let ((fn (add (two "arm64-label-fixup" (node kind) label) (iv-num opcode)))
        (note (tn-record "sb-assem::back-patch" 4)))
    (set-at! label 4 (node "t")) (set-at! note 3 (iv-num 4)) (set-at! note 4 fn)
    (sg-reserve s seg note)))
(defun s64-adr-label ((s node) (seg node) (reg i64) (label node) (offset i64)) node
  (let* ((fn (add (add (two "arm64-label-fixup" (node "adr") label) (iv-num reg)) (iv-num offset)))
         (note (tn-record "sb-assem::back-patch" 4)))
    (set-at! label 4 (node "t")) (set-at! note 3 (iv-num 4)) (set-at! note 4 fn)
    (sg-reserve s seg note)))
(defun s64-defer-cbz ((s node) (seg node) (nonzero bool) (reg i64) (label node)) node
  (if (and (am-label? label) (>= reg 0) (< reg 32))
    (s64-reserve-branch s seg "compare" label (+ (if nonzero 3036676096 3019898880) reg))
    (ci-bad s "invalid ARM64 compare-and-branch operands")))
(defun s64-defer-branch ((s node) (seg node) (name str) (args node)) node
  (let* ((n (size args)) (condp (= n 2)) (label (ci-arg args (if condp 1 0)))
         (opcode (if condp (s64-cond-code (ci-kw (at args 0))) 0)))
    (cond ((not (and (am-label? label) (or (= n 1) (and condp (= name "b"))) (>= opcode 0)))
           (ci-bad s "invalid ARM64 branch operands"))
          (else (s64-reserve-branch s seg
                  (cond (condp "conditional") ((= name "bl") "link") (else "branch")) label opcode)))))
(defun s64-label-fixup ((s node) (seg node) (fixup node) (position node)) unit
  (let* ((condp (ci-has " conditional compare literal " (get fixup 0))) (target (at (at fixup 1) 2))
         (base (cond ((ci-has " compare literal " (get fixup 0)) (pos (at fixup 2))) (condp (+ 1409286144 (pos (at fixup 2)))) ((= (get fixup 0) "link") 2483027968)
                     (else 335544320))))
    (cond ((not (integer? (tag target))) (ci-error s "error" "undefined ARM64 label") (progn0))
          ((= (get fixup 0) "adr")
           (let ((d (+ (- (pos target) (pos position)) (pos (at fixup 3)))))
             (if (s64-fits-signed? d 21)
               (as-bytes s seg 4 (+ 268435456 (shl (logand d 3) 29)
                                    (shl (logand (shr d 2) 524287) 5) (pos (at fixup 2))) false)
               (ci-error s "error" "ARM64 ADR out of range")) (progn0)))
          ((or (/= (rem (pos target) 4) 0) (/= (rem (pos position) 4) 0))
           (ci-error s "error" "unaligned ARM64 branch") (progn0))
          (else
            (let ((delta (/ (- (pos target) (pos position)) 4)))
              (if (s64-fits-signed? delta (if condp 19 26))
                (as-bytes s seg 4 (s64-branch base 0 delta condp) false)
                (ci-error s "error" "ARM64 branch out of range")) (progn0))))))
(defun s64-branch-reg ((name str) (reg i64)) i64
  (let ((opc (cond ((= name "br") 0) ((= name "blr") 1) (else 2))))
    (+ 3592355840 (shl opc 21) (shl reg 5))))
