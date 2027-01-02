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
(defun av-constant-reg ((code node) (pc node) (reg i64)) i64
  (let* ((first (av-word code pc)) (v (iv-num 0)))
    (require (= (logand first 4292870175) (+ 3531603968 reg)) "E_TRANSLATION: expected allocation constant")
    (move v (logand (shr first 5) 65535))
    (fold (i 1 4) (k 0)
      (when (= (logand (pos (at code (pos pc))) 4292870175) (+ 4068474880 reg (shl i 21)))
        (mo-step v (shl (logand (shr (av-word code pc) 5) 65535) (* i 16)))) 0)
    (pos v)))
(defun av-variable ((f node) (code node) (pc node) (x node)) unit
  (let* ((count0 (at x 4)) (ty (eu-text (at x 1))) (stride (eu-stride (ea-records f) ty)))
    (if (= (tag count0) "\"")
      (require (= (av-constant code pc) (ea-scalar (get x 3) (eu-text count0)))
               "E_TRANSLATION: changed allocation count")
      (av-memory code pc true (ea-off f (eu-num count0))))
    (cond
      ((= stride 1) (progn0))
      ((= stride 8)
       (av-expect code pc 3548249386) (av-expect code pc 3019898954)
       (av-expect code pc 3558866944) (av-expect code pc 3548246313))
      (else
       (require (> stride 0) "E_TRANSLATION: allocation stride")
       (require (= (av-constant-reg code pc 10) stride) "E_TRANSLATION: allocation stride")
       (av-expect code pc 2613738795) (av-expect code pc 3019898955)
       (av-expect code pc 3558866944) (av-expect code pc 2601155881)))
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
          ; A Q-aligned slot can leave padding after an eight-byte home.
          (while (>= j (size owners)) (put owners "-1"))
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
; A phi reads each incoming value on its predecessor, after any
; non-result-producing calls. Recheck the final x0..x7 assignments
; from the actual statements, independently of the interval cursors.
; A call result is defined after its own barrier. Stop at the defining
; block argument as well, including on a self edge.
(defun av-edge-defined ((b node) (id str)) bool
  (let ((pos0 (iv-num (- (size b) 1))) (done (node "")))
    (while (and (>= (pos pos0) 3) (not (found done)))
      (let* ((line (at b (pos pos0))) (s (if (= (head line) "try") (at line 1) (share line)))
             (bind (= (head s) "bind")))
        (cond
          ((and bind (= (get s 1) id)) (set-tag! done "defined"))
          ((or bind (= (head s) "do"))
           (let* ((x (at s (if bind 2 1))) (op (head x)))
             (require (and (not (and (= op "binary") (= (get x 1) "frem")))
                           (or (/= op "invoke") (begins (eu-callee x) "@llvm.lifetime.")
                               (ea-scalar-bitop x) (ea-crc-byte x)))
                      "E_LIFETIME: volatile edge crosses a call")))
          (else (progn0))))
      (mo-step pos0 -1))
    (or (found done)
        (fold (i 0 (size (at b 2))) (hit false) (or hit (= (get (at b 2) i) id))))))
(defun av-edge-calls ((f node)) unit
  (let* ((fn (at f 1)) (n (- (size fn) 5)))
    (when (> n 1)
      (let ((preds (ea-list n "")) (uses (node "")) (seen (ea-list n "-1")))
        (fold (b 0 n) (k 0)
          (av-edges (ea-end (ea-block fn b)) true (lambda ((edge node)) unit
            (push! (at preds (eu-num (at edge 0))) (iv-num b))
            (fold (i 1 (size edge)) (z 0)
              (when (integer? (get edge i))
                (let ((reg (ea-reg f (eu-num (at edge i)))))
                  (when (and (>= reg 0) (< reg 8))
                    (push! uses (one (get edge i) (iv-num b)))))) 0)
            (progn0))) 0)
        (each uses (lambda ((work node)) unit
          (let ((cursor (iv-num 0)))
            (while (< (pos cursor) (size work))
              (let ((b (pos (at work (pos cursor)))))
                (tick cursor)
                (unless (= (get seen b) (tag work))
                  (set-tag! (at seen b) (tag work))
                  (unless (av-edge-defined (ea-block fn b) (tag work))
                    (each (at preds b) (lambda ((p node)) unit (push! work p))))))))))))))
; Validate the actual scheduled instruction operands *after* precoloring.
; A precolored SSA operand is borrowed, even if its load is a no-op.
; All intermediate writes must stay out of the caller's live registers,
; including inputs first mentioned late in the schedule. x12 is reserved
; for addressing frame slots. Verify last writers by DAG identity.
(defun av-scalar-plan ((f node) (id i64) (x node)) unit
  (let* ((inputs (at x 1)) (seq (at x 2)) (owners (ea-list 16 "")) (cursor (iv-num 0)))
    (fold (i 0 (size seq)) (k 0)
      (let* ((v (at seq i)) (r (ao-reg v)) (root (= (+ i 1) (size seq)))
             (input (= (tag v) "ssa")) (scratch (and (>= r 8) (<= r 15) (/= r 12))))
        (each (ao-args v) (lambda ((a node)) unit
          (let ((src (ao-reg a)))
            (when (= (tag a) "ssa")
              (require (and (< (pos cursor) (size inputs)) (= (get inputs (pos cursor)) (get a 0)))
                       "E_TRANSLATION: scalar plan input changed")
              (tick cursor))
            (require (or (and (>= src 0) (< src 16) (same-node? a (at owners src)))
                         (and (= (tag a) "ssa") (= src (ea-reg f (eu-num (at a 0))))
                              (or (and (>= src 0) (< src 8)) (and (>= src 20) (<= src 28)))))
                     "E_LIFETIME: scalar operand overwritten"))))
        (when (and input root)
          (require (and (= (size seq) 1) (= (size inputs) 1) (= (get inputs 0) (get v 0)))
                   "E_TRANSLATION: scalar plan result changed")
          (tick cursor))
        (if scratch (set-at! owners r (share v))
          (require (and (or (and (>= r 0) (< r 8)) (and (>= r 20) (<= r 28)))
                        (if input (= r (ea-reg f (eu-num (at v 0)))) (and root (= r (ea-reg f id)))))
                   "E_LIFETIME: scalar plan overwrites an SSA register"))) 0)
    (require (= (pos cursor) (size inputs)) "E_TRANSLATION: unused scalar plan inputs")))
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
    (av-expect code pc 2847898621) (av-expect code pc 2432697341)
    (require (and (>= (pos (at f 19)) 0) (<= (pos (at f 19)) 4)) "E_TRANSLATION: saved pairs")
    (fold (i 0 (+ 1 (pos (at f 19)))) (k 0)
      ; STP xEven,xOdd,[sp,#-16]! in compact-unwind pair order.
      (av-expect code pc (+ 2847867872 (+ 20 (* 2 i)) (shl (+ 19 (* 2 i)) 10))) 0)
    (require (and (>= (ea-d-pairs f) 0) (<= (ea-d-pairs f) 4)) "E_TRANSLATION: FP saved pairs")
    (fold (i 0 (ea-d-pairs f)) (k 0)
      (av-expect code pc (+ 1841234912 (+ 9 (* 2 i)) (shl (+ 8 (* 2 i)) 10))) 0)
    (let ((space (av-space code pc)) (needed (pos (at f 5))))
      (require (and (>= space needed) (< (- space needed) 16) (= (rem space 16) 0))
               "E_TRANSLATION: frame size mismatch")
      (av-expect code pc 2432697331)
      ; Account for each store against the decoded SUB SP, including
      ; padding, without touching the saved registers above the frame.
      (when (and (ea-evaluator-frame f) (> space 0))
        (av-expect code pc 1325458448)
        (if (<= space 1024)
          (progn
            (fold (i 0 (shr space 5)) (k 0)
              (av-expect code pc (+ 2902458368 (shl (* i 2) 15) (shl 16 10) (shl 19 5) 16)) 0)
            (when (= (logand space 31) 16)
              (av-expect code pc (+ 1031798784 (shl (/ (- space 16) 16) 10) (shl 19 5) 16))))
          (progn
            (av-expect code pc 2853372905)
            (fold (i 0 (shr space 5)) (k 0) (av-expect code pc 2894151984) 0)
            (when (= (logand space 31) 16) (av-expect code pc 1031799088))))))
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
  (av-check-paths f preds added pinned false))
(defun av-check-paths ((f node) (preds node) (added node) (pinned node) (low bool)) unit
  (let* ((owners (ea-list (size (at f 2)) "")) (n (size preds))
         (used (ea-list n "0")) (exclusive (ea-list n "0")) (visited (ea-list n "-1")))
    (each pinned (lambda ((b node)) unit (move (at used (pos b)) -1) (move (at exclusive (pos b)) -1)))
    (each added (lambda ((id node)) unit (set-tag! (at owners (pos id)) "exclusive")))
    (fold (i 0 (size owners)) (k 0)
      (let ((reg (ea-reg f i)))
        (when (if low (and (>= reg 0) (< reg 8)) (>= reg 20))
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
                  (when (and low new)
                    (require (= (logand bit (ea-low-clobbers (ea-block (at f 1) b))) 0) "E_LIFETIME: volatile path clobber"))
                  (require (= (logand (pos (at (if new used exclusive) b)) bit) 0)
                           "E_LIFETIME: overlapping register paths")
                  (move (at used b) (logior bit (pos (at used b))))
                  (when new (move (at exclusive b) (logior bit (pos (at exclusive b)))))
                  (unless (= (tag bb) start)
                    (each (at preds b) (lambda ((p node)) unit (push! todo p)))))))))) 0)
    (progn0)))

