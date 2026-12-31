;;; Validate ARM64 storage lowering before writing an object.
; Decode the emitted instruction stream, never the allocator's decision
; about which stack expressions are fixed. PC ranges are word offsets.
(defun av-word ((code node) (pc node)) i64
  (require (< (pos pc) (size code)) "E_TRANSLATION: truncated ARM64 sequence")
  (let ((w (pos (at code (pos pc))))) (tick pc) w))
(defun av-expect ((code node) (pc node) (word i64)) unit
  (unless (= (av-word code pc) word)
    (error (cat "E_TRANSLATION: ARM64 instruction at word " (decimal (- (pos pc) 1))))))
(defun av-field ((word i64) (base i64)) i64
  (require (= (logand word 4290774015) base) "E_TRANSLATION: ARM64 register or opcode")
  (logand (shr word 10) 4095))
; Decode an ADD-immediate pair relative to the stable frame base x19.
(defun av-address ((code node) (pc node) (rd i64)) i64
  (let* ((lo (av-field (av-word code pc) (+ 2432696928 rd)))
         (base (+ 2436890624 (* 33 rd))))
    (if (and (< (pos pc) (size code)) (= (logand (pos (at code (pos pc))) 4290774015) base))
      (+ lo (shl (av-field (av-word code pc) base) 12)) lo)))
(defun av-memory ((code node) (pc node) (load bool) (off i64)) unit
  (let* ((op (if load 4181721097 4177526793))
         (actual (if (< off 32768)
                   (* 8 (av-field (av-word code pc) (+ op (* 32 19))))
                   (let ((addr (av-address code pc 17)))
                     (av-expect code pc (+ op (* 32 17))) addr))))
    (require (= actual off) "E_TRANSLATION: wrong SSA home for stack pointer")))
; Evaluate the page-probe loop symbolically and decode the residual
; SUBs. The counter decreases by one, the back edge must hit SUB SP.
(defun av-space ((code node) (pc node)) i64
  (let ((n (iv-num 0)))
    (when (= (logand (pos (at code (pos pc))) 4292870175) 3531603978)
      (let ((pages (logand (shr (av-word code pc) 5) 65535)))
        (require (and (> pages 0) (< pages 1024)) "E_LOOP: invalid page counter")
        (av-expect code pc 3510637567) (av-expect code pc 4177527807)
        (av-expect code pc 4043310410) (av-expect code pc 1426063265)
        (move n (* pages 16384))))
    (when (= (logand (pos (at code (pos pc))) 4290774015) 3510633471)
      (let ((hi (av-field (av-word code pc) 3510633471)))
        (require (< hi 4) "E_TRANSLATION: missing stack probe")
        (mo-step n (* hi 4096))))
    (when (= (logand (pos (at code (pos pc))) 4290774015) 3506439167)
      (mo-step n (av-field (av-word code pc) 3506439167)))
    (pos n)))
(defun av-constant ((code node) (pc node)) i64
  (let* ((first (av-word code pc)) (v (iv-num (logand 65535 (shr first 5)))))
    (require (= (logand first 4292870175) 3531603977) "E_TRANSLATION: allocation count")
    (fold (i 1 4) (k 0)
      (when (= (logand (pos (at code (pos pc))) 4292870175) (+ 4068474889 (shl i 21)))
        (mo-step v (shl (logand (shr (av-word code pc) 5) 65535) (* i 16)))) 0)
    (pos v)))
