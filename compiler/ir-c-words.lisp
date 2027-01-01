; A leading !divisor/==0 test must cover the only early exit. Symbolic
; cells at the start of the loop and at the guarded return have the
; same provenance. This admits neither a volatile read nor a changed
; dividend on the zero path.
(defun nr-nonzero ((guard node)) node
  (if (and (= (tag guard) "eq") (nr-lit (at guard 1) 0))
    (let ((x (at guard 0)))
      (cond
        ((= (tag x) "arg") x)
        ((and (= (tag x) "ne") (= (tag (at x 0)) "arg") (nr-lit (at x 1) 0)) (at x 0))
        (else (missing))))
    (missing)))
(defun nr-precondition ((fn node) (c node)) bool
  (let ((entry (at fn 5)) (early (at fn 6)))
    (and (nr-branch entry 1 2) (= (head (ea-end early)) "return")
         (nr-jump (at fn 7) 3) (nr-jump (at fn 8) 4)
         (nr-run c entry "entry") (nr-run c early "exit")
         (let ((d (nr-nonzero (nr-value c (at (ea-end entry) 1))))
               (v (nr-value c (at (ea-end early) 1))))
           (and (found d) (found v) (progn (push! c (two "zero" d v)) true)))
         (nr-run c (at fn 7) "entry") (nr-run c (at fn 8) "entry"))))
(defun nr-guarded ((fn node)) node
  (if (not (and (or (= (size fn) 12) (= (size fn) 13)) (= (get fn 2) "i64")
                (<= (size (at fn 4)) 64))) (missing)
    (let* ((c (nr-context fn (name-table 1))) (last (- (size fn) 6)))
      (set-tag! c "guard") (push! c (node ""))
      (if (and (nr-branch (at fn 9) 5 last) (= (head (ea-end (ea-block fn last))) "return")
               (fold (i 5 last) (ok true) (and ok (nr-jump (ea-block fn i) (if (= i (- last 1)) 4 (+ i 1)))))
               (nr-precondition fn c))
        (let ((loop0 (nr-iteration c 4 last)))
          (if (found loop0) (add loop0 (at c 7)) (missing))) (missing)))))
(defun nr-same-arg ((a node) (b node)) bool
  (and (= (tag a) "arg") (= (tag b) "arg") (= (get a 0) (get b 0))))