; The two positive increments are each below 4096. The sum cannot
; overflow even at 32 bits. Check the proposed step against both
; original expressions before altering the latch or the block order.
(defun av-latch-increment ((first node) (last node) (update node)) unit
  (require (and (same-node? (at first 3) (at update 3))
                (= (get update 1) "add") (= (eu-text (at update 2)) "")
                (ir-immediate (at update 4))
                (= (- (integer (eu-text (at update 4))) (integer (eu-text (at last 4))))
                   (integer (eu-text (at first 4)))))
           "E_TRANSLATION: changed loop increment"))
; Decode the emitted TST. Its lane must have exactly one zero and span
; the original W/X width. Recover both values which make Z true and
; compare the unordered pair with the two source comparisons.
(defun av-point-test ((code node) (start i64) (src i64) (a node) (b node) (base i64)) unit
  (let* ((wide (= (get a 3) "i64")) (bits (if wide 64 32)) (pc (iv-num start))
         (mask (ea-mask bits)) (p (logand mask (integer (eu-text (at a 5)))))
         (q (logand mask (integer (eu-text (at b 5))))))
    (unless (= base 0)
      (av-expect code pc (+ (if wide 3506438144 1358954496) (shl base 10) (shl src 5) 9)))
    (let* ((word (pos (at code (pos pc)))) (rotate (logand (shr word 16) 63)))
      (require (< rotate bits) "E_TRANSLATION: invalid mask rotation")
      (av-expect code pc (+ (if wide 4064280576 1912602624) (shl rotate 16)
                            (shl (- bits 2) 10) (shl (if (= base 0) src 9) 5) 31))
      (let ((other (logand mask (+ base (shl 1 (- (- bits 1) rotate))))))
        (require (and (= (get a 3) (get b 3)) (= (get a 4) (get b 4))
                      (or (and (= p base) (= q other)) (and (= q base) (= p other))))
                 "E_TRANSLATION: changed equality set")))))