; Recognize the checked variable-size path including count operand,
; multiply/round overflow traps, the probing loop and final SP move.
(defun av-variable ((f node) (code node) (pc node) (x node)) unit
  (let ((count0 (at x 4)) (ty (eu-text (at x 1))))
    (if (= (tag count0) "\"")
      (require (= (av-constant code pc) (ea-scalar (get x 3) (eu-text count0)))
               "E_TRANSLATION: changed allocation count")
      (av-memory code pc true (ea-off f (eu-num count0))))
    (if (= ty "i64")
      (progn
        (av-expect code pc 3548249386) (av-expect code pc 3019898954)
        (av-expect code pc 3558866944) (av-expect code pc 3548246313))
      (require (= ty "i8") "E_TRANSLATION: allocation stride"))
    (av-expect code pc 2969582889) (av-expect code pc 1409286211)
    (av-expect code pc 3558866944) (av-expect code pc 2457660713)
    (av-expect code pc 4047507775) (av-expect code pc 1409286307)
    (av-expect code pc 3510637567) (av-expect code pc 4177527807)
    (av-expect code pc 3510636841) (av-expect code pc 402653179)
    (av-expect code pc 3408487423) (av-expect code pc 2432697321)))
; Verify the finished placement against live intervals. Larger regions
; and cross-block values cannot participate in scalar slot reuse.
(defun av-slots ((f node) (live node)) unit
  (let ((owners (node "")) (limit (size live)) (bytes0 (pos (at f 5))))
    (fold (i 0 limit) (k 0)
      (let* ((ref (at live i)) (off (ea-off f i)) (start (shr off 3))
             (n (ea-region (ea-records f) (ea-ty f i)))
             (end (if (or (/= n 8) (found (at ref 0))) limit (pos ref))))
        (require (and (>= off 0) (= (logand off 7) 0) (<= (+ off n) bytes0))
                 "E_ALIAS: invalid SSA frame range")
        (fold (j start (+ start (shr n 3))) (unused 0)
          (when (= j (size owners)) (put owners "-1"))
          (require (< (pos (at owners j)) i) "E_LIFETIME: overlapping live SSA values")
          (move (at owners j) end) 0) 0))
    (progn0)))
; Source edges in lowering order. Exception landing pads are reached by
; the unwinder, not a B instruction. Include them for provenance only.
(defun av-edges ((term node) (unwind bool) (visit (fn (node) unit))) unit
  (let ((op (head term)))
    (cond
      ((= op "jump") (funcall visit (at term 1)))
      ((= op "branch") (funcall visit (at term 2)) (funcall visit (at term 3)))
      ((= op "case")
       (fold (i 4 (size term)) (k 0) (funcall visit (at (at term i) 1)) 0)
       (funcall visit (at term 3)))
      ((= op "dispatch")
       (fold (i 2 (size term)) (k 0) (funcall visit (at term i)) 0) (progn0))
      ((= op "try") (funcall visit (at term 2)) (when unwind (funcall visit (at term 3))))
      (else (progn0)))))
(defun av-edge-targets ((f node)) unit
  (let ((fn (at f 1)) (jumps (at f 4)) (idx (iv-num 0)))
    (fold (i 5 (size fn)) (k 0)
      (let ((b (at fn i)))
        (av-edges (at b (- (size b) 1)) false (lambda ((edge node)) unit
          (require (and (< (pos idx) (size jumps))
                        (= (get edge 0) (get (at jumps (pos idx)) 0)))
                   "E_TRANSLATION: changed block successor")
          (tick idx))) 0))
    (require (= (pos idx) (size jumps)) "E_TRANSLATION: extra block transfer")))
; Build a reverse SSA dependency graph for pointer returns. Each
; reachable value is visited at most once, even through cyclic phis.
; Deliberately conservative at joins. Does not model memory or FFI.
(defun av-dep ((out node) (value node)) unit
  (when (integer? (tag value)) (put out (tag value))))
