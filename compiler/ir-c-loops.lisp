; Opt-in loop rules for the checked, closed C-family frontend. Only
; complete, typed CFGs from the normal frontend enter these matchers.
; Neither source spelling nor a function's name selects an algorithm.
(defun nx-known ((name str)) bool
  (or (nc-in name "rolling-hash trailing-count half-sum ceil-power shift-product pointer-identity varying-load scalar-map")
      (nc-in name "repeat-rotate ring-advance shift-xor repeat-square saturating-step repeated-quotient range-xor")
      (nc-in name "count-multiples masked-sum subset-count block-copy block-fill volatile-series fibonacci-doubling")
      (nc-in name "saturating-byte-sum fp64-map periodic-byte-sum affine-sum absorbing-byte-and abs-interval-sum")
      (nc-in name "divisor-pair-count prefix-total")))
(defun nx-layout ((fn node) (join-index i64)) bool
  (and (nr-exported fn) (<= (size (at fn 4)) 96) (<= (size fn) 24)
       (<= (eu-num (at fn 3)) 8)
       (fold (i 5 (size fn)) (ok true)
         (let ((b (at fn i)))
           (and ok (= (size (at b 2)) (if (= i join-index) 1 0))
                (fold (j 3 (- (size b) 1)) (valid true)
                  (let ((s (at b j)))
                    (and valid (not (and (= (head s) "bind") (= (head (at s 2)) "freeze")))))))))))
(defun nx-clean ((fn node)) bool (nx-layout fn -1))
(defun nx-binary ((c node) (x node)) node
  (let ((a (nr-value c (at x 3))) (b (nr-value c (at x 4))))
    (if (and (found a) (found b)) (two (get x 1) a b) (missing))))
(defun nx-event ((c node) (v node)) node (push! (at c 6) (share v)) v)
(defun nx-rhs ((c node) (ty str) (x node) (phase str)) node
  (let ((op (head x)))
    (cond
      ((and (= op "compare") (= (get x 1) "icmp") (nc-in (get x 3) "i1 i32 i64")
            (nc-in phase "body entry"))
       (let ((a (nr-value c (at x 4))) (b (nr-value c (at x 5))))
         (if (and (found a) (found b)) (two (eu-text (at x 2)) a b) (missing))))
      ((and (= phase "body") (= ty "i64") (= op "cast") (= (get x 1) "zext")
            (= (eu-text (at x 2)) "") (= (get x 3) "i1"))
       (one "indicator" (nr-value c (at x 4))))
      ((and (= phase "condition") (= ty "i64") (= op "binary") (= (eu-text (at x 2)) "")
            (nc-in (get x 1) "and shl sub"))
       (let ((v (nx-binary c x)))
         ; A variable shift is partial. It must be the one guarded by
         ; an unsigned count < 64, not an unused extra operation.
         (when (= (get x 1) "shl") (push! (at c 6) (share v))) v))
      ((and (nc-in phase "condition body") (= ty "i64") (= op "cast") (= (get x 1) "zext")
            (= (eu-text (at x 2)) "") (= (get x 3) "i32"))
       (one "wide" (nr-value c (at x 4))))
      ((and (= phase "body") (= ty "i32") (= op "cast") (= (get x 1) "zext")
            (= (eu-text (at x 2)) "") (= (get x 3) "i8"))
       (one "extend-byte" (nr-value c (at x 4))))
      ((and (= phase "body") (= op "cast") (= ty "i64") (= (get x 1) "zext")
            (= (eu-text (at x 2)) "") (= (get x 3) "i8"))
       (one "unsigned-byte" (nr-value c (at x 4))))
      ((and (= phase "body") (= op "invoke") (= (size x) 7) (nr-plain-call x))
       (let* ((summary (lookup (at c 1) (eu-callee x))) (arg0 (nr-value c (ea-param x 0))))
         (if (and (>= (size summary) 3) (found arg0) (= (get summary 1) ty)
                  (= (get summary 2) (ea-param-ty x 0)))
           (nx-event c (two (get summary 0) summary arg0)) (missing))))
      ((and (= phase "body") (= op "offset") (= ty "ptr") (= (size x) 6)
            (= (eu-text (at x 1)) "") (= (eu-text (at x 2)) "i32")
            (= (get x 3) "ptr") (= (get (at x 5) 0) "i64"))
       (two "word-at" (nr-value c (at x 4)) (nr-value c (at (at x 5) 1))))
      ((and (= phase "body") (= op "read") (= ty "i32") (= (size x) 4)
            (= (eu-text (at x 1)) "") (= (get x 3) "4"))
       (nx-event c (one "load32" (nr-value c (at x 2)))))
      ((and (= phase "body") (iv-arity x "read" 3) (= ty "i64")
            (= (eu-text (at x 1)) "") (= (get x 3) "8"))
       (let ((addr (nr-value c (at x 2))))
         (if (= (tag addr) "at64") (nx-event c (one "load64" addr)) (missing))))
      ((and (= phase "body") (iv-arity x "offset" 5) (= ty "ptr")
            (= (eu-text (at x 1)) "") (= (eu-text (at x 2)) "double")
            (= (get x 3) "ptr") (= (get (at x 5) 0) "i64"))
       (two "fp-at" (nr-value c (at x 4)) (nr-value c (at (at x 5) 1))))
      ((and (= phase "body") (iv-arity x "read" 3) (= ty "double")
            (= (eu-text (at x 1)) "") (= (get x 3) "8"))
       (nx-event c (one "load-fp" (nr-value c (at x 2)))))
      ((and (= phase "body") (= op "offset") (= ty "ptr") (= (size x) 6)
            (= (eu-text (at x 1)) "") (= (get x 3) "ptr") (= (get (at x 5) 0) "i64")
            (nc-in (eu-text (at x 2)) "i8 i64"))
       (let ((base (nr-value c (at x 4))) (index (nr-value c (at (at x 5) 1))))
         (if (and (= (tag base) "arg") (found index))
           (two (if (= (eu-text (at x 2)) "i8") "indexed" "at64") base index) (missing))))
      ((and (= phase "body") (iv-arity x "invoke" 7) (nr-plain-call x)
            (= ty "i64") (= (ea-param-ty x 0) "ptr") (= (ea-param-ty x 1) "i64")
            (= (eu-text (at (at x 7) 1)) ""))
       (let ((info (lookup (at c 1) (eu-callee x))))
         (if (and (found info) (= (get info 0) "volatile-series"))
           (nx-event c (add (two "store64" info (nr-value c (ea-param x 0))) (nr-value c (ea-param x 1))))
           (missing))))
      ((and (= phase "body") (or (= op "offset") (= op "read"))) (nr-scan-rhs c ty x))
      (else (missing)))))
(defun nx-context ((fn node)) node
  (let ((c (nr-context fn (node ""))))
    (set-tag! c "closed-word") (push! c (node "")) c))
(defun nx-symbolize ((c node) (count i64)) node
  (let ((ids (at c 4)) (cells (at c 3)))
    (if (and (= (size ids) count)
             (fold (i 0 count) (ok true) (and ok (nr-simple (at cells (pos (at ids i)))))))
      (progn
        (push! c (copy cells))
        (each ids (lambda ((id node)) unit (set-at! cells (pos id) (one "variable" id))))
        c)
      (missing))))
(defun nx-state ((fn node) (count i64)) node
  (let ((c (nx-context fn)))
    (if (and (nr-jump (at fn 5) 1) (nr-run c (at fn 5) "entry"))
      (nx-symbolize c count) (missing))))
(defun nx-test ((c node) (b node)) node (nr-value c (at (ea-end b) 1)))
(defun nx-clear ((c node)) bool (and (= (size (at c 5)) 0) (= (size (at c 6)) 0)))
(defun nx-reads-zero ((e node) (id i64)) bool
  (and (= (tag e) "ne") (nr-symbol (at e 0) id) (nr-lit (at e 1) 0)))