(defun av-conditional-words ((code node) (at0 i64) (ty str) (op str) (a i64) (b i64) (dst i64)) unit
  (let* ((pc (iv-num at0)) (instruction (cond ((= op "or") "orr") ((= op "xor") "eor") (else op))))
    (require (and (/= a 11) (/= b 11) (or (= ty "i32") (= ty "i64"))) "E_TRANSLATION: conditional register")
    (av-expect code pc (+ 2592079872 (shl 31 16) (shl b 5) 11))
    (av-expect code pc (+ (va64-sf (if (= ty "i32") "w" "x") (va64-base instruction))
                          (shl 11 16) (shl a 5) dst))))
; CCMP must test the second equality exactly when the first failed.
; NZCV=4 preserves Z on the short-circuit path. The edge checker
; separately validates both branches at the shared continuation.
(defun av-or-branch ((code node) (start i64) (src i64) (rhs i64) (test node) (x node)) unit
  (let* ((pc (iv-num start)) (kind (if (= (get test 3) "i64") "x" "w"))
         (mask (va64-logical kind (eu-text (at x 4)))))
    (av-expect code pc (+ (va64-sf kind 2986344448) mask (shl src 5) 9))
    (if (= rhs 10)
      (av-expect code pc (+ 3531603968 (shl (integer (eu-text (at test 5))) 5) 10))
      (require (= rhs 7) "E_TRANSLATION: invalid comparison literal register"))
    (av-expect code pc (+ (va64-sf kind 4198498304) (shl rhs 16) (shl 1 12) (shl 9 5) 4))))
; Only the call-free scalar subset may pin a literal. Recheck x7 against
; every slot and the finished instruction stream, including scratch
; writes and pair restores. Branch displacements are not registers.
(defun av-compare-register ((f node) (start i64) (value i64)) unit
  (let ((code (at (ea-obj f) 3)))
    (require (fold (i 0 (size (at f 2))) (ok true) (and ok (/= (ea-reg f i) 7)))
             "E_LIFETIME: occupied comparison register")
    (av-expect code (iv-num start) (+ 3531603968 (shl value 5) 7))
    (fold (i (+ start 1) (size code)) (k 0)
      (let ((w (pos (at code i))))
        (require (and (/= (shr w 26) 37) (/= (logand w 4294966303) 3594452992)
                      (or (= (shr w 26) 5) (= (shr w 24) 84) (/= (logand w 31) 7))
                      (not (and (= (logand w 977272832) 675282944) (= (logand (shr w 10) 31) 7))))
                 "E_LIFETIME: comparison register clobber")) 0)
    (progn0)))