; A scratch buffer can flow through a loop phi, then be copied to
; heap storage only when it still points at the entry allocation.
; Walk forward from the phi definition. The unequal edge of a direct
; pointer comparison cannot carry that exact allocation to the use.
(defun av-excludes ((fn node) (value str) (base str) (use str)) bool
  (let ((todo (node "")) (idx (iv-num 0)))
    (fold (i 5 (size fn)) (k 0)
      (when (found (lookup (at (at fn i) 2) value)) (put todo (decimal (- i 5)))) 0)
    (and (> (size todo) 0)
      (progn
        (while (< (pos idx) (size todo))
          (let* ((b (at fn (+ 5 (pos (at todo (pos idx)))))) (n (size b))
                 (term (at b (- n 1))) (s (at b (- n 2))))
            (if (and (> n 4) (= (head term) "branch") (= (head s) "bind") (= (get s 1) (get term 1))
                     (let ((x (at s 2)))
                       (and (= (head x) "compare") (= (get x 1) "icmp") (= (eu-text (at x 2)) "eq")
                            (= (get x 3) "ptr") (= (get x 4) value) (= (get x 5) base))))
              (let ((target (get (at term 2) 0)))
                (unless (found (lookup todo target)) (put todo target)))
              (av-edges term true (lambda ((edge node)) unit
                (unless (found (lookup todo (get edge 0))) (put todo (get edge 0)))))))
          (tick idx))
        (not (found (lookup todo use)))))))
; Recheck only ambiguous returns, separately for each entry allocation.
; The equality proof is valid for identity-preserving joins only.
(defun av-guarded-return ((fn node) (graph node) (roots node) (base str)) bool
  (let ((todo (node "")) (idx (iv-num 0)))
    (each roots (lambda ((v node)) unit (put todo (tag v))))
    (while (< (pos idx) (size todo))
      (let ((v (at graph (pos (at todo (pos idx))))))
        (each v (lambda ((dep node)) unit
          (unless (or (found (lookup todo (tag dep)))
                      (and (= (size dep) 1) (av-excludes fn (tag dep) base (get dep 0))))
            (put todo (tag dep))))))
      (tick idx))
    (not (found (lookup todo base)))))
(defun av-returns ((fn node)) unit
  (when (= (eu-ty (at fn 2)) "ptr")
    (let ((graph (node "")) (pending (node "")) (idx (iv-num 0))
          (roots (node "")) (bases (node "")) (derived (node "")))
      (fold (i 0 (size (at fn 4))) (k 0) (put graph "") 0)
      (fold (i 5 (size fn)) (k 0)
        (let* ((b (at fn i)) (term (at b (- (size b) 1))))
          (fold (j 3 (- (size b) 1)) (z 0)
            (let ((s (at b j)))
              (when (= (head s) "bind")
                (let* ((x (at s 2)) (op (head x)) (out (at graph (eu-num (at s 1)))))
                  (cond
                    ((= op "stack") (set-tag! out (if (= i 5) "entry-stack" "stack")))
                    ((or (= op "offset") (= op "cast")) (set-tag! out "derived") (av-dep out (at x 4)))
                    ((= op "freeze") (av-dep out (at x 1)))
                    ((= op "choose") (av-dep out (at x 3)) (av-dep out (at x 4)))
                    (else (progn0))))) 0))
          (when (= (head term) "return") (av-dep roots (at term 1)))
          (av-edges term true (lambda ((edge node)) unit
            (let ((params (at (at fn (+ 5 (eu-num (at edge 0)))) 2)))
              (fold (j 1 (size edge)) (z 0)
                (when (integer? (get edge j))
                  (push! (at graph (pos (at params (- j 1)))) (one (get edge j) (iv-num (- i 5))))) 0)
              (progn0)))) 0))
      (each roots (lambda ((v node)) unit (put pending (tag v))))
      (while (< (pos idx) (size pending))
        (let* ((id (at pending (pos idx))) (value (at graph (pos id))))
          (require (/= (tag value) "stack") "E_LIFETIME: returning frame storage")
          (when (= (tag value) "entry-stack") (put bases (tag id)))
          (when (= (tag value) "derived") (set-tag! derived "yes"))
          (unless (= (tag value) "seen")
            (set-tag! value "seen")
            (each value (lambda ((v node)) unit (put pending (tag v)))))
          (tick idx)))
      (each bases (lambda ((base node)) unit
        (require (and (not (found derived)) (av-guarded-return fn graph roots (tag base)))
                 "E_LIFETIME: returning frame storage"))))))