(defun nr-minus-remainder ((fn node) (q node)) node
  (let* ((d (at q 4)) (first (at q 2)) (step (at (at q 5) 0)) (zero (at q 9)))
    (if (and (= (get q 0) (get q 1)) (= (size (at q 6)) 0) (= (size (at q 7)) 0)
             (= (size (at q 8)) 0) (nr-same-arg (at zero 0) d) (nr-same-arg first (at zero 1))
             (= (tag step) "sub") (nr-symbol (at step 0) (pos (at q 0))) (nr-same-arg (at step 1) d))
      (nr-build fn "subtractive-remainder" (two "" (nr-binds first "$n") (nr-binds d "$d"))
        "(entry () ($zero i1 (compare icmp \"eq\" i64 $d \"0\"))
            (branch $zero (1) (2)))
         (zero () (return $n))
         (mod () ($r i64 (binary urem \"\" $n $d)) (return $r))")
      (missing))))
; k odd subtractions consume k^2. Set answer bits from high to low,
; retaining a bit iff its square fits the original bound. The initial
; mask is at most 2^31, so every trial square is a full uint64_t.
(defun nr-root ((fn node) (q node) (i i64) (sum node) (inc node)) node
  (let ((odd (at (at q 6) 0)) (bound (at q 4)))
    (if (and (= (tag (at q 2)) "arg") (nr-lit (at q 3) 0) (nr-lit sum 1)
             (nr-symbol bound (pos odd)) (nr-lit (at odd 0) 1)
             (nr-lit (nr-other (at odd 1) "add" (pos odd)) 2)
             (= (tag inc) "sub") (nr-symbol (at inc 0) i) (nr-symbol (at inc 1) (pos odd)))
      (nr-build fn "integer-square-root" (one "" (nr-binds (at q 2) "$n"))
        "(entry ()
            ($small i1 (compare icmp \"ult\" i64 $n \"4\"))
            (branch $small (1) (2)))
         (small ()
            ($set i1 (compare icmp \"ne\" i64 $n \"0\"))
            ($tiny i64 (cast zext \"\" i1 $set))
            (return $tiny))
         (start ()
            ($leading i64 (invoke \"\" \"\" \"\" \"@llvm.ctlz.i64\" \"\" (i64 \"\" $n) (i1 \"\" \"false\")))
            ($pairs i64 (binary lshr \"\" $leading \"1\"))
            ($bit i64 (binary lshr \"\" \"2147483648\" $pairs))
            (jump (3 $bit \"0\")))
         (trial (($mask i64) ($acc i64))
            ($candidate i64 (binary or \"\" $mask $acc))
            ($square i64 (binary mul \"\" $candidate $candidate))
            ($fits i1 (compare icmp \"ule\" i64 $square $n))
            ($chosen i64 (choose i1 $fits $candidate $acc))
            ($less i64 (binary lshr \"\" $mask \"1\"))
            ($more i1 (compare icmp \"ne\" i64 $less \"0\"))
            (branch $more (3 $less $chosen) (4)))
         (done () (return $chosen))")
      (missing))))
; For a 32-bit unsigned value, squaring without carries places bit
; i at position 2*i. Cross terms cancel in pairs, and no term can
; exceed bit 62. Apple arm64 supports the 64-bit polynomial product.
(defun nr-emit-dilation ((obj node)) unit
  (ea-fp-in obj 0 0 "float") ; FMOV S0,W0 also clears the upper lanes
  (arm-word obj 249618432) ; PMULL V0.1Q,V0.1D,V0.1D
  (ea-fp-out obj 0 0 "double")
  (arm-word obj 3596551104))
(defun nr-spread ((q node)) node
  (if (and (= (tag q) "ult") (nr-lit (at q 2) 0) (nr-lit (at q 3) 0) (nr-lit (at q 4) 32)
           (= (size (at q 6)) 0) (= (size (at q 7)) 0) (= (size (at q 8)) 2))
    (let* ((i (pos (at q 0))) (a (pos (at q 1))) (step (at q 5)) (term (nr-other (at step 1) "or" a)))
      (if (and (nr-lit (nr-other (at step 0) "add" i) 1) (= (tag term) "shl")
               (= (tag (at term 0)) "wide") (= (tag (at term 1)) "wide")
               (nr-lit (nr-other (at (at term 1) 0) "mul" i) 2)
               (let ((mask (at (at term 0) 0)))
                 (and (= (tag mask) "and") (nr-lit (at mask 1) 1)
                      (let ((shift (at mask 0)))
                        (and (= (tag shift) "lshr") (nr-argument (at shift 0) 0)
                             (nr-symbol (at shift 1) i))))))
        (node "bit-dilation") (missing))) (missing)))
(defun nr-integer-plan ((fn node) (pure node)) node
  (cond
    ((and (or (= (size fn) 12) (= (size fn) 13)) (nr-word-function fn))
     (let ((q (nr-guarded fn))) (if (= (tag q) "uge") (nr-minus-remainder fn q) (missing))))
    (else (let ((q (nr-loop fn pure))) (if (found q) (nr-recognize fn q) (missing))))))

; Effect summaries for a single, exact, ordinary word store. Evaluate
; the original arguments in place. Only the call itself is replaced.
(defun nr-store-summary ((fn node)) bool
  (and (nr-exported fn) (= (get fn 2) "void") (= (get fn 3) "2")
       (= (ea-slot-type fn 0) "ptr") (= (ea-slot-type fn 1) "i64")
       (= (size fn) 6)
       (let ((b (at fn 5)))
         (and (= (size b) 5) (= (size (at b 2)) 0) (= (head (ea-end b)) "return")
              (= (size (ea-end b)) 1)
              (let ((s (at b 3)))
                (and (= (head s) "write") (= (size s) 6) (= (eu-text (at s 1)) "")
                     (= (get s 2) "i64") (= (get s 3) "1") (= (get s 4) "0") (= (get s 5) "8")))))))
(defun nr-inline-stores ((fn node) (providers node)) unit
  (fold (i 5 (size fn)) (k 0)
    (let ((b (at fn i)))
      (fold (j 3 (- (size b) 1)) (z 0)
        (let ((s (at b j)))
          (when (and (= (head s) "do") (= (size s) 2))
            (let* ((x (at s 1)) (factory (lookup providers (eu-callee x))))
              (when (and (found factory) (= (get factory 0) "store") (= (size x) 8)
                         (nr-plain-call x) (= (ea-param-ty x 0) "ptr") (= (ea-param-ty x 1) "i64")
                         (= (eu-text (at (at x 7) 1)) ""))
                (let ((w (at (read-all "(write \"\" i64 1 0 8)") 0)))
                  (set-at! w 3 (ea-param x 1)) (set-at! w 4 (ea-param x 0))
                  (set-at! b j w))
                (print (cat3 (eu-text (at (at fn 1) 0)) " single-store " (tag factory))))))) 0)
      (progn0)) 0)
  (progn0))
; Prove out[i] = base + i*stride. The private index is the only other
; store. The result is a stream of complete pairs and a scalar tail.
(defun nr-progression ((fn node)) node
  (if (not (and (= (get fn 2) "void") (nr-structure fn)
                (nr-bare (at fn (- (size fn) 1))))) (missing)
    (let* ((c (nr-context fn (node ""))) (last (- (size fn) 6)))
      (set-tag! c "consumer") (push! c (node ""))
      (if (not (and (nr-run c (at fn 5) "entry") (= (size (at c 4)) 1))) (missing)
        (let* ((id (at (at c 4) 0)) (i (pos id)) (cells (at c 3)) (events (at c 6)))
          (if (not (and (nr-lit (at cells i) 0) (progn (set-at! cells i (one "variable" id)) true)
                        (nr-run c (at fn 6) "condition")
                        (fold (j 2 last) (ok true) (and ok (nr-run c (ea-block fn j) "body")))
                        (= (size (at c 5)) 0) (= (size events) 1)
                        (nr-lit (nr-other (at cells i) "add" i) 1))) (missing)
            (let* ((test (nr-value c (at (ea-end (at fn 6)) 1))) (store (at events 0)))
              (if (not (and (= (tag test) "ult") (nr-symbol (at test 0) i)
                            (= (tag store) "store") (nr-symbol (at (at store 0) 1) i)
                            (= (tag (at store 1)) "add"))) (missing)
                (let* ((dst (at (at store 0) 0)) (n (at test 1))
                       (base (at (at store 1) 0)) (step (nr-other (at (at store 1) 1) "mul" i)))
                  (if (and (nr-register-arg dst "ptr" fn) (nr-register-arg n "i64" fn)
                           (or (= (tag base) "lit") (nr-register-arg base "i64" fn))
                           (or (= (tag step) "lit") (nr-register-arg step "i64" fn)))
                    (add (add (two "progression-store" dst n) base) step)
                    (missing)))))))))))
(defun nr-word-arg ((obj node) (reg i64) (arg0 node)) unit
  (if (= (tag arg0) "lit") (arm-imm obj reg (integer (eu-text (at arg0 0))))
    (ea-mov obj reg (pos (at arg0 0)))))
(defun nr-emit-progression ((obj node) (plan node)) unit
  (fold (i 0 4) (k 0) (nr-word-arg obj (+ i 9) (at plan i)) 0)
  (va64-append obj "cbz x10,Ldone
lsr x13,x10,#3
cbz x13,Lscalar
dup v0.2d,x11
add x14,x11,x12
dup v1.2d,x14
ext v0.16b,v0.16b,v1.16b,#8
add x14,x12,x12
dup v4.2d,x14
add v1.2d,v0.2d,v4.2d
add v2.2d,v1.2d,v4.2d
add v3.2d,v2.2d,v4.2d
add v4.2d,v4.2d,v4.2d
add v4.2d,v4.2d,v4.2d
Lpair:
stp q0,q1,[x9]
stp q2,q3,[x9,#32]
add v0.2d,v0.2d,v4.2d
add v1.2d,v1.2d,v4.2d
add v2.2d,v2.2d,v4.2d
add v3.2d,v3.2d,v4.2d
add x9,x9,#64
subs x13,x13,#1
b.ne Lpair
and x10,x10,#7
cbz x10,Ldone
fmov x11,d0
Lscalar:
str x11,[x9],#8
add x11,x11,x12
subs x10,x10,#1
b.ne Lscalar
Ldone:
ret
"))
; M = floor((2^32-1)/d). For 1 <= d < 2^32 and any u32 x,
; 0 <= x/d - x*M/2^32 <= x/2^32 < 1. Thus the high product
; underestimates the quotient by at most one, even for d=1.
; min(r, (r-d) mod 2^32) performs the single correction.
(defun nr-modulo-plan ((fn node)) node
  (if (not (and (= (get fn 2) "i64") (= (size fn) 13))) (missing)
    (let ((q (nr-guarded fn)))
      (if (not (and (= (tag q) "ult") (/= (get q 0) (get q 1)) (nr-lit (at q 2) 0)
                    (nr-lit (at q 3) 0) (nr-lit (at (at q 9) 1) 0) (= (size (at q 6)) 0)
                    (= (size (at q 7)) 1) (= (size (at q 8)) 1))) (missing)
        (let* ((i (pos (at q 0))) (a (pos (at q 1))) (n (at q 4)) (d (at (at q 9) 0))
               (item (nr-other (at (at q 5) 1) "add" a)))
          (if (and (nr-register-arg n "i64" fn) (nr-register-arg d "i32" fn)
                   (nr-lit (nr-other (at (at q 5) 0) "add" i) 1)
                   (= (tag item) "wide") (= (tag (at item 0)) "urem")
                   (nr-same-arg (at (at item 0) 1) d)
                   (let ((load (at (at item 0) 0)))
                     (and (= (tag load) "read32") (nr-symbol (at load 1) i)
                          (nr-register-arg (at load 0) "ptr" fn))))
            (add (two "reciprocal-modulo" (at (at (at item 0) 0) 0) n) d)
            (missing)))))))
(defun nr-emit-modulo ((obj node) (plan node)) unit
  (fold (i 0 3) (k 0) (nr-word-arg obj (+ i 9) (at plan i)) 0)
  (ea-range obj 11 32 false)
  (va64-append obj "mov x0,#0
cbz x11,LmodEnd
cbz x10,LmodEnd
lsr x12,x10,#3
cbz x12,LmodScalar
mov x13,#65535
movk x13,#65535,lsl #16
udiv x13,x13,x11
dup v4.4s,w13
dup v5.4s,w11
movi v0.16b,#0
movi v1.16b,#0
LmodVector:
ldp q16,q17,[x9],#32
umull v18.2d,v16.2s,v4.2s
umull2 v19.2d,v16.4s,v4.4s
umull v20.2d,v17.2s,v4.2s
umull2 v21.2d,v17.4s,v4.4s
uzp2 v18.4s,v18.4s,v19.4s
uzp2 v20.4s,v20.4s,v21.4s
mls v16.4s,v18.4s,v5.4s
mls v17.4s,v20.4s,v5.4s
sub v18.4s,v16.4s,v5.4s
sub v20.4s,v17.4s,v5.4s
umin v16.4s,v16.4s,v18.4s
umin v17.4s,v17.4s,v20.4s
uadalp v0.2d,v16.4s
uadalp v1.2d,v17.4s
subs x12,x12,#1
b.ne LmodVector
add v0.2d,v0.2d,v1.2d
addp d0,v0.2d
fmov x0,d0
and x10,x10,#7
cbz x10,LmodEnd
LmodScalar:
ldr w12,[x9],#4
udiv x13,x12,x11
msub x12,x13,x11,x12
add x0,x0,x12
subs x10,x10,#1
b.ne LmodScalar
LmodEnd:
ret
"))
(defun nr-prepare-arrays ((forms node) (bounds node) (report bool)) node
  (let ((code (node "")))
    (fold (i 0 (size forms)) (z 0)
      (let ((fn (at forms i)))
        (when (and (nr-exported fn) (<= (eu-num (at fn 3)) 8))
          (let* ((plan (cond
                         ((= (get fn 2) "void") (nr-progression fn))
                         ((and (= (get fn 2) "i64") (= (get fn 3) "1") (= (ea-slot-type fn 0) "i32"))
                          (nr-spread (nr-analyze fn (node "") "spread")))
                         (else (nr-modulo-plan fn))))
                 (name (eu-text (at (at fn 1) 0))) (params (lookup bounds name)))
            (when (and (found plan) (found params))
              (let* ((ty (if (= (get fn 2) "void") "v" "y"))
                     (decl (nc-external (nc-sig name ty name (at params 0) false))))
                (when (= (size code) 0) (ir-check forms) (progn0))
                (when report (print (cat3 name " " (tag plan))))
                (push! code (one name plan))
                (set-at! forms i (at (read-all decl) 0))))))) 0)
    code))
(defun nr-emit-arrays ((obj node) (code node)) unit
  (each code (lambda ((decl node)) unit
    (let ((plan (at decl 0)))
      (ow-label obj (ea-name (tag decl)) false)
      (cond ((= (tag plan) "bit-dilation") (nr-emit-dilation obj))
            ((= (tag plan) "progression-store") (nr-emit-progression obj plan))
            ((= (tag plan) "reciprocal-modulo") (nr-emit-modulo obj plan))
            (else (error "C: invalid array plan")))))))
(defun nr-native-object ((forms node) (bounds node) (policy node)) node
  (let ((plans (nr-prepare-arrays forms bounds false)))
    (when (> (size plans) 0) (ir-check forms) (progn0))
    (let ((obj (ea-module-with forms "" true "" policy))) (nr-emit-arrays obj plans) obj)))