; Decode the additional taken backedge against the actual operands and
; destination in the original header. Its false path still visits that
; header, including the original exit and all subsequent checks.
(defun av-latch-branch ((f node) (header i64) (start i64)) unit
  (let* ((b (ea-active-block (ea-block (at f 1) header))) (test (at (at b 3) 2))
         (end (ea-end b)) (code (at (ea-obj f) 3)) (pc (iv-num start))
         (lhs (ea-reg f (pos (at test 4)))) (rhs (ea-reg f (pos (at test 5)))))
    (require (and (= (size b) 5) (= (head end) "branch") (= (size (at end 2)) 1)
                  (= (get end 1) (get (at b 3) 1)) (= (eu-text (at test 2)) "ult")
                  (= (get (at b 2) 0) (get test 4))) "E_TRANSLATION: changed loop predicate")
    (av-expect code pc (+ (if (= (get test 3) "i32") 1795162112 3942645760)
                          (shl rhs 16) (shl lhs 5) 31))
    (let* ((branch (av-word code pc)) (off (logand (shr branch 5) 524287))
           (target (pos (at (at f 3) (pos (at (at end 2) 0))))))
      (require (and (= (logand branch 4278190111) 1409286147) (>= off 262144)
                    (= (+ (+ start 1) (- off 524288)) target))
               "E_TRANSLATION: changed loop branch"))))
; Verify saved vector assignments in SSA definition order, independently
; of the allocator's choice of free registers. The high half of each
; register is volatile. A fixed range or a call in the block is unsafe.
(defun av-saved-vectors ((f node)) unit
  (let* ((ends (ea-list 8 "-1")) (fun (at f 1)) (needed (iv-num 0))
         (checked (ea-list (- (size fun) 5) "")))
    (fold (id 0 (size (at f 2))) (k 0)
      (let ((r (ea-q-reg f id)))
        (when (and (>= r 8) (< r 16))
          (let* ((slot (at (ea-at f id) 0)) (live (at slot 2)) (prior (at ends (- r 8)))
                 (block (if (= (size fun) 6) 0 (pos (at (at live 0) 0)))))
            (require (and (ea-q-eligible slot) (not (found (at live 0)))
                          (< (pos prior) id) (>= (pos live) id)) "E_LIFETIME: overlapping saved vector")
            (unless (found (at checked block))
              (require (ea-q-block-ok (ea-active-block (ea-block fun block))) "E_LIFETIME: SIMD call barrier")
              (set-tag! (at checked block) "ok"))
            (move prior (pos live))
            (move needed (dt-max (pos needed) (/ (- r 6) 2)))))) 0)
    (require (= (pos needed) (ea-d-pairs f)) "E_TRANSLATION: missing vector saves")))
; Reconstruct live paths of caller-saved vector assignments without
; consulting the allocator's occupancy masks or its traversal order.
(defun av-vector-paths ((f node) (preds node) (added node)) unit
  (let* ((used (ea-list (size preds) "0")) (visited (ea-list (size preds) "-1")))
    (each added (lambda ((v node)) unit
      (let* ((id (pos v)) (slot (at (ea-at f id) 0)) (ref (at slot 2))
             (q (ea-q-reg f id)) (bit (shl 1 q)) (start (get (at ref 0) 0))
             (todo (one "" (node start))) (cursor (iv-num 0)))
        (require (and (>= q 20) (< q 28) (ea-q-eligible slot)) "E_LIFETIME: vector register")
        (each (at ref 1) (lambda ((use node)) unit (push! todo use)))
        (while (< (pos cursor) (size todo))
          (let* ((bb (at todo (pos cursor))) (b (pos bb)))
            (tick cursor)
            (unless (= (pos (at visited b)) id)
              (move (at visited b) id)
              (require (and (ea-q-block-ok (ea-block (at f 1) b))
                            (= (logand bit (pos (at used b))) 0)) "E_LIFETIME: vector path clobber")
              (move (at used b) (logior bit (pos (at used b))))
              (unless (= (tag bb) start)
                (each (at preds b) (lambda ((p node)) unit (push! todo p))))))))))))