; Entry objects grow monotonically above all SSA homes, ending before
; the parallel-copy scratch region. For every other block, interpret
; SP as an arbitrary aligned input. The resulting address must be the
; new SP and SP' + rounded size = SP, including on every loop back edge.
(defun av-allocation ((f node) (code node) (span node) (floor0 node)) unit
  (let* ((pc (iv-num (pos span))) (stop (pos (at span 0))) (block (pos (at span 1)))
         (s (at span 2)) (id (eu-num (at s 1))) (x (at s 2)) (align (eu-num (at x 2))))
    (require (and (> align 0) (<= align 16) (= (logand align (- align 1)) 0))
             "E_TRANSLATION: stack alignment")
    (if (= (size x) 3)
      (let ((bytes0 (eu-stride (ea-records f) (eu-text (at x 1)))))
        (require (>= bytes0 0) "E_TRANSLATION: stack size")
        (if (= block 0)
          (let ((addr (av-address code pc 9)))
            (require (and (>= addr (pos floor0)) (= (rem addr align) 0)
                          (<= (+ addr bytes0) (pos (at f 6))))
                     "E_ALIAS: overlapping frame storage")
            (move floor0 (+ addr bytes0)))
          (let ((delta (av-space code pc)))
            (require (and (>= delta bytes0) (< (- delta bytes0) 16) (= (rem delta 16) 0))
                     "E_LOOP: stack allocation must advance SP on every visit")
            (av-expect code pc 2432697321))))
      (av-variable f code pc x))
    (av-memory code pc false (ea-off f id))
    (require (= (pos pc) stop) "E_TRANSLATION: extra stack instructions")))
(defun av-finish ((f node) (spans node) (low i64) (end0 i64)) unit
  (let* ((code (at (ea-obj f) 3)) (pc (iv-num (pos (at f 10)))) (floor0 (iv-num low)))
    (av-expect code pc 2847898621) (av-expect code pc 2432697341) (av-expect code pc 2847888371)
    (require (and (>= (pos (at f 19)) 0) (<= (pos (at f 19)) 4)) "E_TRANSLATION: saved pairs")
    (fold (i 1 (+ 1 (pos (at f 19)))) (k 0)
      (av-expect code pc (+ 2847888371 (* 2 i) (shl i 11))) 0)
    (let ((space (av-space code pc)) (needed (pos (at f 5))))
      (require (and (>= space needed) (< (- space needed) 16) (= (rem space 16) 0))
               "E_TRANSLATION: frame size mismatch"))
    (av-expect code pc 2432697331)
    (require (= (pos pc) end0) "E_TRANSLATION: frame prologue")
    (each spans (lambda ((span node)) unit (av-allocation f code span floor0)))
    (av-branches f code)))
; Check all overlapping pairs independently of the scheduler, including
; the live-in arguments and synthetic phi destinations on incoming edges.
(defun av-register-leaf ((f node) (regs node)) unit
  (let* ((fn (at f 1)) (args (eu-num (at fn 3))) (live (ea-intervals fn)) (types (at fn 4)))
    (require (= (size regs) (size live)) "E_TRANSLATION: incomplete register plan")
    (fold (i 0 (size regs)) (k 0)
      (let ((r (ea-reg f i)))
        (require (and (>= r 0) (< r 8) (or (>= i args) (= i r))) "E_TRANSLATION: invalid leaf register")
        (fold (j 0 i) (z 0)
          (when (= r (ea-reg f j))
            (when (= (tag regs) "loop")
              (require (and (not (found (at (at live i) 0))) (not (found (at (at live j) 0))))
                       "E_LIFETIME: reused loop-carried register"))
            (require (and (/= (tag (at types i)) "phi") (/= (tag (at types j)) "phi")
                          (< (pos (at live j)) i)) "E_LIFETIME: overlapping leaf registers")) 0)) 0)
    (progn0)))