; Both short-circuit branches must reach the very same exit. The
; returned counter is the only mutable location on every path.
(defun nx-trailing ((fn node) (c node) (id i64) (first node) (second node) (step node)) node
  (if (and (= (get fn 2) "i32") (nr-lit (at (at c 7) id) 0)
           (= (tag first) "ult") (nr-symbol (at first 0) id) (nr-lit (at first 1) 64)
           (= (size (at c 6)) 1) (= (tag second) "eq") (nr-lit (at second 1) 0)
           (nr-lit (nr-other step "add" id) 1)
           (let ((value (at second 0)) (shift (at (at c 6) 0)))
             (and (= (tag value) "and") (nr-argument (at value 0) 0)
                  (same-node? shift (at value 1)) (= (tag shift) "shl") (nr-lit (at shift 0) 1)
                  (= (tag (at shift 1)) "wide") (nr-symbol (at (at shift 1) 0) id))))
    (nr-build fn "trailing-count" (node "")
      "(entry ()
         ($n i64 (invoke \"\" \"\" \"\" \"@llvm.cttz.i64\" \"\" (i64 \"\" 0) (i1 \"\" \"false\")))
         ($r i32 (cast trunc \"\" i64 $n)) (return $r))")
    (missing)))
(defun nx-limits ((fn node)) node
  (let ((c (nx-state fn 1)))
    (if (and (found c) (nr-branch (at fn 6) 2 4) (nr-branch (at fn 7) 3 4)
             (nr-jump (at fn 8) 1) (= (head (ea-end (at fn 9))) "return")
             (nr-run c (at fn 6) "condition") (nr-run c (at fn 7) "condition")
             (nr-run c (at fn 9) "exit") (nr-run c (at fn 8) "body")
             (= (size (at c 5)) 0))
      (let* ((id (pos (at (at c 4) 0))) (first (nx-test c (at fn 6))) (second (nx-test c (at fn 7)))
             (step (at (at c 3) id)))
        (cond
          ((not (nr-symbol (nx-test c (at fn 9)) id)) (missing))
          ((= (get fn 2) "i32") (nx-trailing fn c id first second step))
          ((and (nx-clear c) (nr-lit (at (at c 7) id) 1)
                (= (tag first) "ult") (nr-symbol (at first 0) id) (nr-argument (at first 1) 0)
                (nx-reads-zero second id) (nr-shift-by-one step "shl" id))
           ; 2^ceil(log2 x), with y=1 at x=0 and y=0 on overflow.
           ; Mask the variable shift even when the zero result wins.
           (nr-build fn "ceil-power" (node "")
             "(entry () ($m i64 (binary sub \"\" 0 \"1\"))
                ($z i64 (invoke \"\" \"\" \"\" \"@llvm.ctlz.i64\" \"\" (i64 \"\" $m) (i1 \"\" \"false\")))
                ($delta i64 (binary sub \"\" \"64\" $z))
                ($shift i64 (binary and \"\" $delta \"63\"))
                ($y i64 (binary shl \"\" \"1\" $shift))
                ($large i1 (compare icmp \"ugt\" i64 0 \"-9223372036854775808\"))
                (branch $large (1) (2)))
              (overflow () (return \"0\"))
              (ok () (return $y))"))
          (else (missing))))
      (missing))))

; From independent copies of the initial cell state, replay both
; successors and the common latch. No assumption about slot numbering.
(defun nx-arm ((c node) (b node) (latch node)) node
  (let ((branch0 (copy c)))
    (fold (j 2 7) (k 0) (set-at! branch0 j (copy (at c j))) 0)
    (if (and (nr-run branch0 b "body") (nr-run branch0 latch "body") (nx-clear branch0))
      (at branch0 3) (missing))))
(defun nx-product ((fn node)) node
  (let ((c (nx-state fn 3)))
    (if (and (found c) (nr-branch (at fn 6) 2 6) (nr-branch (at fn 7) 3 4)
             (nr-jump (at fn 8) 5) (nr-jump (at fn 9) 5) (nr-jump (at fn 10) 1)
             (= (head (ea-end (at fn 11))) "return")
             (nr-run c (at fn 6) "condition") (nr-run c (at fn 7) "condition")
             (nr-run c (at fn 11) "exit") (nx-clear c))
      (let* ((test (nx-test c (at fn 6))) (bit (nx-test c (at fn 7))) (out (nx-test c (at fn 11)))
             (odd (nx-arm c (at fn 8) (at fn 10))) (even (nx-arm c (at fn 9) (at fn 10))))
        (if (and (= (tag test) "ne") (= (tag (at test 0)) "variable") (= (tag out) "variable")
                 (= (size odd) (size (at c 3))) (= (size even) (size (at c 3))))
          (let* ((b (pos (at (at test 0) 0))) (s (pos (at out 0))) (initial (at c 7))
                 (a (fold (i 0 3) (n -1)
                       (let ((v (pos (at (at c 4) i)))) (if (or (= v s) (= v b)) n v)))))
            (if (and (/= b s) (>= a 0) (nr-lit (at test 1) 0)
                     (= (tag bit) "ne") (nr-lit (at bit 1) 0) (nr-lit (nr-other (at bit 0) "and" b) 1)
                     (nr-register-arg (at initial a) "i64" fn) (nr-register-arg (at initial b) "i64" fn)
                     (nr-lit (at initial s) 0) (nr-symbol (at even s) s) (nr-symbol (nr-other (at odd s) "add" s) a)
                     (nr-shift-by-one (at odd a) "shl" a) (nr-shift-by-one (at even a) "shl" a)
                     (nr-shift-by-one (at odd b) "lshr" b) (nr-shift-by-one (at even b) "lshr" b))
              (nr-build fn "shift-product" (two "" (nr-binds (at initial a) "$a") (nr-binds (at initial b) "$b"))
                "(entry () ($v i64 (binary mul \"\" $a $b)) (return $v))")
              (missing)))
          (missing)))
      (missing))))

; Adding x and all of its logical right shifts gives 2*x-popcount(x).
; A set bit at k contributes exactly 2^(k+1)-1 in the word ring.
(defun nx-halves ((fn node) (q node)) node
  (if (and (= (tag q) "ne") (nr-lit (at q 4) 0) (nr-lit (at q 3) 0)
           (nr-register-arg (at q 2) "i64" fn)
           (= (size (at q 6)) 0) (= (size (at q 7)) 0) (= (size (at q 8)) 0)
           (nr-shift-by-one (at (at q 5) 0) "lshr" (pos (at q 0)))
           (nr-symbol (nr-other (at (at q 5) 1) "add" (pos (at q 1))) (pos (at q 0))))
    (nr-build fn "half-sum" (one "" (nr-binds (at q 2) "$x"))
      "(entry ()
        ($bits i64 (invoke \"\" \"\" \"\" \"@llvm.ctpop.i64\" \"\" (i64 \"\" $x)))
        ($twice i64 (binary add \"\" $x $x))
        ($v i64 (binary sub \"\" $twice $bits)) (return $v))")
    (missing)))
(defun nx-rolling ((fn node) (q node)) node
  (if (and (= (tag q) "ult") (= (get fn 2) "i64") (nr-lit (at q 2) 0)
           (= (size (at q 6)) 0) (= (size (at q 7)) 0) (= (size (at q 8)) 1)
           (nr-register-arg (at q 3) "i64" fn) (nr-register-arg (at q 4) "i64" fn)
           (nr-lit (nr-other (at (at q 5) 0) "add" (pos (at q 0))) 1))
    (let* ((step (at (at q 5) 1)) (addr (at (at q 8) 0)))
      (if (and (= (tag step) "add") (= (tag addr) "indexed")
               (nr-register-arg (at addr 0) "ptr" fn) (nr-symbol (at addr 1) (pos (at q 0)))
               (= (tag (at step 1)) "unsigned-byte") (= (tag (at (at step 1) 0)) "byte")
               (same-node? addr (at (at (at step 1) 0) 0))
               (nr-register-arg (nr-other (at step 0) "mul" (pos (at q 1))) "i64" fn))
        (add (add (two "rolling-hash" (at addr 0) (at q 4))
                  (nr-other (at step 0) "mul" (pos (at q 1)))) (at q 3))
        (missing)))
    (missing)))

; Split into four independent recurrences with factor a^4. The original
; seed has weight 1 in lane 0. Horner recombination restores the order
; of all bytes. The scalar tail never reads beyond the supplied span.
(defun nx-emit-rolling ((obj node) (plan node)) unit
  (fold (i 0 4) (k 0) (nr-word-arg obj (+ i 9) (at plan i)) 0)
  (va64-append obj "lsr x13,x10,#2
cbz x13,LhashTail
mul x14,x11,x11
mul x14,x14,x14
mov x15,#0
mov x16,#0
mov x17,#0
LhashLoop:
ldrb w0,[x9]
ldrb w1,[x9,#1]
ldrb w2,[x9,#2]
ldrb w3,[x9,#3]
add x9,x9,#4
madd x15,x15,x14,x0
madd x16,x16,x14,x1
madd x17,x17,x14,x2
madd x12,x12,x14,x3
subs x13,x13,#1
b.ne LhashLoop
madd x15,x15,x11,x16
madd x15,x15,x11,x17
madd x12,x15,x11,x12
and x10,x10,#3
LhashTail:
cbz x10,LhashDone
LhashByte:
ldrb w0,[x9]
add x9,x9,#1
madd x12,x12,x11,x0
subs x10,x10,#1
b.ne LhashByte
LhashDone:
mov x0,x12
ret
"))
; Closed pointer identity, direct nonvolatile read and wrapping i32
; multiply-add. Record the exact provider for final linker inspection.
(defun nx-provider ((fn node) (name str)) node
  (let* ((b (at fn 5)) (ret (ea-end b)) (ty (get fn 2)) (arg0 (ea-slot-type fn 0))
         (a (at b 3)) (info (two name (node "pending") (node ty))))
    (put info arg0)
    (when (and (iv-arity ret "return" 1) (= (eu-text (at (at (at fn 1) 1) 3)) ""))
      (cond
        ((and (= ty "ptr") (= arg0 "ptr") (nr-bare b) (= (get ret 1) "0"))
         (set-tag! (at info 0) "pointer-identity"))
        ((and (= ty "i32") (= arg0 "ptr") (= (size b) 5) (iv-arity a "bind" 2)
              (= (get ret 1) (get a 1)) (iv-arity (at a 2) "read" 3)
              (= (eu-text (at (at a 2) 1)) "") (= (get (at a 2) 2) "0") (= (get (at a 2) 3) "4"))
         (set-tag! (at info 0) "varying-load"))
        ((and (= ty "double") (= arg0 "double") (= (size b) 6) (iv-arity a "bind" 2)
              (iv-arity (at b 4) "bind" 2) (= (get ret 1) (get (at b 4) 1))
              (= (ea-slot-type fn (eu-num (at a 1))) "double"))
         (let ((x (at a 2)) (y (at (at b 4) 2)))
           (when (and (iv-arity x "binary" 4) (iv-arity y "binary" 4)
                      (= (get x 1) "fadd") (= (get y 1) "fmul")
                      (= (eu-text (at x 2)) "") (= (eu-text (at y 2)) "")
                      (= (get x 3) "0") (= (get y 3) (get a 1))
                      (= (get x 4) "\"") (= (get y 4) "\""))
             (set-tag! (at info 0) "fp64-map")
             (push! info (iv-num (ea-real (eu-text (at x 4)) false)))
             (push! info (iv-num (ea-real (eu-text (at y 4)) false))))))
        ((and (= ty "i32") (= arg0 "i32") (= (size b) 6) (iv-arity a "bind" 2)
              (iv-arity (at b 4) "bind" 2) (= (get ret 1) (get (at b 4) 1))
              (= (ea-slot-type fn (eu-num (at a 1))) "i32"))
         (let ((x (at a 2)) (y (at (at b 4) 2)))
           (when (and (nr-total-op x) (nr-total-op y) (= (get x 1) "mul") (= (get y 1) "add")
                      (= (get x 3) "0") (= (get y 3) (get a 1)) (ir-immediate (at x 4)) (ir-immediate (at y 4)))
             (set-tag! (at info 0) "scalar-map")
             (put info (eu-text (at x 4))) (put info (eu-text (at y 4))))))
        (else (progn0))))
    (if (= (get info 0) "pending") (missing) info)))
(defun nx-providers ((p node) (c node) (bounds node) (policy node)) node
  (let ((table (node "")))
    (when (> (size (at policy 0)) 0)
      (nx-memory-providers table p c bounds policy)
      (each p (lambda ((fn node)) unit
        (when (and (nx-clean fn) (= (size fn) 6) (= (get fn 3) "1"))
          (let ((info (nx-provider fn (eu-text (at (at fn 1) 0)))))
            (when (and (found info) (opt-enabled policy (get info 0))
                 (fold (i 0 (size c)) (ok false)
                   (let ((decl (at c i)))
                     (or ok (and (iv-arity decl "extern" 5) (= (eu-text (at decl 1)) (tag info))
                                 (= (get decl 2) (get info 1)) (= (eu-text (at decl 3)) "")
                                 (= (eu-text (at decl 4)) "") (= (head (at decl 5)) (get info 2))
                                 (= (eu-text (at (at decl 5) 1)) ""))))))
              (push! table info)))))))
    table))
(defun nx-word-map ((fn node) (q node)) node
  (let* ((events (at q 8)) (i (pos (at q 0))) (a (pos (at q 1)))
         (term (nr-other (at (at q 5) 1) "add" a)) (count (size events)))
    (if (and (= (tag q) "ult") (nr-lit (at q 2) 0) (nr-lit (at q 3) 0)
             (= (size (at q 6)) 0) (= (size (at q 7)) 0) (or (= count 1) (= count 2))
             (nr-register-arg (at q 4) "i64" fn) (nr-lit (nr-other (at (at q 5) 0) "add" i) 1)
             (= (tag term) "wide") (same-node? (at term 0) (at events (- count 1))))
      (let* ((first (at events 0)) (last (at term 0))
             (call (cond ((and (= count 1) (= (tag first) "varying-load")) (share first))
                         ((and (= count 2) (= (tag first) "pointer-identity")
                               (= (tag last) "load32") (same-node? first (at last 0))) (share first))
                         ((and (= count 2) (= (tag first) "load32") (= (tag last) "scalar-map")
                               (same-node? first (at last 1))) last)
                         (else (missing))))
             (address (if (= (tag first) "load32") (at first 0)
                          (if (found call) (at call 1) (missing)))))
        (if (and (found call) (= (tag address) "word-at")
                 (nr-register-arg (at address 0) "ptr" fn) (nr-symbol (at address 1) i))
          (add (two (tag call) (at address 0) (at q 4)) (at call 0)) (missing)))
      (missing))))
; One read per input word. Independent pairwise widening accumulators
; retain all high bits. Arithmetic in the mapped value wraps at 32 bits
; before zero-extension, including the tail.
(defun nx-emit-words ((obj node) (plan node)) unit
  (let* ((map0 (= (tag plan) "scalar-map")) (info (at plan 2)) (lines (node "")))
    (nr-word-arg obj 9 (at plan 0)) (nr-word-arg obj 10 (at plan 1))
    (when map0
      (arm-imm obj 4 (logand (integer (get info 3)) 4294967295))
      (arm-imm obj 5 (logand (integer (get info 4)) 4294967295))
      (arm-imm obj 7 4294967295)
      (put lines "dup v4.4s,w4\ndup v5.4s,w5"))
    (put lines "mov x0,#0")
    (put lines (if map0 "lsr x11,x10,#4" "lsr x11,x10,#5"))
    (put lines "cbz x11,LwordTail")
    ; Avoid a critical path through the preceding pairwise addition.
    ; Plain loads use all eight caller-saved accumulators. The map
    ; already occupies v4/v5 and has independent multiplies and adds.
    (fold (i 0 (if map0 4 8)) (k 0)
      (put lines (cat3 "movi v" (decimal i) ".16b,#0")) 0)
    (put lines "LwordLoop:")
    (unless map0 (put lines "ldp q22,q23,[x9,#96]\nldp q20,q21,[x9,#64]"))
    (put lines "ldp q18,q19,[x9,#32]")
    (put lines (if map0 "ldp q16,q17,[x9],#64" "ldp q16,q17,[x9],#128"))
    (when map0
      (each (read-all "v16.4s v17.4s v18.4s v19.4s") (lambda ((r node)) unit
        (put lines (cat4 "mul " (tag r) "," (cat (tag r) ",v4.4s")))
        (put lines (cat4 "add " (tag r) "," (cat (tag r) ",v5.4s"))))))
    (fold (i 0 (if map0 4 8)) (k 0)
      (put lines (cat4 "uadalp v" (decimal i) ".2d,v" (cat (decimal (+ i 16)) ".4s"))) 0)
    (put lines "subs x11,x11,#1\nb.ne LwordLoop")
    (unless map0
      (put lines "add v0.2d,v0.2d,v4.2d
add v1.2d,v1.2d,v5.2d
add v2.2d,v2.2d,v6.2d
add v3.2d,v3.2d,v7.2d"))
    (put lines "add v0.2d,v0.2d,v2.2d
add v1.2d,v1.2d,v3.2d
add v0.2d,v0.2d,v1.2d
addp d0,v0.2d
fmov x0,d0")
    (put lines (if map0 "and x10,x10,#15" "and x10,x10,#31"))
    (put lines "LwordTail:
cbz x10,LwordDone
LwordScalar:
ldr w11,[x9],#4")
    (when map0 (put lines "madd x11,x11,x4,x5\nand x11,x11,x7"))
    (put lines "add x0,x0,x11
subs x10,x10,#1
b.ne LwordScalar
LwordDone:
ret")
    (va64-append obj (join lines "\n"))))
; Recover the pre-test value of an unsigned post-decrement. The update
; happens even at zero, but that final value must be private and dead.
(defun nx-down ((c node) (header node) (exit0 node)) node
  (if (and (= (head (ea-end exit0)) "return") (nr-run c header "body")
           (nr-run c exit0 "exit") (nx-clear c))
    (let ((test (nx-test c header)) (x (nx-test c exit0)))
      (if (and (= (tag x) "variable") (= (tag test) "ne") (= (tag (at test 0)) "variable")
               (nr-lit (at test 1) 0))
        (let* ((a (at x 0)) (b (at (at test 0) 0)) (next (at (at c 3) (pos b)))
               (initial (at c 7)))
          (if (and (/= (pos a) (pos b)) (nr-symbol (at (at c 3) (pos a)) (pos a))
                   (nr-shift-by-one next "sub" (pos b))
                   (= (tag (at initial (pos a))) "arg") (= (tag (at initial (pos b))) "arg"))
            (add (add (two "down" a b) (at initial (pos a))) (at initial (pos b)))
            (missing)))
        (missing)))
    (missing)))
(defun nx-count-names ((down node)) node
  (two "" (nr-binds (at down 2) "$x") (nr-binds (at down 3) "$n")))
(defun nx-preserve-count ((down node) (state node)) bool
  (let ((b (pos (at down 1))))
    (and (> (size state) b) (nr-shift-by-one (at state b) "sub" b))))
(defun nx-shift-count ((x node) (op str) (id i64)) i64
  (if (and (= (tag x) op) (nr-symbol (at x 0) id) (= (tag (at x 1)) "lit"))
    (integer (eu-text (at (at x 1) 0))) 0))
; Over bit vectors, (I+S)^(2^j) = I+S^(2^j) and S^64=0.
; For each bit of the repetition count the two expressions are total.
(defun nx-bit-plan ((kind str) (down node) (distance i64)) node
  (add (two kind (at down 2) (at down 3)) (iv-num distance)))
(defun nx-emit-bits ((obj node) (plan node)) unit
  (let ((x (pos (at (at plan 0) 0))) (n (pos (at (at plan 1) 0))) (k (pos (at plan 2))))
    (require (and (< x 8) (< n 8) (> k 0) (< k 64)) "E_TRANSLATION: invalid word shift")
    (if (= (tag plan) "repeat-rotate")
      (progn
        ; RORV takes the low six bits of -n*k. Read both parameters
        ; before overwriting x0, even when they refer to the same input.
        (if (= k 1) (ao-rr obj (ao-op "-") 9 31 n)
          (progn (arm-imm obj 9 (- 64 k)) (ao-rr obj (ao-op "*") 9 9 n)))
        (ao-rr obj 2596285440 0 x 9))
      (progn
        (ea-mov obj 10 n)
        (ea-mov obj 0 x)
        (fold (j 0 6) (z 0)
          (let ((shift (shl k j)))
            (when (< shift 64)
              ; tst x10,#(1<<j); eor x2,x0,x0,lsl #shift; csel x0,x2,x0,ne
              (arm-word obj (+ 4064280607 (shl (logand (- 64 j) 63) 16) (shl 10 5)))
              (ao-rr obj (+ 3388997632 (shl shift 10)) 2 0 0)
              (arm-word obj 2592084032)) 0))
        (progn0)))
    (arm-word obj 3596551104)))
; An even base gains at least 2^n factors of two. An odd base
; squared once is 1 mod 8, then each squaring fixes one more bit.
(defun nx-square ((fn node) (names node)) node
  (nr-build fn "repeat-square" names
    "(entry ()
       ($bit i64 (binary and \"\" $x \"1\"))
       ($odd i1 (compare icmp \"ne\" i64 $bit \"0\"))
       ($limit i64 (choose i1 $odd \"62\" \"6\"))
       ($stable i1 (compare icmp \"uge\" i64 $n $limit))
       (branch $stable (1) (2 $x $n)))
     (fixed () (return $bit))
     (test (($value i64) ($count i64))
       ($done i1 (compare icmp \"eq\" i64 $count \"0\"))
       (branch $done (4) (3)))
     (step ()
       ($square i64 (binary mul \"\" $value $value))
       ($less i64 (binary sub \"\" $count \"1\"))
       (jump (2 $square $less)))
     (exit () (return $value))"))
(defun nx-repeat ((fn node)) node
  (let* ((c (nx-state fn 2))
         (down (if (and (found c) (nr-branch (at fn 6) 2 3) (nr-jump (at fn 7) 1))
                 (nx-down c (at fn 6) (at fn 8)) (missing))))
    (if (and (found down) (nr-run c (at fn 7) "body") (nx-clear c)
             (nx-preserve-count down (at c 3)))
      (let* ((a (pos (at down 0))) (step (at (at c 3) a)) (names (nx-count-names down))
             (distance (nx-shift-count (nr-other step "xor" a) "shl" a)))
        (cond
          ((nr-symbol (nr-other step "mul" a) a) (nx-square fn names))
          ((and (> distance 0) (< distance 64)) (nx-bit-plan "shift-xor" down distance))
          ((= (tag step) "or")
           (let ((s (nx-shift-count (at step 0) "shl" a))
                 (r (nx-shift-count (at step 1) "lshr" a)))
             (if (and (> s 0) (> r 0) (= (+ s r) 64))
               (nx-bit-plan "repeat-rotate" down s)
               (missing))))
          (else (missing))))
      (missing))))
; The zero-divisor arm of an unsigned operation must dominate the
; entire loop. Extract the actual operand, not just a nonzero fact.
(defun nx-zero-guard ((c node) (entry node)) node
  (if (and (nr-run c entry "entry") (nx-clear c))
    (let ((p (nx-test c entry)))
      (if (and (= (tag p) "eq") (nr-lit (at p 1) 0) (= (tag (at p 0)) "ne")
               (nr-lit (at (at p 0) 1) 0) (= (tag (at (at p 0) 0)) "arg"))
        (at (at p 0) 0) (missing)))
    (missing)))
(defun nx-via ((b node) (target i64)) bool (and (nr-bare b) (nr-jump b target)))
(defun nx-reduce-division ((fn node)) node
  (let* ((c (nx-context fn)) (entry (at fn 5))
         (d (if (nr-branch entry 1 2) (nx-zero-guard c entry) (missing))))
    (if (and (found d) (nr-run c (at fn 6) "exit") (= (head (ea-end (at fn 6))) "return")
             (nx-via (at fn 7) 3) (nx-via (at fn 8) 4)
             (nr-branch (at fn 9) 5 6) (nr-jump (at fn 10) 4))
      (let* ((fallback (nx-test c (at fn 6))) (state (nx-symbolize c 2))
             (down (if (found state) (nx-down state (at fn 9) (at fn 11)) (missing))))
        (if (and (found down) (nr-same-arg fallback (at down 2)) (nr-run state (at fn 10) "body")
                 (= (size (at state 5)) 1) (= (size (at state 6)) 0) (nx-preserve-count down (at state 3))
                 (let ((v (at (at state 3) (pos (at down 0)))))
                   (and (= (tag v) "udiv") (nr-symbol (at v 0) (pos (at down 0))) (nr-same-arg (at v 1) d))))
          ; Dividing by at least two removes at least one bit per trip.
          (nr-build fn "repeated-quotient" (add (nx-count-names down) (nr-binds d "$d"))
            "(entry () ($small i1 (compare icmp \"ult\" i64 $d \"2\"))
               (branch $small (1) (2)))
             (original () (return $x))
             (limit () ($long i1 (compare icmp \"uge\" i64 $n \"64\"))
                (branch $long (3) (4 $x $n)))
             (zero () (return \"0\"))
             (test (($v i64) ($k i64))
               ($empty i1 (compare icmp \"eq\" i64 $k \"0\"))
               (branch $empty (6) (5)))
             (step () ($q i64 (binary udiv \"\" $v $d))
               ($less i64 (binary sub \"\" $k \"1\")) (jump (4 $q $less)))
             (done () (return $v))")
          (missing)))
      (missing))))
(defun nx-saturate ((fn node)) node
  (let* ((c (nx-state fn 2)) (branch0 (at fn 7)) (latch (at fn 10))
         (down (if (and (found c) (nr-branch (at fn 6) 2 6) (nr-branch branch0 3 4)
                        (nr-jump (at fn 8) 5) (nr-jump (at fn 9) 5) (nx-via latch 1))
                 (nx-down c (at fn 6) (at fn 11)) (missing))))
    (if (and (found down) (nr-run c branch0 "condition") (nx-clear c))
      (let* ((cmp (nx-test c branch0)) (a (pos (at down 0)))
             (full (nx-arm c (at fn 8) latch)) (add0 (nx-arm c (at fn 9) latch)))
        (if (and (nx-preserve-count down full) (nx-preserve-count down add0)
                 (= (tag cmp) "ugt") (nr-symbol (at cmp 0) a) (= (tag (at cmp 1)) "sub")
                 (nr-lit (at (at cmp 1) 0) -1) (nr-lit (at full a) -1)
                 (nr-same-arg (nr-other (at add0 a) "add" a) (at (at cmp 1) 1)))
          (nr-build fn "saturating-step" (add (nx-count-names down) (nr-binds (at (at cmp 1) 1) "$step"))
            "(entry () ($zero i1 (compare icmp \"eq\" i64 $step \"0\"))
               (branch $zero (1) (2)))
             (nochange () (return $x))
             (bound () ($room i64 (binary sub \"\" \"-1\" $x))
               ($count i64 (binary udiv \"\" $room $step))
               ($high i1 (compare icmp \"ugt\" i64 $n $count))
               ($delta i64 (binary mul \"\" $step $n))
               ($next i64 (binary add \"\" $x $delta))
               ($out i64 (choose i1 $high \"-1\" $next))
               (return $out))")
          (missing)))
      (missing))))
(defun nx-ring ((fn node)) node
  (let* ((c (nx-context fn)) (entry (at fn 5)) (check (at fn 6)) (exit0 (at fn 7))
         (d (if (nr-branch entry 2 1) (nx-zero-guard c entry) (missing))))
    (if (and (found d) (nr-branch check 2 3) (nr-run c check "condition")
             (= (head (ea-end exit0)) "return") (nr-run c exit0 "exit")
             (nx-via (at fn 8) 4) (nx-via (at fn 9) 5) (nr-branch (at fn 10) 6 10)
             (nr-branch (at fn 11) 7 8) (nr-jump (at fn 12) 9)
             (nx-via (at fn 13) 9) (nx-via (at fn 14) 5))
      (let* ((test (nx-test c check)) (old (nx-test c exit0)) (state (nx-symbolize c 2))
             (down (if (found state) (nx-down state (at fn 10) (at fn 15)) (missing))))
        (if (and (found down) (= (tag test) "uge") (nr-same-arg (at test 0) old)
                 (nr-same-arg (at test 1) d) (nr-same-arg old (at down 2))
                 (nr-run state (at fn 11) "body") (nx-clear state))
          (let* ((cmp (nx-test state (at fn 11))) (a (pos (at down 0)))
                 (reset (nx-arm state (at fn 12) (at fn 14))))
            (if (and (nx-preserve-count down reset) (nx-preserve-count down (at state 3))
                     (= (tag cmp) "eq") (nr-same-arg (at cmp 1) d)
                     (same-node? (at cmp 0) (at (at state 3) a))
                     (nr-lit (nr-other (at cmp 0) "add" a) 1) (nr-lit (at reset a) 0))
              ; For x<m, r=n%m and room=m-x. The selected addition
              ; is below m. Even an unsigned x+n overflow is harmless.
              (nr-build fn "ring-advance" (add (nx-count-names down) (nr-binds d "$m"))
                "(entry ()
                   ($invalid i1 (compare icmp \"uge\" i64 $x $m))
                   (branch $invalid (1) (2)))
                 (unchanged () (return $x))
                 (ring ()
                   ($r i64 (binary urem \"\" $n $m))
                   ($room i64 (binary sub \"\" $m $x))
                   ($wrap i1 (compare icmp \"uge\" i64 $r $room))
                   ($rem i64 (binary sub \"\" $r $room))
                   ($sum i64 (binary add \"\" $x $r))
                   ($out i64 (choose i1 $wrap $rem $sum))
                   (return $out))")
              (missing)))
          (missing)))
      (missing))))
(defun nx-multiples ((fn node)) node
  (let* ((c (nx-context fn)) (entry (at fn 5))
         (d (if (nr-branch entry 1 2) (nx-zero-guard c entry) (missing))))
    (if (and (found d) (nr-returning (at fn 6) 0) (nx-via (at fn 7) 3)
             (nr-jump (at fn 8) 4) (nr-run c (at fn 8) "entry")
             (nr-branch (at fn 9) 5 7) (nr-jump (at fn 10) 6) (nr-jump (at fn 11) 4)
             (= (head (ea-end (at fn 12))) "return"))
      (let ((q (nr-iteration c 4 7)))
        (if (and (= (tag q) "ult") (nr-register-arg (at q 2) "i64" fn)
                 (nr-register-arg (at q 4) "i64" fn) (nr-lit (at q 3) 0)
                 (= (size (at q 6)) 0) (= (size (at q 7)) 1) (= (size (at q 8)) 0)
                 (nr-lit (nr-other (at (at q 5) 0) "add" (pos (at q 0))) 1)
                 (let ((term (nr-other (at (at q 5) 1) "add" (pos (at q 1)))))
                   (and (= (tag term) "indicator") (= (tag (at term 0)) "eq") (nr-lit (at (at term 0) 1) 0)
                        (let ((mod (at (at term 0) 0)))
                          (and (= (tag mod) "urem") (nr-symbol (at mod 0) (pos (at q 0)))
                               (nr-same-arg (at mod 1) d))))))
          (nr-build fn "count-multiples"
            (add (two "" (nr-binds (at q 2) "$lo") (nr-binds (at q 4) "$hi")) (nr-binds d "$d"))
            "(entry ()
               ($empty i1 (compare icmp \"uge\" i64 $lo $hi))
               ($zero i1 (compare icmp \"eq\" i64 $d \"0\"))
               ($skip i1 (binary or \"\" $empty $zero))
               (branch $skip (1) (2)))
             (empty () (return \"0\"))
             (count ()
               ($last i64 (binary sub \"\" $hi \"1\"))
               ($to i64 (binary udiv \"\" $last $d))
               ($from i64 (binary udiv \"\" $lo $d))
               ($base i64 (binary mul \"\" $from $d))
               ($hit i1 (compare icmp \"eq\" i64 $base $lo))
               ($extra i64 (cast zext \"\" i1 $hit))
               ($delta i64 (binary sub \"\" $to $from))
               ($out i64 (binary add \"\" $delta $extra))
               (return $out))")
          (missing)))
      (missing))))
; The two paths into the join may define temporaries, but neither
; may change a cell. All accesses and partial operations are collected
; by nr-run and rejected by nx-clear before authorizing this rule.
(defun nx-difference-arm ((c node) (arm node) (left node) (right node)) bool
  (let ((edge (ea-end arm)))
    (and (= (head edge) "jump") (= (size (at edge 1)) 2) (= (get (at edge 1) 0) "5")
         (fold (i 3 (- (size arm) 1)) (ok true) (and ok (= (head (at arm i)) "bind")))
         (nr-run c arm "body")
         (let ((diff (nr-value c (at (at edge 1) 1))))
           (and (= (tag diff) "sub") (same-node? (at diff 0) left) (same-node? (at diff 1) right))))))
; Let n=hi-lo and m=clamp(p,lo,hi)-lo. Start with the signed
; progression sum(i-p) and reflect its first m terms by adding
; 2*m*(p-lo)-m*(m-1). All of that correction is in Z/(2^64).
; Divide the even factor of n*(n-1) before multiplication.
(defun nx-distance-series ((fn node) (lo node) (hi node) (pivot node) (seed node)) node
  (let ((names (two "" (nr-binds lo "$lo") (nr-binds hi "$hi"))))
    (push! names (nr-binds pivot "$p"))
    (push! names (nr-binds seed "$seed"))
    (nr-build fn "abs-interval-sum" names
      "(entry ()
         ($empty i1 (compare icmp \"uge\" i64 $lo $hi))
         (branch $empty (1) (2)))
       (empty () (return $seed))
       (sum ()
         ($n i64 (binary sub \"\" $hi $lo))
         ($half i64 (binary lshr \"\" $n \"1\"))
         ($prev i64 (binary sub \"\" $n \"1\"))
         ($odd i64 (binary or \"\" $prev \"1\"))
         ($pairs i64 (binary mul \"\" $half $odd))
         ($d i64 (binary sub \"\" $p $lo))
         ($offset i64 (binary mul \"\" $n $d))
         ($linear i64 (binary sub \"\" $pairs $offset))
         ($low i1 (compare icmp \"ult\" i64 $p $lo))
         ($high i1 (compare icmp \"ugt\" i64 $p $hi))
         ($positive i64 (choose i1 $low \"0\" $d))
         ($m i64 (choose i1 $high $n $positive))
         ($twice i64 (binary add \"\" $d $d))
         ($delta i64 (binary sub \"\" $twice $m))
         ($step i64 (binary add \"\" $delta \"1\"))
         ($adjust i64 (binary mul \"\" $m $step))
         ($shifted i64 (binary add \"\" $seed $linear))
         ($out i64 (binary add \"\" $shifted $adjust))
         (return $out))")))
(defun nx-distance ((fn node)) node
  (let ((c (nx-state fn 2)) (join0 (at fn 10)))
    (if (and (found c) (nr-branch (at fn 6) 2 7) (nr-branch (at fn 7) 3 4)
             (nr-jump join0 6) (nr-jump (at fn 11) 1) (= (head (ea-end (at fn 12))) "return")
             (nr-run c (at fn 6) "condition") (nr-run c (at fn 7) "condition")
             (nr-run c (at fn 12) "exit"))
      (let* ((test (nx-test c (at fn 6))) (gate (nx-test c (at fn 7))) (ret (nx-test c (at fn 12)))
             (phi (pos (at (at join0 2) 0))))
        (if (and (= (tag test) "ult") (= (tag (at test 0)) "variable") (nr-simple (at test 1))
                 (= (tag ret) "variable") (/= (get ret 0) (get (at test 0) 0))
                 (= (tag gate) "uge") (same-node? (at gate 0) (at test 0)) (nr-simple (at gate 1))
                 (= (ea-slot-type fn phi) "i64")
                 (nx-difference-arm c (at fn 8) (at gate 0) (at gate 1))
                 (nx-difference-arm c (at fn 9) (at gate 1) (at gate 0)))
          (let* ((i (pos (at (at test 0) 0))) (a (pos (at ret 0))) (initial (at c 7)) (cells (at c 3)))
            (set-at! (at c 2) phi (node "distance"))
            (if (and (fold (j 3 (- (size join0) 1)) (ok true)
                       (and ok (nr-step c (at join0 j) "body")))
                     (nr-run c (at fn 11) "body") (nx-clear c)
                     (nr-lit (nr-other (at cells i) "add" i) 1)
                     (= (tag (nr-other (at cells a) "add" a)) "distance"))
              (nx-distance-series fn (at initial i) (at test 1) (at gate 1) (at initial a))
              (missing)))
          (missing)))
      (missing))))
; XOR of [0,n) is 0, n-1, 1 or n according to n mod 4. Subtract
; two prefixes by XOR, keeping the seed when the range is empty.
(defun nx-range-xor ((fn node) (names node)) node
  (nr-build fn "range-xor" names
    "(entry ()
       ($empty i1 (compare icmp \"uge\" i64 $lo $hi))
       (branch $empty (1) (2)))
     (empty () (return $z))
     (prefix ()
       ($l1 i64 (binary and \"\" $lo \"1\")) ($l2 i64 (binary and \"\" $lo \"2\"))
       ($lodd i1 (compare icmp \"ne\" i64 $l1 \"0\")) ($lh i1 (compare icmp \"ne\" i64 $l2 \"0\"))
       ($lm i64 (binary sub \"\" $lo \"1\")) ($la i64 (choose i1 $lh $lo $lm))
       ($lb i64 (cast zext \"\" i1 $lh)) ($l i64 (choose i1 $lodd $la $lb))
       ($h1 i64 (binary and \"\" $hi \"1\")) ($h2 i64 (binary and \"\" $hi \"2\"))
       ($hodd i1 (compare icmp \"ne\" i64 $h1 \"0\")) ($hh i1 (compare icmp \"ne\" i64 $h2 \"0\"))
       ($hm i64 (binary sub \"\" $hi \"1\")) ($ha i64 (choose i1 $hh $hi $hm))
       ($hb i64 (cast zext \"\" i1 $hh)) ($h i64 (choose i1 $hodd $ha $hb))
       ($diff i64 (binary xor \"\" $l $h)) ($out i64 (binary xor \"\" $diff $z))
       (return $out))"))
; Count complete half-cycles and the remainder for each selected bit.
; k in [0,63]: never form a 64-bit shift by k+1 or the period 2^64.
(defun nx-masked-sum ((fn node) (names node)) node
  (nr-build fn "masked-sum" names
    "(entry ()
       ($empty i1 (compare icmp \"uge\" i64 $lo $hi)) (branch $empty (1) (2)))
     (empty () (return \"0\"))
     (span ()
       ($length i64 (binary sub \"\" $hi $lo))
       ($short i1 (compare icmp \"ult\" i64 $length \"256\"))
       (branch $short (3 $lo \"0\") (4 $mask \"0\")))
     (small (($i i64) ($total i64))
       ($part i64 (binary and \"\" $i $mask)) ($next i64 (binary add \"\" $total $part))
       ($more i64 (binary add \"\" $i \"1\")) ($done i1 (compare icmp \"eq\" i64 $more $hi))
       (branch $done (6 $next) (3 $more $next)))
     (bits (($left i64) ($acc i64))
       ($end i1 (compare icmp \"eq\" i64 $left \"0\")) (branch $end (6 $acc) (5)))
     (sum ()
       ($lsb i64 (invoke \"\" \"\" \"\" \"@llvm.cttz.i64\" \"\" (i64 \"\" $left) (i1 \"\" \"false\")))
       ($k i64 (binary and \"\" $lsb \"63\"))
       ($bit i64 (binary shl \"\" \"1\" $k)) ($low i64 (binary sub \"\" $bit \"1\"))
       ($l i64 (binary lshr \"\" $lo $k)) ($h i64 (binary lshr \"\" $hi $k))
       ($pl i64 (binary lshr \"\" $l \"1\")) ($ph i64 (binary lshr \"\" $h \"1\"))
       ($cycles i64 (binary sub \"\" $ph $pl)) ($whole i64 (binary shl \"\" $cycles $k))
       ($ll i64 (binary and \"\" $lo $low)) ($hl i64 (binary and \"\" $hi $low))
       ($li i64 (binary and \"\" $l \"1\")) ($hiBit i64 (binary and \"\" $h \"1\"))
       ($before i64 (binary mul \"\" $li $ll)) ($after i64 (binary mul \"\" $hiBit $hl))
       ($extra i64 (binary sub \"\" $after $before)) ($occ i64 (binary add \"\" $whole $extra))
       ($add i64 (binary shl \"\" $occ $k)) ($new i64 (binary add \"\" $acc $add))
       ($less i64 (binary sub \"\" $left \"1\")) ($tail i64 (binary and \"\" $left $less))
       (jump (4 $tail $new)))
     (exit (($answer i64)) (return $answer))"))
; Rank numbers containing all required bits, processing low bits first.
; total counts admissible low words. A required zero in the bound
; clears the rank. A free bit doubles total and adds the previous total
; when the bound bit is one. Stop at the last required bit and count
; the remaining unconstrained high words by multiplication.
(defun nx-subsets ((fn node) (names node)) node
  (nr-build fn "subset-count" names
    "(entry ()
       ($empty i1 (compare icmp \"uge\" i64 $lo $hi)) (branch $empty (1) (2)))
     (empty () (return \"0\"))
     (span ()
       ($length i64 (binary sub \"\" $hi $lo))
       ($short i1 (compare icmp \"ult\" i64 $length \"256\"))
       (branch $short (3 $lo \"0\") (4 $lo $hi $mask \"0\" \"0\" \"1\")))
     (small (($i i64) ($sum i64))
       ($test i64 (binary and \"\" $i $mask))
       ($same i1 (compare icmp \"eq\" i64 $test $mask))
       ($one i64 (cast zext \"\" i1 $same))
       ($next i64 (binary add \"\" $sum $one))
       ($more i64 (binary add \"\" $i \"1\"))
       ($done i1 (compare icmp \"eq\" i64 $more $hi))
       (branch $done (7 $next) (3 $more $next)))
     (bits (($l i64) ($h i64) ($m i64) ($a i64) ($b i64) ($t i64))
       ($zero i1 (compare icmp \"eq\" i64 $m \"0\")) (branch $zero (6) (5)))
     (step ()
       ($bit i64 (binary and \"\" $m \"1\")) ($required i1 (compare icmp \"ne\" i64 $bit \"0\"))
       ($ll i64 (binary and \"\" $l \"1\")) ($hl i64 (binary and \"\" $h \"1\"))
       ($low i1 (compare icmp \"ne\" i64 $ll \"0\")) ($high i1 (compare icmp \"ne\" i64 $hl \"0\"))
       ($a0 i64 (choose i1 $low $a \"0\")) ($b0 i64 (choose i1 $high $b \"0\"))
       ($at i64 (choose i1 $low $t \"0\")) ($bt i64 (choose i1 $high $t \"0\"))
       ($a1 i64 (binary add \"\" $a $at)) ($b1 i64 (binary add \"\" $b $bt))
       ($twice i64 (binary add \"\" $t $t))
       ($an i64 (choose i1 $required $a0 $a1)) ($bn i64 (choose i1 $required $b0 $b1))
       ($tn i64 (choose i1 $required $t $twice))
       ($ln i64 (binary lshr \"\" $l \"1\")) ($hn i64 (binary lshr \"\" $h \"1\"))
       ($mn i64 (binary lshr \"\" $m \"1\"))
       (jump (4 $ln $hn $mn $an $bn $tn)))
     (free ()
       ($whole i64 (binary sub \"\" $h $l)) ($extra i64 (binary sub \"\" $b $a))
       ($groups i64 (binary mul \"\" $whole $t)) ($out i64 (binary add \"\" $groups $extra))
       (jump (7 $out)))
     (exit (($answer i64)) (return $answer))"))
(defun nx-mask-arg ((extra node) (m node)) node
  (cond ((and (= (size extra) 0) (= (tag m) "arg")) m)
        ((and (= (size extra) 1) (nr-symbol m (pos (at extra 0)))
              (nr-symbol (at (at extra 0) 1) (pos (at extra 0)))
              (= (tag (at (at extra 0) 0)) "arg")) (at (at extra 0) 0))
        (else (missing))))
(defun nx-range ((fn node) (q node)) node
  (let* ((i (pos (at q 0))) (a (pos (at q 1))) (first (at q 2)) (seed (at q 3))
         (n (at q 4)) (step (at (at q 5) 1)) (extra (at q 6)) (term (nr-other step "add" a))
         (names (two "" (nr-binds first "$lo") (nr-binds n "$hi"))))
    (if (and (nr-word-function fn) (= (tag q) "ult") (= (size (at q 7)) 0) (= (size (at q 8)) 0)
             (= (tag first) "arg") (= (tag n) "arg") (nr-lit (nr-other (at (at q 5) 0) "add" i) 1))
      (cond
        ((and (nr-simple seed) (= (size extra) 0) (nr-symbol (nr-other step "xor" a) i))
         (nx-range-xor fn (add names (nr-binds seed "$z"))))
        ((and (nr-lit seed 0) (= (tag term) "indicator") (= (tag (at term 0)) "eq"))
         (let* ((eq0 (at term 0)) (m (nr-other (at eq0 0) "and" i)) (param (nx-mask-arg extra m)))
           (if (and (found param) (same-node? m (at eq0 1)))
             (nx-subsets fn (add names (nr-binds param "$mask"))) (missing))))
        ((nr-lit seed 0)
         (let ((m (nx-mask-arg extra (nr-other term "and" i))))
           (if (found m) (nx-masked-sum fn (add names (nr-binds m "$mask"))) (missing))))
        (else (missing)))
      (missing))))
; Memory helpers are visible only when their exact ABI is imported
; by this consumer. The linkage check also pins their object identity.
(defun nx-restrict-bytes ((ps node)) bool
  (and (= (size ps) 3) (= (size (at ps 0)) 2) (= (size (at ps 1)) 2)
       (= (get (at ps 0) 0) "Ph") (= (get (at ps 1) 0) "PKh")
       (= (get (at ps 0) 1) "restrict") (= (get (at ps 1) 1) "restrict")))
(defun nx-block-body ((fn node) (providers node)) node
  (if (and (nx-clean fn) (= (get fn 2) "void") (= (get fn 3) "3")
           (= (size fn) 10) (nr-structure fn) (nr-bare (at fn 9))
           (= (ea-slot-type fn 0) "ptr") (= (ea-slot-type fn 2) "i64"))
    (let* ((c (nx-state fn 1)) (b (at fn 7)) (last (- (size b) 2)))
      (if (and (found c) (>= last 3) (progn (set-at! c 1 providers) true)
               (nr-run c (at fn 6) "condition")
               (fold (i 3 last) (ok true)
                 (and ok (= (head (at b i)) "bind") (nr-step c (at b i) "body")))
               (nr-run c (at fn 8) "body") (= (size (at c 5)) 0))
        (let ((id (pos (at (at c 4) 0))) (test (nx-test c (at fn 6))))
          (if (and (nr-lit (at (at c 7) id) 0) (= (tag test) "ult")
                   (nr-symbol (at test 0) id) (nr-argument (at test 1) 2)
                   (nr-lit (nr-other (at (at c 3) id) "add" id) 1))
            (two (decimal id) c (at b last)) (missing)))
        (missing)))
    (missing)))
(defun nx-byte-copier ((fn node) (ps node)) bool
  (and (nx-restrict-bytes ps)
    (let ((loop0 (nx-block-body fn (node ""))))
      (and (found loop0)
        (let* ((s (at loop0 1)) (id (pos loop0)) (c (at loop0 0)))
          (and (iv-arity s "write" 5) (= (eu-text (at s 1)) "") (= (get s 2) "i8") (= (get s 5) "1")
               (= (size (at c 6)) 1)
               (let ((source (nr-value c (at s 3))) (dst (nr-value c (at s 4))))
                 (and (nr-byte source 1 id) (same-node? (at source 0) (at (at c 6) 0))
                      (= (tag dst) "indexed") (nr-argument (at dst 0) 0) (nr-symbol (at dst 1) id)))))))))
(defun nx-fill-length ((fn node)) node
  (let ((b (at fn 5)))
    (if (and (= (size fn) 6) (= (get fn 3) "2") (= (get fn 2) "void")
             (= (ea-slot-type fn 0) "ptr") (= (ea-slot-type fn 1) "i8")
             (= (eu-text (at (at (at fn 1) 1) 4)) "zeroext")
             (= (size b) 5) (iv-arity (at b 3) "do" 1) (iv-arity (ea-end b) "return" 0))
      (let ((x (at (at b 3) 1)))
        (if (and (iv-arity x "invoke" 9) (nr-plain-call x)
                 (= (eu-callee x) "@llvm.memset.p0.i64") (= (tag (ea-param x 0)) "0")
                 (= (tag (ea-param x 1)) "1") (ir-immediate (ea-param x 2))
                 (= (eu-text (ea-param x 3)) "false"))
          (node (eu-text (ea-param x 2))) (missing)))
      (missing))))
(defun nx-mark-value ((fn node)) node
  (let ((b (at fn 5)))
    (if (and (= (size fn) 6) (= (get fn 3) "2") (= (get fn 2) "i64")
             (= (ea-slot-type fn 0) "ptr") (= (ea-slot-type fn 1) "i64")
             (= (size b) 5) (iv-arity (ea-end b) "return" 1) (ir-immediate (at (ea-end b) 1))
             (let ((s (at b 3)))
               (and (iv-arity s "write" 5) (= (eu-text (at s 1)) "volatile ")
                    (= (get s 2) "i64") (= (get s 3) "1") (= (get s 4) "0") (= (get s 5) "8"))))
      (at (ea-end b) 1) (missing))))
(defun nx-memory-providers ((table node) (p node) (c node) (bounds node) (policy node)) unit
  (each p (lambda ((fn node)) unit
    (when (nx-clean fn)
      (let* ((name (eu-text (at (at fn 1) 0))) (spec (lookup bounds name))
             (decl (fold (i 0 (size c)) (d (missing))
                     (let ((x (at c i)))
                       (if (and (= (head x) "extern") (= (eu-text (at x 1)) name)) x d)))))
        (when (and (found spec) (found decl))
          (let* ((ps (at spec 0)) (fill (nx-fill-length fn)) (mark (nx-mark-value fn))
                 (kind (cond ((and (opt-enabled policy "block-copy") (nx-byte-copier fn ps)) "block-copy")
                             ((and (opt-enabled policy "block-fill") (found fill)) "block-fill")
                             ((and (opt-enabled policy "volatile-series") (found mark)) "volatile-series")
                             (else ""))))
            (when (and (/= kind "")
                       (iv-same decl (at (read-all (nc-external
                         (nc-sig name (if (= kind "volatile-series") "y" "v") name ps false))) 0)))
              (push! table (two name (node kind) (if (found fill) fill mark)))))))))))
(defun nx-block-size ((v node) (id i64) (param i64)) i64
  (if (and (= (tag v) "indexed") (nr-argument (at v 0) param))
    (let ((width (nr-other (at v 1) "mul" id)))
      (if (= (tag width) "lit") (integer (eu-text (at width 0))) 0)) 0))
(defun nx-fp-address ((addr node) (id i64) (base i64)) bool
  (and (= (tag addr) "fp-at") (nr-argument (at addr 0) base) (nr-symbol (at addr 1) id)))
(defun nx-fp-map ((loop0 node) (params node)) node
  (let* ((c (at loop0 0)) (events (at c 6)) (s (at loop0 1)) (id (pos loop0)))
    (if (and (= (size events) 2) (= (get events 0) "load-fp") (= (get events 1) "fp64-map")
             (= (size params) 3)
             (fold (i 0 2) (ok true)
               (let ((p (at params i)))
                 (and ok (= (size p) 2) (= (get p 0) (if (= i 0) "Pd" "PKd")) (= (get p 1) "restrict"))))
             (iv-arity s "write" 5) (= (eu-text (at s 1)) "") (= (get s 2) "double") (= (get s 5) "8")
             (nx-fp-address (nr-value c (at s 4)) id 0) (nx-fp-address (at (at events 0) 0) id 1)
             (same-node? (at (at events 1) 1) (at events 0))
             (same-node? (nr-value c (at s 3)) (at events 1)))
      (one "fp64-map" (at (at events 1) 0)) (missing))))
(defun nx-blocks ((fn node) (providers node) (params node)) node
  (let ((loop0 (nx-block-body fn providers)))
    (cond
      ((and (found loop0) (= (head (at loop0 1)) "write")) (nx-fp-map loop0 params))
      ((and (found loop0) (iv-arity (at loop0 1) "do" 1) (nx-clear (at loop0 0)))
      (let* ((c (at loop0 0)) (x (at (at loop0 1) 1)) (summary (lookup providers (eu-callee x))))
        (if (and (found summary) (>= (size x) 8) (nr-plain-call x))
          (let* ((kind (get summary 0)) (width (nx-block-size (nr-value c (ea-param x 0)) (pos loop0) 0)))
            (if (and (nc-in (decimal width) "16 32 64 128")
                     (or (and (= kind "block-copy") (= (size x) 9) (nx-restrict-bytes params)
                              (= width (nx-block-size (nr-value c (ea-param x 1)) (pos loop0) 1))
                              (nr-constant (ea-param x 2) width))
                         (and (= kind "block-fill") (= (size x) 8) (= (ea-slot-type fn 1) "i8")
                              (= (tag (ea-param x 1)) "1") (= (get summary 1) (decimal width))
                              (= (eu-text (at (at x 7) 1)) "zeroext "))))
              (two kind (iv-num width) (node (tag summary))) (missing)))
          (missing))))
      (else (missing)))))
(defun nx-chunk ((lines node) (n i64) (copying bool)) unit
  (if (= n 16)
    (progn (when copying (put lines "ldr q0,[x1]")) (put lines "str q0,[x0]"))
    (progn
      (fold (i 0 (/ n 32)) (k 0)
        (let ((off (cat (decimal (* i 32)) "]")))
          (when copying (put lines (cat "ldp q0,q1,[x1,#" off)))
          (put lines (cat (if copying "stp q0,q1,[x0,#" "stp q0,q0,[x0,#") off)) 0))
      (progn0)))
  (when copying (put lines (cat "add x1,x1,#" (decimal n))))
  (put lines (cat "add x0,x0,#" (decimal n))))
; Exact lane order is add then multiply. Never contract, commute, or
; replace an FP instruction by an integer identity. With a nondefault
; FPCR (including enabled traps), preserve scalar exception/store order.
(defun nx-emit-fp ((obj node) (plan node)) unit
  (let ((no-data (arm-hole obj)) (info (at plan 0)))
    (arm-imm obj 9 (pos (at info 3))) (arm-imm obj 10 (pos (at info 4)))
    (va64-append obj "dup v0.2d,x9\ndup v1.2d,x10")
    (arm-word obj 3577431051) ; mrs x11,fpcr
    (let ((single (arm-hole obj)))
      (va64-append obj "lsr x11,x2,#3")
      (let ((short (arm-hole obj)) (start (arm-pc obj)))
        (va64-append obj "ldp q2,q3,[x1]\nldp q4,q5,[x1,#32]\nadd x1,x1,#64")
        (fold (i 2 6) (k 0) (ao-rr obj 1314968576 i i 0) 0) ; fadd.2d
        (fold (i 2 6) (k 0) (ao-rr obj 1851841536 i i 1) 0) ; fmul.2d
        (va64-append obj "stp q2,q3,[x0]\nstp q4,q5,[x0,#32]\nadd x0,x0,#64\nsubs x11,x11,#1")
        (ao-jump obj (arm-pc obj) start 1409286145)
        (va64-append obj "and x2,x2,#7")
        (ao-jump obj short (arm-pc obj) 3019898891)
        (ao-jump obj single (arm-pc obj) 3036676107)))
    (let ((done (arm-hole obj)) (start (arm-pc obj)))
      (arm-word obj 4232086562) ; ldr d2,[x1],#8
      (arm-word obj 509618242) (arm-word obj 509675586)
      (arm-word obj 4227892226) ; str d2,[x0],#8
      (arm-word obj 4043310146)
      (ao-jump obj (arm-pc obj) start 1409286145)
      (ao-jump obj done (arm-pc obj) 3019898882)
      (ao-jump obj no-data (arm-pc obj) 3019898882))
    (arm-word obj 3596551104)))
(defun nx-emit-blocks ((obj node) (plan node)) unit
  (let* ((width (pos (at plan 0))) (copying (= (tag plan) "block-copy")) (lines (node "")))
    (require (nc-in (decimal width) "16 32 64 128") "E_TRANSLATION: invalid transfer size")
    (unless copying (arm-word obj 1308691488)) ; dup v0.16b,w1
    ; No access on the zero path. Do not fuse blocks if the original
    ; size_t byte offset could wrap. The tail advances one block at a time.
    (put lines "cbz x2,Ldone")
    (put lines (cat "lsr x11,x2,#" (decimal (- 64 (ir-scale-log width)))))
    (put lines "cbnz x11,Lone\nlsr x11,x2,#2\ncbz x11,Lone\nLfour:")
    (nx-chunk lines (* width 4) copying)
    (put lines "subs x11,x11,#1\nb.ne Lfour\nand x2,x2,#3\ncbz x2,Ldone\nLone:")
    (nx-chunk lines width copying)
    (put lines "subs x2,x2,#1\nb.ne Lone\nLdone:\nret")
    (va64-append obj (join lines "\n"))))
; Only an exactly known constant return is reduced. Keep a scalar
; volatile store at every original address, in exactly the same order.
(defun nx-volatile-series ((fn node) (q node)) node
  (let* ((i (pos (at q 0))) (a (pos (at q 1))) (count (at q 4)) (event (at (at q 8) 0))
         (product (nr-other (at (at q 5) 1) "add" a)))
    (if (and (= (tag q) "ult") (nr-lit (at q 2) 0) (nr-lit (at q 3) 0)
             (nr-register-arg count "i64" fn) (= (size (at q 6)) 0) (= (size (at q 7)) 0)
             (nr-lit (nr-other (at (at q 5) 0) "add" i) 1)
             (same-node? event (nr-other product "mul" i))
             (= (tag (at event 1)) "at64") (nr-register-arg (at (at event 1) 0) "ptr" fn)
             (nr-symbol (at (at event 1) 1) i) (nr-symbol (at event 2) i))
      (add (two "volatile-series" (at (at event 1) 0) count) (at event 0))
      (missing))))
(defun nx-emit-volatile ((obj node) (plan node)) unit
  (nr-word-arg obj 9 (at plan 0))
  (nr-word-arg obj 10 (at plan 1))
  (arm-imm obj 11 (integer (eu-text (at (at plan 2) 1))))
  (ao-triangle-factors obj 10 4 6 5)
  (ao-rr obj (ao-op "*") 4 4 6)
  (ao-rr obj (ao-op "*") 0 4 11)
  ; Reassociation applies only to the return value. Emit separate
  ; 64-bit STRs in source order, never a pair or vector store.
  (va64-append obj "mov x8,#0
lsr x11,x10,#3
cbz x11,LvolTail
LvolLoop:
add x1,x8,#1
add x2,x8,#2
add x3,x8,#3
add x4,x8,#4
add x5,x8,#5
add x6,x8,#6
add x7,x8,#7
str x8,[x9]
str x1,[x9,#8]
str x2,[x9,#16]
str x3,[x9,#24]
str x4,[x9,#32]
str x5,[x9,#40]
str x6,[x9,#48]
str x7,[x9,#56]
add x9,x9,#64
add x8,x8,#8
subs x11,x11,#1
b.ne LvolLoop
and x10,x10,#7
LvolTail:
cbz x10,LvolDone
LvolOne:
str x8,[x9],#8
add x8,x8,#1
subs x10,x10,#1
b.ne LvolOne
LvolDone:
ret
"))
; (a,b) = (F(k),F(k+1)). One bit of n extends k to 2*k or
; 2*k+1. The two polynomial doubling identities hold modulo 2^64.
(defun nx-fibonacci ((fn node) (q node)) node
  (let* ((extra (at (at q 6) 0)) (a (pos (at q 1))) (b (pos extra)))
    (if (and (nr-lit (at q 2) 0) (nr-lit (at q 3) 0) (nr-lit (at extra 0) 1)
             (nr-register-arg (at q 4) "i64" fn)
             (nr-lit (nr-other (at (at q 5) 0) "add" (pos (at q 0))) 1)
             (nr-symbol (at (at q 5) 1) b) (nr-symbol (nr-other (at extra 1) "add" a) b))
      (nr-build fn "fibonacci-doubling" (one "" (nr-binds (at q 4) "$n"))
        "(entry () ($short i1 (compare icmp \"ult\" i64 $n \"128\"))
           (branch $short (1 \"0\" \"1\" $n) (3)))
         (test (($x i64) ($y i64) ($k i64))
           ($empty i1 (compare icmp \"eq\" i64 $k \"0\")) (branch $empty (5 $x) (2)))
         (step () ($z i64 (binary add \"\" $x $y)) ($dec i64 (binary sub \"\" $k \"1\"))
           (jump (1 $y $z $dec)))
         (start ()
           ($clz i64 (invoke \"\" \"\" \"\" \"@llvm.ctlz.i64\" \"\" (i64 \"\" $n) (i1 \"\" \"false\")))
           ($distance i64 (binary and \"\" $clz \"63\"))
           ($high i64 (binary lshr \"\" \"-9223372036854775808\" $distance))
           (jump (4 \"0\" \"1\" $high)))
         (pair (($a i64) ($b i64) ($mask i64))
           ($twice i64 (binary add \"\" $b $b))
           ($delta i64 (binary sub \"\" $twice $a))
           ($c i64 (binary mul \"\" $a $delta))
           ($aa i64 (binary mul \"\" $a $a))
           ($bb i64 (binary mul \"\" $b $b))
           ($d i64 (binary add \"\" $aa $bb))
           ($e i64 (binary add \"\" $c $d))
           ($bit i64 (binary and \"\" $n $mask))
           ($on i1 (compare icmp \"ne\" i64 $bit \"0\"))
           ($u i64 (choose i1 $on $d $c)) ($v i64 (choose i1 $on $e $d))
           ($less i64 (binary lshr \"\" $mask \"1\"))
           ($again i1 (compare icmp \"ne\" i64 $less \"0\"))
           (branch $again (4 $u $v $less) (5 $u)))
         (done (($answer i64)) (return $answer))")
      (missing))))
; For nonnegative bytes, min(cap, min(cap,s)+b) = min(cap,s+b).
; Inspect both phi inputs and all contributing loads. No lift across
; a volatile access, partial view, signed extension or unproved span.
(defun nx-clamp ((fn node) (c node) (facts node) (test node) (acc node)) node
  (let* ((i (pos (at (at test 0) 0))) (a (pos (at acc 0))) (load (at fn 7))
         (arm0 (at fn 8)) (arm1 (at fn 9)) (join0 (at fn 10)) (write0 (at join0 3))
         (n (integer (eu-text (at (at test 1) 0)))) (cells (at c 3)))
    (if (and (/= i a) (>= n 64) (<= n 8192) (nr-valid-span (at (at facts 0) 0) n)
             (nr-run c load "body") (nr-run c arm1 "body")
             (= (size (at c 5)) 0) (= (size (at c 6)) 1)
             (nr-symbol (at cells a) a) (nr-symbol (at cells i) i)
             (= (size (at join0 2)) 1) (= (size join0) 5) (iv-arity write0 "write" 5)
             (= (eu-text (at write0 1)) "") (= (get write0 2) "i32")
             (= (get write0 3) (get (at join0 2) 0)) (= (get write0 4) (decimal a)) (= (get write0 5) "4")
             (nr-run c (at fn 11) "body") (nr-lit (nr-other (at cells i) "add" i) 1)
             (nr-symbol (at cells a) a) (= (size (at c 5)) 0) (= (size (at c 6)) 1))
      (let* ((gate (nx-test c load)) (x (nr-value c (at (at (ea-end arm1) 1) 1)))
             (part (nr-other x "add" a)) (addr (at (at c 6) 0)) (limit (at (at (ea-end arm0) 1) 1)))
        (if (and (= (tag gate) "ugt") (same-node? (at gate 0) x) (ir-immediate limit)
                 (nr-lit (at gate 1) (integer (eu-text limit)))
                 (>= (integer (eu-text limit)) 0) (<= (integer (eu-text limit)) 4294967040)
                 (= (tag part) "extend-byte") (= (tag (at part 0)) "byte")
                 (same-node? (at (at part 0) 0) addr) (= (tag addr) "indexed")
                 (nr-argument (at addr 0) 0) (= (tag (at addr 1)) "wide")
                 (nr-symbol (at (at addr 1) 0) i))
          (two "saturating-byte-sum" (iv-num n) (node (eu-text limit))) (missing)))
      (missing))))
(defun nx-byte-sum ((fn node) (facts node)) node
  (let ((c (nx-context fn)) (cells0 (node "")))
    (if (and (found facts) (= (size (at facts 0)) 1) (= (get fn 3) "1") (= (ea-slot-type fn 0) "ptr")
             (nr-jump (at fn 5) 1) (nr-branch (at fn 6) 2 7) (nr-branch (at fn 7) 3 4)
             (nr-bare (at fn 8)) (nr-jump (at fn 10) 6) (nr-jump (at fn 11) 1)
             (= (head (ea-end (at fn 12))) "return")
             (fold (i 8 10) (ok true)
               (let ((s (ea-end (at fn i))))
                 (and ok (= (head s) "jump") (= (size (at s 1)) 2) (= (get (at s 1) 0) "5"))))
             (fold (i 5 13) (ok true)
               (and ok (fold (j 3 (- (size (at fn i)) 1)) (pure true)
                 (let ((s (at (at fn i) j)))
                   (and pure (not (and (= (head s) "bind") (= (head (at s 2)) "freeze"))))))))
             (nr-run c (at fn 5) "entry") (= (size (at c 4)) 3)
             (= (fold (j 0 3) (k 0)
                  (+ k (if (found (at (at c 3) (pos (at (at c 4) j)))) 0 1))) 1))
      (progn
        (each (at c 4) (lambda ((id node)) unit
          (when (nr-lit (at (at c 3) (pos id)) 0)
            (push! cells0 (share id))
            (set-at! (at c 3) (pos id) (one "variable" id)))))
        (if (and (= (size cells0) 2) (nr-run c (at fn 6) "condition") (nr-run c (at fn 12) "exit"))
          (let ((test (nx-test c (at fn 6))) (acc (nx-test c (at fn 12))))
            (if (and (= (tag test) "ult") (= (tag (at test 0)) "variable")
                     (= (tag (at test 1)) "lit") (= (tag acc) "variable"))
              (nx-clamp fn c facts test acc) (missing)))
          (missing)))
      (missing))))
(defun nx-emit-bytes ((obj node) (plan node)) unit
  ; 128 groups * two bytes * 255 <= 65280 per halfword. Widen once
  ; more before the horizontal sum. At most 63 scalar bytes remain.
  (let ((len (pos (at plan 0))) (cap (pos (at plan 1))))
    (require (and (>= len 64) (<= len 8192) (>= cap 0) (<= cap 4294967040))
             "E_TRANSLATION: saturating byte sum out of bounds")
    (arm-imm obj 2 (shr len 6))
    (arm-imm obj 11 cap)
    (fold (i 0 4) (k 0) (arm-word obj (+ 1325401088 i)) 0)
    (let ((back (arm-pc obj)))
      (va64-append obj "ldp q18,q19,[x0,#32]\nldp q16,q17,[x0],#64")
      (fold (i 0 4) (k 0) (ao-rr obj 1847617536 i (+ i 16) 0) 0)
      (arm-word obj 4043310146) ; subs x2,x2,#1
      (ao-jump obj (arm-pc obj) back 1409286145))
    (arm-word obj 1325401092) ; movi v4.4s,#0
    (fold (i 0 4) (k 0) (ao-rr obj 1851811840 4 i 0) 0)
    (ao-rr obj 1320269824 0 4 0)
    (arm-word obj 505806851)
    (when (/= (rem len 64) 0)
      (arm-imm obj 2 (rem len 64))
      (va64-append obj "Lbytes:\nldrb w4,[x0]\nadd x0,x0,#1\nadd x3,x3,x4\nsubs x2,x2,#1\nb.ne Lbytes"))
    (arm-word obj 3943366783) (arm-word obj 2592813152) (arm-word obj 3596551104)))
; A single zero-extended byte contributes to each step. Check the
; actual read event, including the address, independently of the
; reduction. This excludes even discarded extra reads or calls.
(defun nx-byte-reduction ((fn node) (q node)) node
  (let* ((i (pos (at q 0))) (a (pos (at q 1))) (n (at q 4))
         (update (at (at q 5) 1)) (op (tag update))
         (term (if (nc-in op "add and") (nr-other update op a) (missing))) (trace (at q 8)))
    (if (and (= (tag q) "ult") (= (size trace) 1) (= (get trace 0) "indexed")
             (= (size (at q 6)) 0) (= (size (at q 7)) 0)
             (nr-lit (at q 2) 0) (nr-register-arg n "i64" fn)
             (nr-lit (nr-other (at (at q 5) 0) "add" i) 1)
             (= (tag term) "unsigned-byte") (= (tag (at term 0)) "byte")
             (same-node? (at (at term 0) 0) (at trace 0)))
      (let ((p (at (at trace 0) 0)) (index (at (at trace 0) 1)))
        (cond
          ((not (nr-register-arg p "ptr" fn)) (missing))
          ((and (= op "and") (nr-lit (at q 3) 255) (nr-symbol index i))
           (two "absorbing-byte-and" p n))
          ((and (= op "add") (nr-lit (at q 3) 0))
           (nx-periodic fn p n (nr-other index "and" i)))
          (else (missing))))
      (missing))))
; A nonvolatile, immutable byte cycle. Each input address is read
; exactly once, in order. A short input never reads to the end of the
; period, and the zero-length case does not form an address at all.
(defun nx-periodic ((fn node) (p node) (n node) (mask node)) node
  (let ((m (if (= (tag mask) "lit") (integer (eu-text (at mask 0))) -1)))
    (cond
      ((or (< m 0) (>= m 65536) (/= (logand m (+ 1 m)) 0))
       (missing))
      ((or (= m 3) (= m 7) (= m 15))
       (add (two "periodic-byte-sum" p n) (iv-num (+ 1 m))))
      (else
       (let ((names (two "" (nr-binds p "$p") (nr-binds n "$n"))))
        (push! names (nr-binds mask "$mask"))
        (push! names (one "$period" (ir-immediate-node (+ 1 m))))
        (push! names (one "$bits" (ir-immediate-node (ir-scale-log (+ 1 m)))))
        (nr-build fn "periodic-byte-sum" names
          "(entry () ($empty i1 (compare icmp \"eq\" i64 $n \"0\"))
             (branch $empty (1) (2)))
           (empty () (return \"0\"))
           (prepare ()
             ($small i1 (compare icmp \"ult\" i64 $n $period))
             ($limit i64 (choose i1 $small $n $period))
             ($times i64 (binary lshr \"\" $n $bits))
             ($tail i64 (binary and \"\" $n $mask))
             (jump (3 \"0\" \"0\" \"0\")))
           (bytes (($i i64) ($total i64) ($prefix i64))
             ($addr ptr (offset \"\" \"i8\" ptr $p (i64 $i)))
             ($byte i8 (read \"\" $addr 1))
             ($v i64 (cast zext \"\" i8 $byte))
             ($active i1 (compare icmp \"ult\" i64 $i $tail))
             ($add i64 (choose i1 $active $v \"0\"))
             ($sum i64 (binary add \"\" $total $v))
             ($part i64 (binary add \"\" $prefix $add))
             ($next i64 (binary add \"\" $i \"1\"))
             ($more i1 (compare icmp \"ult\" i64 $next $limit))
             (branch $more (3 $next $sum $part) (4)))
           (done ()
             ($cycles i64 (binary mul \"\" $sum $times))
             ($out i64 (binary add \"\" $cycles $part))
             (return $out))"))))))
; Reassociate byte AND in full blocks. A zero in *any* lane proves
; the final result is zero. UMINV only tests for that absorbing value.
; The final horizontal operation must be AND, even with no zero bytes.
(defun nx-emit-and ((obj node) (plan node)) unit
  (nr-word-arg obj 9 (at plan 0)) (nr-word-arg obj 10 (at plan 1))
  ; Probe the first 64 bytes promptly, then double the span to
  ; amortize the cross-lane test on long runs without zero bytes.
  (va64-append obj "mov x0,#255
cmp x10,#16
b.lo LandTail
movi v0.16b,#255
cmp x10,#64
b.lo LandVector
LandBlock:
ldp q18,q19,[x9,#32]
ldp q16,q17,[x9],#64
and v16.16b,v16.16b,v17.16b
and v18.16b,v18.16b,v19.16b
and v16.16b,v16.16b,v18.16b
and v0.16b,v0.16b,v16.16b
uminv b1,v0.16b
fmov x0,d1
cbz x0,LandDone
sub x10,x10,#64
cmp x10,#128
b.lo LandRest
LandDouble:
ldp q22,q23,[x9,#96]
ldp q20,q21,[x9,#64]
ldp q18,q19,[x9,#32]
ldp q16,q17,[x9],#128
and v16.16b,v16.16b,v17.16b
and v18.16b,v18.16b,v19.16b
and v20.16b,v20.16b,v21.16b
and v22.16b,v22.16b,v23.16b
and v16.16b,v16.16b,v18.16b
and v20.16b,v20.16b,v22.16b
and v16.16b,v16.16b,v20.16b
and v0.16b,v0.16b,v16.16b
uminv b1,v0.16b
fmov x0,d1
cbz x0,LandDone
sub x10,x10,#128
cmp x10,#128
b.hs LandDouble
LandRest:
cmp x10,#64
b.hs LandBlock
cmp x10,#16
b.lo LandReduce
LandVector:
ldr q16,[x9]
add x9,x9,#16
and v0.16b,v0.16b,v16.16b
sub x10,x10,#16
cmp x10,#16
b.hs LandVector
LandReduce:
ext v1.16b,v0.16b,v0.16b,#8
and v0.16b,v0.16b,v1.16b
fmov x0,d0
lsr x2,x0,#32
and x0,x0,x2
lsr x2,x0,#16
and x0,x0,x2
lsr x2,x0,#8
and x0,x0,x2
and x0,x0,#255
LandTail:
cbz x10,LandDone
LandByte:
ldrb w2,[x9]
and x0,x0,x2
cbz x0,LandDone
add x9,x9,#1
subs x10,x10,#1
b.ne LandByte
LandDone:
ret"))
(defun nx-emit-period ((obj node) (plan node)) unit
  (let ((period (pos (at plan 2))))
    (require (or (= period 4) (= period 8) (= period 16))
             "E_TRANSLATION: invalid single-register period")
    (nr-word-arg obj 9 (at plan 0)) (nr-word-arg obj 10 (at plan 1))
    (va64-append obj (cat "cmp x10,#" (decimal period)))
    (let ((short (arm-hole obj)))
      ; LDR S/D clears the unused upper lanes. Never widen a 4- or
      ; 8-byte access to the full vector, even on aligned input.
      (arm-word obj (+ (cond ((= period 4) 3175088128) ((= period 8) 4248829952)
                             (else 1035993088)) (shl 9 5)))
      (va64-append obj (cat4 "and x2,x10,#" (decimal (- period 1)) "\nlsr x10,x10,#"
                                (decimal (ir-scale-log period))))
      (let ((literal (arm-hole obj)))
        (arm-word obj 1308691521) ; dup v1.16b,w2
        (va64-append obj "cmhi v1.16b,v1.16b,v2.16b\nand v1.16b,v1.16b,v0.16b")
        (arm-word obj 1848653824) (arm-word obj 1848653857) ; uaddlv h0/h1
        (arm-word obj 235027459) (arm-word obj 235027492) ; umov w3/w4
        (va64-append obj "madd x0,x3,x10,x4\nret")
        (ao-jump obj short (arm-pc obj) 1409286147)
        (va64-append obj "mov x0,#0
cbz x10,LperiodDone
LperiodByte:
ldrb w3,[x9]
add x9,x9,#1
add x0,x0,x3
subs x10,x10,#1
b.ne LperiodByte
LperiodDone:
ret")
        ; The constant follows both RETs. LDR (literal) is PC relative.
        (ao-jump obj literal (arm-pc obj) 2617245698)
        (fold (i 0 4) (ignored 0)
          (arm-word obj (fold (j 0 4) (bits 0)
                         (logior bits (shl (+ (* i 4) j) (* 8 j))))) 0)
        (progn0)))))
; Extend the affine state with the sum of the *updated* states.
; Compose (x,s) -> (A*x+B, s+C*x+D) with itself before processing
; the next count bit. No division or inversion of A-1 is needed.
(defun nx-affine-sum ((fn node) (q node)) node
  (let* ((state (at (at q 6) 0)) (expr (at state 1)) (seed (at state 0))
         (added (nr-other (at (at q 5) 1) "add" (pos (at q 1)))))
    (if (and (nr-lit (at q 3) 0) (= (tag seed) "arg") (= (tag (at q 4)) "arg")
             (nr-lit (nr-other (at (at q 5) 0) "add" (pos (at q 0))) 1)
             (same-node? added expr) (= (tag expr) "add")
             (nr-simple (nr-other (at expr 0) "mul" (pos state))) (nr-simple (at expr 1)))
      (nr-build fn "affine-sum"
        (add (add (two "" (nr-binds (at q 4) "$n") (nr-binds seed "$x0"))
                  (nr-binds (nr-other (at expr 0) "mul" (pos state)) "$mul"))
             (nr-binds (at expr 1) "$inc"))
        "(entry () ($short i1 (compare icmp \"ult\" i64 $n \"128\"))
           (branch $short (1 $n $x0 \"0\") (3 $n $x0 \"0\" $mul $inc $mul $inc)))
         (test (($left i64) ($v i64) ($sum i64))
           ($empty i1 (compare icmp \"eq\" i64 $left \"0\")) (branch $empty (4 $sum) (2)))
         (small ()
           ($p i64 (binary mul \"\" $v $mul)) ($new i64 (binary add \"\" $p $inc))
           ($z i64 (binary add \"\" $sum $new)) ($less i64 (binary sub \"\" $left \"1\"))
           (jump (1 $less $new $z)))
         (bits (($k i64) ($x i64) ($s i64) ($a i64) ($b i64) ($c i64) ($d i64))
           ($bit i64 (binary and \"\" $k \"1\")) ($take i1 (compare icmp \"ne\" i64 $bit \"0\"))
           ($ax i64 (binary mul \"\" $a $x)) ($next i64 (binary add \"\" $ax $b))
           ($cx i64 (binary mul \"\" $c $x)) ($add i64 (binary add \"\" $cx $d))
           ($updated i64 (binary add \"\" $s $add))
           ($xx i64 (choose i1 $take $next $x)) ($ss i64 (choose i1 $take $updated $s))
           ($aa i64 (binary mul \"\" $a $a))
           ($ab i64 (binary mul \"\" $a $b)) ($bb i64 (binary add \"\" $ab $b))
           ($ca i64 (binary mul \"\" $c $a)) ($cc i64 (binary add \"\" $ca $c))
           ($cb i64 (binary mul \"\" $c $b)) ($twice i64 (binary add \"\" $d $d))
           ($dd i64 (binary add \"\" $cb $twice))
           ($rest i64 (binary lshr \"\" $k \"1\")) ($more i1 (compare icmp \"ne\" i64 $rest \"0\"))
           (branch $more (3 $rest $xx $ss $aa $bb $cc $dd) (4 $ss)))
         (exit (($out i64)) (return $out))")
      (missing))))
; The source visits 1..n inclusive. Only a zero-extended i32 bound
; admits this test: the largest candidate is 65536, so i*i is exact
; in i64. Below the square root, every hit accounts for two different
; divisors. At equality the remaining divisor contributes once.
(defun nx-divisors ((fn node)) node
  (let ((c (nx-state fn 2)))
    (if (and (found c) (nr-branch (at fn 6) 2 4) (nr-jump (at fn 7) 3)
             (nr-jump (at fn 8) 1) (= (head (ea-end (at fn 9))) "return")
             (nr-run c (at fn 6) "condition") (nr-run c (at fn 9) "exit")
             (nr-run c (at fn 7) "body") (nr-run c (at fn 8) "body")
             (= (size (at c 6)) 0) (= (size (at c 5)) 1) (= (get (at c 5) 0) "urem"))
      (let ((test (nx-test c (at fn 6))) (acc (nx-test c (at fn 9))))
        (if (and (= (tag test) "ule") (= (tag (at test 0)) "variable") (= (tag acc) "variable")
                 (= (tag (at test 1)) "wide") (nr-argument (at (at test 1) 0) 0))
          (let* ((i (pos (at (at test 0) 0))) (a (pos (at acc 0))) (cells (at c 3))
                 (term (nr-other (at cells a) "add" a)))
            (if (and (/= i a) (nr-lit (at (at c 7) i) 1) (nr-lit (at (at c 7) a) 0)
                     (nr-lit (nr-other (at cells i) "add" i) 1)
                     (= (tag term) "indicator") (= (tag (at term 0)) "eq")
                     (nr-lit (at (at term 0) 1) 0)
                     (let ((rem0 (at (at term 0) 0)))
                       ; The guard and body each widen the same SSA input.
                       (and (= (tag rem0) "urem") (= (tag (at rem0 0)) "wide")
                            (same-node? (at (at rem0 0) 0) (at (at test 1) 0))
                            (nr-symbol (at rem0 1) i))))
              (nr-build fn "divisor-pair-count" (node "")
                "(entry () ($n i64 (cast zext \"\" i32 0)) (jump (1 \"1\" \"0\")))
                 (test (($i i64) ($s i64))
                   ($square i64 (binary mul \"\" $i $i))
                   ($less i1 (compare icmp \"ult\" i64 $square $n))
                   (branch $less (2) (3)))
                 (pair ()
                   ($rem i64 (binary urem \"\" $n $i))
                   ($hit i1 (compare icmp \"eq\" i64 $rem \"0\"))
                   ($step i64 (choose i1 $hit \"2\" \"0\"))
                   ($sum i64 (binary add \"\" $s $step))
                   ($next i64 (binary add \"\" $i \"1\"))
                   (jump (1 $next $sum)))
                 (last ()
                   ($equal i1 (compare icmp \"eq\" i64 $square $n))
                   ($extra i64 (cast zext \"\" i1 $equal))
                   ($out i64 (binary add \"\" $s $extra))
                   (return $out))")
              (missing)))
          (missing)))
      (missing))))
; Keep the two loop latches independent. Each block may store to
; its designated private cell only. The outer header has one index
; read and a comparison, so the inner carry cannot be a stale load.
(defun nx-writes-only ((b node) (id i64)) bool
  (fold (j 3 (- (size b) 1)) (ok true)
    (let ((s (at b j)))
      (and ok (or (= (head s) "bind")
                  (and (= (head s) "write") (= (get s 4) (decimal id)) (= (get s 2) "i64")))))))
; Eight independent prefixes A[j] and sums of those prefixes B[j].
; An element at block t, lane j has weight 8*(blocks-t)-j. Therefore
; the full-block result is 8*sum(B)-sum(j*A[j]). Compute the correction
; by adding suffixes of lane pairs in reverse, then adding the odd lanes.
; x3 is the final prefix sum and x0 the total before the scalar tail.
(defun nx-emit-prefix ((obj node) (plan node)) unit
  (nr-word-arg obj 9 (at plan 0)) (nr-word-arg obj 10 (at plan 1))
  (va64-append obj "mov x3,#0
mov x0,#0
lsr x11,x10,#3
cbz x11,LprefixTail
movi v0.16b,#0
movi v1.16b,#0
movi v2.16b,#0
movi v3.16b,#0
movi v16.16b,#0
movi v17.16b,#0
movi v18.16b,#0
movi v19.16b,#0
LprefixBlocks:
ldp q26,q27,[x9,#32]
ldp q24,q25,[x9,#0]
add x9,x9,#64
add v0.2d,v0.2d,v24.2d
add v1.2d,v1.2d,v25.2d
add v2.2d,v2.2d,v26.2d
add v3.2d,v3.2d,v27.2d
add v16.2d,v16.2d,v0.2d
add v17.2d,v17.2d,v1.2d
add v18.2d,v18.2d,v2.2d
add v19.2d,v19.2d,v3.2d
subs x11,x11,#1
b.ne LprefixBlocks
add v16.2d,v16.2d,v17.2d
add v18.2d,v18.2d,v19.2d
add v16.2d,v16.2d,v18.2d
addp d16,v16.2d
fmov x2,d16
add v2.2d,v2.2d,v3.2d
add v24.2d,v3.2d,v2.2d
add v1.2d,v1.2d,v2.2d
add v24.2d,v24.2d,v1.2d
add v0.2d,v0.2d,v1.2d
ext v1.16b,v0.16b,v0.16b,#8
fmov x5,d1
addp d0,v0.2d
fmov x3,d0
addp d24,v24.2d
fmov x4,d24
add x4,x4,x4
add x4,x4,x5
mov x5,#8
mul x0,x2,x5
sub x0,x0,x4
and x10,x10,#7
LprefixTail:
cbz x10,LprefixDone
LprefixScalar:
ldr x4,[x9],#8
add x3,x3,x4
add x0,x0,x3
subs x10,x10,#1
b.ne LprefixScalar
LprefixDone:
ret"))
(defun nx-prefix-step ((fn node) (c node) (i i64) (j i64) (a i64) (n node)) node
  (let ((cells (at c 3)) (initial (at c 7)) (events (at c 6)))
    (if (and (/= i a) (/= i j) (/= j a) (nr-lit (at initial i) 0) (nr-lit (at initial a) 0)
             (nx-writes-only (at fn 7) j) (nx-writes-only (at fn 9) a)
             (nx-writes-only (at fn 10) j) (nx-writes-only (at fn 12) i)
             (nr-run c (at fn 9) "body") (nr-run c (at fn 10) "body")
             (nr-run c (at fn 12) "body") (= (size (at c 5)) 0)
             (nr-lit (nr-other (at cells i) "add" i) 1)
             (nr-lit (nr-other (at cells j) "add" j) 1)
             (= (size events) 1) (= (get events 0) "load64")
             (same-node? (nr-other (at cells a) "add" a) (at events 0)))
      (let ((addr (at (at events 0) 0)))
        (if (and (nr-symbol (at addr 1) j) (nr-register-arg (at addr 0) "ptr" fn))
          (two "prefix-total" (at addr 0) n) (missing)))
      (missing))))
; For i in [0,n), the inner loop reads p[0..i] in increasing order.
; With no other memory effects, carry that prefix across iterations.
; Each byte of p[0..n) remains required, and n=0 reads nothing.
(defun nx-prefix ((fn node)) node
  (let ((c (nx-context fn)) (reset (at fn 7)))
    (if (and (nr-jump (at fn 5) 1) (nr-branch (at fn 6) 2 8) (= (size (at fn 6)) 6)
             (nr-jump reset 3) (= (size reset) 5) (iv-arity (at reset 3) "write" 5)
             (nr-constant (at (at reset 3) 3) 0)
             (nr-branch (at fn 8) 4 6) (nr-jump (at fn 9) 5) (nr-jump (at fn 10) 3)
             (nx-via (at fn 11) 7) (nr-jump (at fn 12) 1)
             (= (head (ea-end (at fn 13))) "return")
             (nr-run c (at fn 5) "entry") (nr-run c reset "body") (found (nx-symbolize c 3))
             (nr-run c (at fn 6) "condition") (nr-run c (at fn 8) "condition")
             (nr-run c (at fn 13) "exit"))
      (let ((outer (nx-test c (at fn 6))) (inner (nx-test c (at fn 8))) (acc (nx-test c (at fn 13))))
        (if (and (= (tag acc) "variable") (= (tag outer) "ult") (= (tag (at outer 0)) "variable")
                 (nr-register-arg (at outer 1) "i64" fn)
                 (= (tag inner) "ule") (= (tag (at inner 0)) "variable")
                 (same-node? (at inner 1) (at outer 0)))
          (nx-prefix-step fn c (pos (at (at outer 0) 0)) (pos (at (at inner 0) 0)) (pos (at acc 0))
                          (at outer 1))
          (missing)))
      (missing))))
(defun nx-plan ((fn node) (policy node) (providers node) (bounds node)) node
  (cond
    ((and (opt-enabled policy "abs-interval-sum") (= (size fn) 13) (nr-word-function fn)
          (nx-layout fn 10)) (nx-distance fn))
    ((and (opt-enabled policy "saturating-byte-sum") (nr-exported fn) (= (size fn) 13)
          (= (get fn 2) "i32"))
     (nx-byte-sum fn (lookup bounds (eu-text (at (at fn 1) 0)))))
    ((not (nx-clean fn)) (missing))
    ((and (= (size fn) 14) (= (get fn 2) "i64") (opt-enabled policy "prefix-total"))
     (nx-prefix fn))
    ((and (= (get fn 2) "void") (> (size providers) 0))
     (let ((sig (lookup bounds (eu-text (at (at fn 1) 0)))))
       (if (found sig) (nx-blocks fn providers (at sig 0)) (missing))))
    ((and (= (size fn) 16) (nr-word-function fn)) (nx-ring fn))
    ((and (= (size fn) 13) (nr-word-function fn)) (nx-multiples fn))
    ((and (= (size fn) 10) (= (get fn 2) "i64") (= (get fn 3) "1")
          (= (ea-slot-type fn 0) "i32") (opt-enabled policy "divisor-pair-count"))
     (nx-divisors fn))
    ((and (= (size fn) 9) (nr-word-function fn))
     (let ((plan (nx-repeat fn)))
       (if (found plan) plan (nx-halves fn (nr-analyze fn providers "closed-word")))))
    ((and (= (size fn) 10) (= (get fn 3) "1") (nc-in (get fn 2) "i32 i64")
          (= (ea-slot-type fn 0) "i64") (nr-branch (at fn 7) 3 4))
     (nx-limits fn))
    ((and (= (size fn) 12) (nr-word-function fn))
     (if (nr-branch (at fn 5) 1 2) (nx-reduce-division fn)
       (let ((p (nx-product fn))) (if (found p) p (nx-saturate fn)))))
    ((and (= (get fn 2) "i64") (nr-structure fn))
     (let ((q (nr-analyze fn providers "closed-word")))
       (cond ((not (found q)) (missing))
             ((= (tag q) "ne") (nx-halves fn q))
             ((and (= (size (at q 8)) 1) (= (get (at q 8) 0) "store64")) (nx-volatile-series fn q))
             ((and (> (size providers) 0) (= (tag (nr-other (at (at q 5) 1) "add" (pos (at q 1)))) "wide"))
              (nx-word-map fn q))
             ((and (= (tag q) "ult") (= (size (at q 6)) 1)
                   (= (size (at q 7)) 0) (= (size (at q 8)) 0)
                   (nr-lit (at q 2) 0) (nr-word-function fn))
              (let ((sum (nx-affine-sum fn q)))
                (if (found sum) sum (nx-fibonacci fn q))))
             ((and (= (tag q) "ult") (= (size (at q 8)) 0)
                   (nr-simple (at q 2)) (nr-simple (at q 4))) (nx-range fn q))
             (else (let ((plan (nx-rolling fn q)))
                     (if (found plan) plan (nx-byte-reduction fn q)))))))
    (else (missing))))
(defun nx-apply ((forms node) (bounds node) (policy node) (providers node)) node
  (let ((direct (node "")))
    (when (> (size (at policy 0)) 0)
      (ir-check forms)
      (fold (i 0 (size forms)) (z 0)
        (let* ((fn (at forms i)) (plan (nx-plan fn policy providers bounds)) (kind (tag plan)))
          (when (and (found plan) (opt-enabled policy kind))
            (let* ((name (eu-text (at (at fn 1) 0))) (sig (lookup bounds name)))
              (cond
                ((or (and (= kind "periodic-byte-sum") (= (size plan) 3))
                     (nc-in kind "rolling-hash repeat-rotate shift-xor pointer-identity varying-load scalar-map block-fill block-copy volatile-series saturating-byte-sum fp64-map absorbing-byte-and prefix-total"))
                 (when (found sig)
                   (let* ((ty (cond ((= (get fn 2) "void") "v") ((= (get fn 2) "i32") "j") (else "y")))
                          (decl (nc-external (nc-sig name ty name (at sig 0) false))))
                     (push! direct (one name plan))
                     (print (cat4 name " " kind (cond
                              ((nc-in kind "pointer-identity varying-load scalar-map volatile-series") (cat " " (get plan 2)))
                              ((nc-in kind "block-fill block-copy") (cat " " (get plan 1)))
                              ((= kind "fp64-map") (cat " " (get plan 0)))
                              (else ""))))
                     (set-at! forms i (at (read-all decl) 0)))))
                (else
                  (cond
                    ((or (= kind "trailing-count") (= kind "masked-sum"))
                     (nr-add-decl forms "(extern \"@llvm.cttz.i64\" i64 \"\" \"\" (i64 \"\") (i1 \"immarg\"))"))
                    ((= kind "half-sum")
                     (nr-add-decl forms "(extern \"@llvm.ctpop.i64\" i64 \"\" \"\" (i64 \"\"))"))
                    ((nc-in kind "ceil-power fibonacci-doubling")
                     (nr-add-decl forms "(extern \"@llvm.ctlz.i64\" i64 \"\" \"\" (i64 \"\") (i1 \"immarg\"))"))
                    (else (progn0)))
                  (nr-install forms i name plan))))) 0))
      (ir-check forms) (progn0))
    direct))
(defun nx-emit ((obj node) (code node)) unit
  (each code (lambda ((item node)) unit
    (ow-label obj (ea-name (tag item)) false)
    (let ((plan (at item 0)))
      (cond ((= (tag plan) "rolling-hash") (nx-emit-rolling obj plan))
            ((= (tag plan) "periodic-byte-sum") (nx-emit-period obj plan))
            ((= (tag plan) "prefix-total") (nx-emit-prefix obj plan))
            ((= (tag plan) "absorbing-byte-and") (nx-emit-and obj plan))
            ((= (tag plan) "fp64-map") (nx-emit-fp obj plan))
            ((= (tag plan) "saturating-byte-sum") (nx-emit-bytes obj plan))
            ((= (tag plan) "volatile-series") (nx-emit-volatile obj plan))
            ((nc-in (tag plan) "block-fill block-copy") (nx-emit-blocks obj plan))
            ((nc-in (tag plan) "repeat-rotate shift-xor") (nx-emit-bits obj plan))
            ((nc-in (tag plan) "pointer-identity varying-load scalar-map") (nx-emit-words obj plan))
            (else (error "E_TRANSLATION: unknown direct loop plan")))))))