(defun av-branches ((f node) (code node)) unit
    (av-edge-targets f)
    (each (at f 4) (lambda ((jump node)) unit
      (let* ((id (pos (at jump 0))) (source (pos jump)) (word (pos (at code source)))
             (disp (logand word 67108863)) (target (+ source (if (< disp 33554432) disp (- disp 67108864)))))
        (require (> id 0) "E_LOOP: branch re-enters the entry frame")
        (require (cond
                   ((= (size jump) 1) (and (= (shr word 26) 5) (= target (pos (at (at f 3) id)))))
                   ((= (get jump 1) "fall") (= source (pos (at (at f 3) id))))
                   ((= (get jump 1) "label")
                    (let* ((o (ea-obj f)) (sym (ow-symbol o (get jump 2)))
                           (block (at (at f 1) (+ id 5))))
                      (and (= (logand word 4294966303) 3592355840)
                           (= (size (at block 2)) 0)
                           (= (tag sym) (ea-label (get f 8) (cat "%" (eu-text (at block 1)))))
                           (same-node? (at sym 1) (at o 4))
                           (= (pos (at sym 2)) (* 4 (pos (at (at f 3) id)))))))
                   (else
                    (let ((d (logand (shr word 5) 524287)) (opcode (logand word 4278190111)))
                      (and (= opcode (pos (at jump 1)))
                           (or (= (shr word 24) 180) (= (shr word 24) 181)
                               (= (shr word 24) 52) (= (shr word 24) 53)
                               (and (= (shr word 24) 84) (< (logand word 31) 14)))
                           (= (+ source (if (< d 262144) d (- d 524288))) (pos (at (at f 3) id)))))))
                 "E_TRANSLATION: bad block edge")))))

; Check new cross-block assignments independently of the allocator's
; available-register masks. A register is unavailable from every use
; back through all predecessors until its own definition. Existing
; same-block reuse was checked separately with inclusive intervals.
(defun av-registers ((f node) (preds node) (added node) (pinned node)) unit
  (let* ((owners (ea-list (size (at f 2)) "")) (n (size preds))
         (used (ea-list n "0")) (exclusive (ea-list n "0")) (visited (ea-list n "-1")))
    (each pinned (lambda ((b node)) unit (move (at used (pos b)) -1) (move (at exclusive (pos b)) -1)))
    (each added (lambda ((id node)) unit (set-tag! (at owners (pos id)) "exclusive")))
    (fold (i 0 (size owners)) (k 0)
      (let ((reg (ea-reg f i)))
        (when (>= reg 20)
          (let* ((ref (at (at (ea-at f i) 0) 2)) (start (get (at ref 0) 0))
                 (todo (one "" (node start))) (cursor (iv-num 0))
                 (new (found (at owners i))) (bit (shl 1 reg)))
            (require (<= reg (+ 20 (* 2 (pos (at f 19))))) "E_LIFETIME: unsaved register")
            (each (at ref 1) (lambda ((use node)) unit (push! todo use)))
            (while (< (pos cursor) (size todo))
              (let* ((bb (at todo (pos cursor))) (b (pos bb)))
                (tick cursor)
                (unless (= (pos (at visited b)) i)
                  (move (at visited b) i)
                  (require (= (logand (pos (at (if new used exclusive) b)) bit) 0)
                           "E_LIFETIME: overlapping register paths")
                  (move (at used b) (logior bit (pos (at used b))))
                  (when new (move (at exclusive b) (logior bit (pos (at exclusive b)))))
                  (unless (= (tag bb) start)
                    (each (at preds b) (lambda ((p node)) unit (push! todo p)))))))))) 0)
    (progn0)))
