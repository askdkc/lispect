; Read-only byte scans. A scan may address a parameter plus an
; induction variable. Count *all* loads, including discarded reads.
; The sole possible writes are to one private loop index.
(defun nr-scan-rhs ((c node) (ty str) (x node)) node
  (let ((op (head x)))
    (cond
      ((and (= op "offset") (= ty "ptr") (= (size x) 6) (= (eu-text (at x 1)) "")
            (= (eu-text (at x 2)) "i8") (= (get x 3) "ptr") (= (get (at x 5) 0) "i64"))
       (let ((base (nr-value c (at x 4))) (index (nr-value c (at (at x 5) 1))))
         (if (and (= (tag base) "arg") (= (tag index) "variable"))
           (two "indexed" base index) (missing))))
      ((and (= op "read") (= ty "i8") (= (size x) 4) (= (eu-text (at x 1)) "") (= (get x 3) "1"))
       (let ((address (nr-value c (at x 2))))
         (if (= (tag address) "indexed")
           (progn (push! (at c 6) (share address)) (one "byte" address))
           (missing))))
      ((and (= op "cast") (= ty "i32") (= (get x 1) "zext") (= (eu-text (at x 2)) "") (= (get x 3) "i8"))
       (nr-value c (at x 4)))
      ((and (= op "compare") (= (get x 1) "icmp") (nc-in (get x 3) "i8 i32 i64"))
       (let ((a (nr-value c (at x 4))) (b (nr-value c (at x 5))))
         (if (and (found a) (found b)) (two (eu-text (at x 2)) a b) (missing))))
      (else (missing)))))
(defun nr-argument ((e node) (id i64)) bool
  (and (= (tag e) "arg") (= (pos (at e 0)) id)))
(defun nr-byte ((e node) (param i64) (index i64)) bool
  (and (= (tag e) "byte") (nr-argument (at (at e 0) 0) param) (nr-symbol (at (at e 0) 1) index)))
(defun nr-branch ((b node) (yes i64) (no i64)) bool
  (let ((s (ea-end b)))
    (and (= (head s) "branch") (= (size (at s 2)) 1) (= (size (at s 3)) 1)
         (= (get (at s 2) 0) (decimal yes)) (= (get (at s 3) 0) (decimal no)))))
(defun nr-bare ((b node)) bool (and (= (size b) 4) (= (size (at b 2)) 0)))
(defun nr-returning ((b node) (n i64)) bool
  (and (nr-bare b) (= (head (ea-end b)) "return") (nr-constant (at (ea-end b) 1) n)))
(defun nr-strlen ((fn node) (c node) (id i64)) node
  (let ((check (at fn 6)) (step (at fn 7)) (exit0 (at fn 8)))
    (if (and (= (get fn 2) "i64") (= (get fn 3) "1") (= (ea-slot-type fn 0) "ptr")
             (nr-branch check 2 3) (nr-jump step 1) (= (head (ea-end exit0)) "return")
             (nr-run c check "scan") (= (size (at c 6)) 1)
             (let ((cmp (nr-value c (at (ea-end check) 1))))
               (and (= (tag cmp) "ne") (nr-byte (at cmp 0) 0 id) (nr-lit (at cmp 1) 0)))
             (nr-run c exit0 "exit") (nr-symbol (nr-value c (at (ea-end exit0) 1)) id)
             (nr-run c step "body") (= (size (at c 5)) 0)
             (nr-lit (nr-other (at (at c 3) id) "add" id) 1))
      (let ((decl (at (read-all "(extern \"@scan\" i64 \"\" \"\" (ptr \"\"))") 0)))
        (set-at! decl 1 (at (at fn 1) 0))
        (one "arm64-terminator" decl))
      (missing))))
(defun nr-valid-span ((arg0 node) (len i64)) bool
  (and (= (size arg0) 3) (= (get arg0 0) "PKh") (>= (integer (get arg0 1)) len)))
(defun nr-bounded-result ((fn node) (c node) (params node) (id i64) (n node)) node
  (let* ((a (at params 0)) (b (at params 1)) (count (integer (eu-text (at n 0))))
         (cmp (nr-value c (at (ea-end (at fn 7)) 1)))
         (hit (at fn 8)) (end (at fn 12)) (reads (size (at c 6))))
    (cond
      ((or (<= count 0) (not (nr-valid-span a count)) (/= (size cmp) 2)
           (not (nr-byte (at cmp 0) 0 id))) (missing))
      ((and (= reads 1) (= (tag cmp) "eq") (nr-argument (at cmp 1) 1) (= (get b 0) "h")
            (nr-returning hit 1) (nr-returning end 0))
       (nr-build fn "hosted-memchr" (one "" (nr-binds n "$n"))
         "(entry ()
            ($needle i32 (cast zext \"\" i8 1))
            ($found ptr (invoke \"\" \"\" \"\" \"@memchr\" \"\" (ptr \"\" 0) (i32 \"\" $needle) (i64 \"\" $n)))
            ($ok i1 (compare icmp \"ne\" ptr $found \"null\"))
            ($ret i32 (cast zext \"\" i1 $ok))
            (return $ret))"))
      ((and (= reads 2) (= (tag cmp) "ne") (nr-valid-span b count) (nr-byte (at cmp 1) 1 id)
            (nr-returning hit 0) (nr-returning end 1))
       (nr-build fn "hosted-memcmp" (one "" (nr-binds n "$n"))
         "(entry ()
            ($diff i32 (invoke \"\" \"\" \"\" \"@memcmp\" \"\" (ptr \"\" 0) (ptr \"\" 1) (i64 \"\" $n)))
            ($ok i1 (compare icmp \"eq\" i32 $diff \"0\"))
            ($ret i32 (cast zext \"\" i1 $ok))
            (return $ret))"))
      (else (missing)))))
(defun nr-bounded-scan ((fn node) (c node) (params node) (id i64)) node
  (if (and (= (get fn 2) "i32") (= (get fn 3) "2") (= (size params) 2)
           (nr-branch (at fn 6) 2 7) (nr-branch (at fn 7) 3 4)
           (nr-bare (at fn 9)) (nr-jump (at fn 9) 5)
           (nr-bare (at fn 10)) (nr-jump (at fn 10) 6) (nr-jump (at fn 11) 1)
           (nr-run c (at fn 6) "scan") (nr-run c (at fn 7) "scan")
           (nr-run c (at fn 11) "body") (= (size (at c 5)) 0)
           (nr-lit (nr-other (at (at c 3) id) "add" id) 1))
    (let ((test (nr-value c (at (ea-end (at fn 6)) 1))))
      (if (and (= (tag test) "ult") (nr-symbol (at test 0) id) (= (tag (at test 1)) "lit"))
        (nr-bounded-result fn c params id (at test 1)) (missing)))
    (missing)))
(defun nr-scan ((fn node) (facts node)) node
  (if (and (found facts) (or (= (size fn) 9) (= (size fn) 13))
           (<= (size (at fn 4)) 64) (nr-jump (at fn 5) 1))
    (let* ((c (nr-context fn (name-table 1))) (vars (at c 4)) (cells (at c 3)))
      (push! c (node ""))
      (if (and (nr-run c (at fn 5) "entry") (= (size vars) 1)
               (nr-lit (at cells (pos (at vars 0))) 0))
        (let ((id (pos (at vars 0))))
          (set-at! cells id (one "variable" (iv-num id)))
          (if (= (size fn) 9) (nr-strlen fn c id) (nr-bounded-scan fn c (at facts 0) id)))
        (missing)))
    (missing)))
; Additional summaries are used only within the same closed link. A
; matching local name in another file is not an imported definition.
(defun nr-imported ((forms node) (name str)) bool
  (fold (i 0 (size forms)) (yes false)
    (let ((f (at forms i)))
      (or yes (and (= (head f) "extern") (= (eu-text (at f 1)) name))))))
(defun nr-exported ((fn node)) bool
  (and (= (head fn) "native") (= (size (at fn 1)) 2)
       (let ((abi (at (at fn 1) 1)))
         (and (= (size abi) (+ (eu-num (at fn 3)) 3))
              (= (eu-text (at abi 1)) "") (= (eu-text (at abi 2)) "")))))
(defun nr-load-summary ((fn node)) bool
  (and (nr-exported fn) (= (get fn 2) "i64") (= (get fn 3) "1") (= (ea-slot-type fn 0) "ptr")
       (= (size fn) 6)
       (let ((b (at fn 5)))
         (and (= (size b) 5) (= (size (at b 2)) 0) (= (head (at b 3)) "bind")
              (= (head (ea-end b)) "return") (= (get (at b 3) 1) (get (ea-end b) 1))
              (let ((x (at (at b 3) 2)))
                (and (= (head x) "read") (= (size x) 4) (= (eu-text (at x 1)) "")
                     (= (get x 2) "0") (= (get x 3) "8")))))))
(defun nr-plain-call ((x node)) bool
  (and (= (head x) "invoke") (= (eu-text (at x 1)) "") (= (eu-text (at x 2)) "")
       (= (eu-text (at x 3)) "") (= (eu-text (at x 5)) "") (= (eu-text (at (at x 6) 1)) "")))
(defun nr-special-rhs ((c node) (ty str) (x node) (phase str)) node
  (let ((op (head x)) (mode (tag c)))
    (cond
      ((= mode "closed-word") (nx-rhs c ty x phase))
      ((and (= mode "guard") (= phase "entry") (= op "compare") (= (get x 1) "icmp")
            (nc-in (get x 3) "i1 i32 i64") (nr-reference (at x 4)) (nr-reference (at x 5)))
       (let ((a (nr-value c (at x 4))) (b (nr-value c (at x 5))))
         (if (and (found a) (found b)) (two (eu-text (at x 2)) a b) (missing))))
      ((and (nc-in mode "spread guard") (= phase "body") (= ty "i64") (= op "cast")
            (= (get x 1) "zext") (= (get x 3) "i32") (= (eu-text (at x 2)) ""))
       (one "wide" (nr-value c (at x 4))))
      ((and (= mode "spread") (= phase "body") (= op "binary") (= (eu-text (at x 2)) "")
            (or (and (= ty "i32") (nc-in (get x 1) "and mul lshr"))
                (and (= ty "i64") (= (get x 1) "shl"))))
       (let ((a (nr-value c (at x 3))) (b (nr-value c (at x 4))))
         (when (nc-in (get x 1) "shl lshr") (put (at c 6) (get x 1)))
         (if (and (found a) (found b)) (two (get x 1) a b) (missing))))
      ((and (= mode "crc") (= phase "entry") (= ty "i32") (= op "freeze"))
       (nr-value c (at x 1)))
      ((and (= mode "crc") (= phase "entry") (= ty "i32") (= op "cast")
            (= (get x 1) "zext") (= (eu-text (at x 2)) "") (= (get x 3) "i8"))
       (one "extend" (nr-value c (at x 4))))
      ((and (= mode "crc") (= ty "i32") (or (= phase "body") (= phase "entry"))
            (nr-total-op x) (or (nc-in (get x 1) "xor sub and") (and (= (get x 1) "lshr")
                                                                    (nr-constant (at x 4) 1))))
       (let ((a (nr-value c (at x 3))) (b (nr-value c (at x 4))))
         (if (and (found a) (found b)) (two (get x 1) a b) (missing))))
      ((/= phase "body") (missing))
      ((and (= mode "guard") (= op "offset") (= ty "ptr") (= (size x) 6)
            (= (eu-text (at x 1)) "") (= (eu-text (at x 2)) "i32")
            (= (get x 3) "ptr") (= (get (at x 5) 0) "i64"))
       (let ((base (nr-value c (at x 4))) (index (nr-value c (at (at x 5) 1))))
         (if (and (= (tag base) "arg") (= (tag index) "variable"))
           (two "word-at" base index) (missing))))
      ((and (= mode "guard") (= op "read") (= ty "i32") (= (size x) 4)
            (= (eu-text (at x 1)) "") (= (get x 3) "4"))
       (let ((addr (nr-value c (at x 2))))
         (if (= (tag addr) "word-at")
           (progn (put (at c 6) "load") (two "read32" (at addr 0) (at addr 1))) (missing))))
      ((and (= mode "guard") (= op "binary") (= ty "i32") (= (get x 1) "urem")
            (= (eu-text (at x 2)) ""))
       (put (at c 5) "urem") (two "urem" (nr-value c (at x 3)) (nr-value c (at x 4))))
      ((and (= op "offset") (= ty "ptr") (= (size x) 6) (= (eu-text (at x 1)) "")
            (= (eu-text (at x 2)) "i64") (= (get x 3) "ptr") (= (get (at x 5) 0) "i64"))
       (let ((base (nr-value c (at x 4))) (index (nr-value c (at (at x 5) 1))))
         (if (and (= (tag base) "arg") (= (tag index) "variable"))
           (two "indexed" base index) (missing))))
      ((and (= op "cast") (= (get x 1) "trunc") (= ty "i8") (= (get x 3) "i64")
            (= (eu-text (at x 2)) "") (found (nr-value c (at x 4))))
       (one "low-byte" (nr-value c (at x 4))))
      ((and (= mode "consumer") (= op "invoke") (>= (size x) 7) (nr-plain-call x))
       (let* ((kind (lookup (at c 1) (eu-callee x))) (a (nr-value c (ea-param x 0))))
         (cond
           ((and (found kind) (= (get kind 0) "load") (= (size x) 7) (= (ea-param-ty x 0) "ptr")
                 (= (tag a) "arg") (= ty "i64"))
            (push! (at c 6) (one "read" x)) (one "load" a))
           ((and (found kind) (= (get kind 0) "crc") (= (size x) 8) (= ty "i32")
                 (= (ea-param-ty x 0) "i32") (= (ea-param-ty x 1) "i8")
                 (= (eu-text (at (at x 7) 1)) "zeroext ") (found a))
            (push! (at c 6) (one "crc" x)) (two "crc" a (nr-value c (ea-param x 1))))
           (else (missing)))))
      (else (missing)))))
(defun nr-effect-write ((c node) (s node)) bool
  (let ((addr (nr-value c (at s 4))) (value (nr-value c (at s 3))))
    (and (= (tag addr) "indexed") (found value)
         (progn (push! (at c 6) (two "store" addr value)) true))))
(defun nr-restricted ((params node) (arg0 node)) bool
  (and (= (tag arg0) "arg")
       (let ((a (at params (pos (at arg0 0)))))
         (and (= (size a) 2) (= (get a 1) "restrict") (nc-in (get a 0) "PKy Py PKm Pm")))))
(defun nr-register-arg ((v node) (ty str) (fn node)) bool
  ; The short emitters address x0..x7 by parameter position. A previous
  ; FP or aggregate argument can change that position on Darwin.
  (and (= (tag v) "arg") (< (pos (at v 0)) 8) (= (ea-slot-type fn (pos (at v 0))) ty)
       (fold (i 0 (pos (at v 0))) (ok true)
         (and ok (nc-in (ea-slot-type fn i) "i1 i8 i16 i32 i64 ptr")))))
; The two restrict-qualified pointers name disjoint objects. All
; observations are accounted for: exactly one indexed store and one
; read through a proven, closed, noncapturing provider. The sum is
; n*value, modulo 2^64. Preserve the no-access path for n == 0.
(defun nr-load-series ((fn node) (params node) (loop0 node) (i i64) (a i64) (step node)) node
  (let* ((trace (at loop0 8)) (n (at loop0 4)) (store (at trace 0)) (read0 (at trace 1))
         (sum (nr-other step "add" a)))
    (if (and (= (tag store) "store") (= (tag read0) "read") (= (tag sum) "load")
             (nr-lit (at loop0 3) 0) (nr-symbol (at (at store 0) 1) i) (nr-register-arg n "i64" fn))
      (let* ((mask (nr-other (at store 1) "xor" i)) (to (at (at store 0) 0)) (from (at sum 0)))
        (if (and (nr-restricted params to) (nr-restricted params from) (/= (get to 0) (get from 0))
                 (nr-register-arg from "ptr" fn) (nr-register-arg to "ptr" fn)
                 (or (= (tag mask) "lit") (nr-register-arg mask "i64" fn)))
          (let* ((name (eu-text (at (at fn 1) 0))) (decl (nc-external (nc-sig name "y" name params false)))
                 (code (add (add (two name from to) n) mask)))
            (add (two "invariant-load" (at (read-all decl) 0) (node (eu-callee (at read0 0)))) code))
          (missing))) (missing))))
; Fill eight successive words from a pair of lane indices. The scalar
; tail starts at floor(n/8)*8. The 16-byte seed is literal data.
(defun nr-fill-emit ((obj node) (args node)) unit
  (let ((mask (at args 3)))
    (if (= (tag mask) "lit") (arm-imm obj 10 (integer (eu-text (at mask 0))))
      (ea-mov obj 10 (pos (at mask 0)))))
  (fold (i 0 3) (k 0) (ea-mov obj (+ i 14) (pos (at (at args i) 0))) 0)
  (va64-append obj "cbz x16,Lempty
ldr x13,[x14]
mul x0,x13,x16
lsr x8,x16,#3
mov x12,#3
lsl x9,x8,x12
cbz x8,Ltail
adr x11,Lseed
mov x12,#8
dup v6.2d,x10
dup v7.2d,x12
ldr q0,[x11]
mov x12,#2
dup v16.2d,x12
mov x12,#4
dup v17.2d,x12
mov x12,#6
dup v18.2d,x12
Lbody:
add v25.2d,v0.2d,v16.2d
add v26.2d,v0.2d,v17.2d
add v27.2d,v0.2d,v18.2d
eor v24.16b,v0.16b,v6.16b
eor v25.16b,v25.16b,v6.16b
eor v26.16b,v26.16b,v6.16b
eor v27.16b,v27.16b,v6.16b
stp q24,q25,[x15,#0]
stp q26,q27,[x15,#32]
add x15,x15,#64
add v0.2d,v0.2d,v7.2d
subs x8,x8,#1
b.ne Lbody
Ltail:
cmp x9,x16
b.eq Ldone
Lscalar:
eor x12,x9,x10
str x12,[x15],#8
add x9,x9,#1
cmp x9,x16
b.ne Lscalar
Ldone:
ret
Lempty:
mov x0,#0
ret
Lseed:
.short 0,0,0,0,1,0,0,0
"))
; Exactly eight reflected IEEE CRC transitions. The AArch64 instruction
; consumes the low byte directly. No data-dependent lookup or generated
; table. The caller must explicitly enable the target feature.
(defun nr-crc-step ((fn node) (loop0 node) (state i64) (seed node) (step node)) node
  (if (and (nr-lit (at loop0 4) 8) (= (tag seed) "xor") (nr-argument (at seed 0) 0)
           (= (tag (at seed 1)) "extend") (nr-argument (at (at seed 1) 0) 1)
           (= (tag step) "xor") (nr-shift-by-one (at step 0) "lshr" state)
           (= (tag (at step 1)) "and") (nr-lit (at (at step 1) 1) 3988292384)
           (let ((mask (at (at step 1) 0)))
             (and (= (tag mask) "sub") (nr-lit (at mask 0) 0)
                  (nr-lit (nr-other (at mask 1) "and" state) 1))))
    (nr-build fn "crc32-byte" (node "")
      "(entry ()
         ($b i32 (cast zext \"\" i8 1))
         ($crc i32 (invoke \"\" \"\" \"\" \"@llvm.aarch64.crc32b\" \"\" (i32 \"\" 0) (i32 \"\" $b)))
         (return $crc))")
    (missing)))
(defun nr-crc-chain ((fn node) (loop0 node) (i i64) (a i64) (step node)) node
  (let ((call (at (at loop0 8) 0)) (n (at loop0 4)) (seed (at loop0 3)))
    (if (and (= (tag call) "crc") (= (tag seed) "arg") (= (tag step) "crc")
             (nr-symbol (at step 0) a) (= (tag (at step 1)) "low-byte")
             (nr-simple (nr-other (at (at step 1) 0) "mul" i)))
      (let ((stride (nr-other (at (at step 1) 0) "mul" i)))
        (add (nr-build fn "crc32-stream"
               (add (two "" (nr-binds seed "$seed") (nr-binds n "$n")) (nr-binds stride "$stride"))
               "(entry ()
                  ($empty i1 (compare icmp \"eq\" i64 $n \"0\"))
                  ($delta i32 (cast trunc \"\" i64 $stride))
                  (branch $empty (2 $seed) (1 $n $seed \"0\")))
                (step (($k i64) ($c i32) ($x i32))
                  ($v i32 (invoke \"\" \"\" \"\" \"@llvm.aarch64.crc32b\" \"\" (i32 \"\" $c) (i32 \"\" $x)))
                  ($next i32 (binary add \"\" $x $delta))
                  ($left i64 (binary sub \"\" $k \"1\"))
                  ($more i1 (compare icmp \"ne\" i64 $left \"0\"))
                  (branch $more (1 $left $v $next) (2 $v)))
                (done (($out i32)) (return $out))")
             (node (eu-callee (at call 0)))))
      (missing))))
(defun nr-effects ((fn node) (params node) (table node) (provider bool)) node
  (let ((loop0 (nr-analyze fn table (if provider "crc" "consumer"))))
    (if (and (= (tag loop0) "ult") (nr-lit (at loop0 2) 0)
             (= (size (at loop0 6)) 0) (= (size (at loop0 7)) 0))
      (let* ((i (pos (at loop0 0))) (a (pos (at loop0 1))) (step (at (at loop0 5) 1))
             (events (size (at loop0 8))))
        (cond
          ((not (nr-lit (nr-other (at (at loop0 5) 0) "add" i) 1)) (missing))
          (provider (if (= events 0) (nr-crc-step fn loop0 a (at loop0 3) step) (missing)))
          ((/= (tag (at loop0 4)) "arg") (missing))
          ((and (= events 2) (= (get fn 2) "i64")) (nr-load-series fn params loop0 i a step))
          ((and (= events 1) (= (get fn 2) "i32")) (nr-crc-chain fn loop0 i a step))
          (else (missing)))) (missing))))

(defun nr-imports ((p node) (c node)) node
  (let ((table (name-table (size p))))
    (each p (lambda ((fn node)) unit
      (when (and (nr-exported fn) (nr-summary fn)
                 (nr-imported c (eu-text (at (at fn 1) 0))))
        (name-insert table (two (eu-text (at (at fn 1) 0)) (at fn 3) (at fn 5)))))) table))
; Only for the Darwin hosted contract. A 16-byte aligned granule
; containing a live character is readable as a whole. Never issue a
; load from the next granule until the current vector tests nonzero.
; Ignore the prefix by shifting its four-bit-per-byte match mask.
(defun nr-terminator () str
  "and x2,x0,#15
sub x1,x0,x2
ldr q0,[x1]
movi v7.16b,#0
add x2,x2,x2
add x2,x2,x2
cmeq v0.16b,v0.16b,v7.16b
shrn v0.8b,v0.8h,#4
fmov x4,d0
lsr x4,x4,x2
cbnz x4,Lhead
add x1,x1,#16
Lnext:
ldr q0,[x1,#0]
uminv b16,v0.16b
fmov x8,d16
cbz x8,Lhit0
ldr q1,[x1,#16]
uminv b17,v1.16b
fmov x9,d17
cbz x9,Lhit1
ldr q2,[x1,#32]
uminv b18,v2.16b
fmov x10,d18
cbz x10,Lhit2
ldr q3,[x1,#48]
uminv b19,v3.16b
fmov x11,d19
add x1,x1,#64
cbnz x11,Lnext
sub x1,x1,#16
b Llast
Lhit0:
cmeq v0.16b,v0.16b,v7.16b
shrn v0.8b,v0.8h,#4
fmov x4,d0
b Lfound
Lhit1:
cmeq v0.16b,v1.16b,v7.16b
shrn v0.8b,v0.8h,#4
fmov x4,d0
add x1,x1,#16
b Lfound
Lhit2:
cmeq v0.16b,v2.16b,v7.16b
shrn v0.8b,v0.8h,#4
fmov x4,d0
add x1,x1,#32
b Lfound
Llast:
cmeq v0.16b,v3.16b,v7.16b
shrn v0.8b,v0.8h,#4
fmov x4,d0
Lfound:
sub x1,x1,x0
rbit x4,x4
clz x4,x4
lsr x4,x4,#2
add x0,x1,x4
ret
Lhead:
rbit x4,x4
clz x4,x4
lsr x0,x4,#2
ret
")
(defun nr-report ((name str) (plan node)) unit
  (print (cat4 name " " (tag plan) (if (= (size plan) 1) "" (cat " " (get plan 1))))))
(defun nr-install ((forms node) (i i64) (name str) (plan node)) unit
  (when (found plan)
    (when (or (= (tag plan) "crc32-byte") (= (tag plan) "crc32-stream"))
      (nr-add-decl forms "(extern \"@llvm.aarch64.crc32b\" i32 \"\" \"\" (i32 \"\") (i32 \"\"))"))
    (nr-report name plan)
    (set-at! forms i (at plan 0))))
(defun nr-specialize ((p node) (c node) (cb node) (crc bool) (code node)) unit
  (let ((table (node "")))
    (fold (i 0 (size p)) (z 0)
      (let ((fn (at p i)))
        (when (nr-exported fn)
          (let* ((name (eu-text (at (at fn 1) 0))) (imported (nr-imported c name)))
            (cond
              ((and imported (nr-store-summary fn)) (push! table (one name (node "store"))))
              ((and imported (nr-load-summary fn)) (push! table (one name (node "load"))))
              ((and crc (= (get fn 2) "i32") (= (get fn 3) "2")
                    (= (ea-slot-type fn 0) "i32") (= (ea-slot-type fn 1) "i8")
                    (= (eu-text (at (at (at fn 1) 1) 4)) "zeroext"))
               (let ((plan (nr-effects fn (node "") table true)))
                 (when (and imported (found plan)) (push! table (one name (node "crc"))))
                 (nr-install p i name plan)))
              (else (progn0)))))) 0)
    (when (> (size table) 0)
      (fold (i 0 (size c)) (z 0)
        (let ((fn (at c i)))
          (when (= (head fn) "native") (nr-inline-stores fn table))
          (when (and (nr-exported fn) (nc-in (get fn 2) "i32 i64"))
            (let* ((name (eu-text (at (at fn 1) 0))) (params (lookup cb name)))
              (when (found params)
                (let ((plan (nr-effects fn (at params 0) table false)))
                  (when (= (tag plan) "invariant-load") (push! code (at plan 2)))
                  (nr-install c i name plan)))))) 0)
      (progn0))))
(defun nr-hosted ((forms node) (bounds node) (scans node)) unit
  (fold (i 0 (size forms)) (z 0)
    (let ((fn (at forms i)))
      (when (nr-exported fn)
        (let* ((name (eu-text (at (at fn 1) 0))) (plan (nr-scan fn (lookup bounds name))))
          (when (found plan)
            (cond
              ((= (tag plan) "arm64-terminator") (put scans name))
              ((= (tag plan) "hosted-memchr")
               (nr-add-decl forms "(extern \"@memchr\" ptr \"\" \"\" (ptr \"\") (i32 \"\") (i64 \"\"))"))
              (else (nr-add-decl forms "(extern \"@memcmp\" i32 \"\" \"\" (ptr \"\") (ptr \"\") (i64 \"\"))")))
            (nr-install forms i name plan))))) 0)
  (progn0))
(defun nr-module ((forms node) (bounds node) (hosted bool) (code node) (policy node) (providers node)) node
  (let ((scans (node "")))
    (when hosted (nr-hosted forms bounds scans))
    (ir-check forms)
    (let* ((extra (nx-apply forms bounds policy providers)) (plans (nr-prepare-arrays forms bounds true))
           (obj (progn (when (> (size plans) 0) (ir-check forms) (progn0)) (ea-module forms "" true ""))))
      (nr-emit-arrays obj plans)
      (nx-emit obj extra)
      (each code (lambda ((args node)) unit
        (ow-label obj (ea-name (tag args)) false)
        (nr-fill-emit obj args)))
      (each scans (lambda ((name node)) unit
        (ow-label obj (ea-name (tag name)) false)
        (va64-append obj (nr-terminator))))
      obj)))
(defun nr-closed ((stage str) (language str) (provider str) (consumer str)
                  (hosted bool) (crc bool) (policy node)) unit
  (require (nc-in language "c cpp") "C: expected C or C++")
  (let* ((pb (node "provider")) (cb (node "consumer")) (code (node ""))
         (p (read-all (nc-source-bounds provider language (node "") (node "") (node "") (share pb))))
         (c (read-all (nc-source-bounds consumer language (node "") (node "") (node "") (share cb)))))
    (when hosted
      (each (read-all "strlen memchr memcmp") (lambda ((key node)) unit
        (let ((symbol (cat "@" (tag key))))
          (require (and (not (found (lookup pb symbol))) (not (found (lookup cb symbol))))
                   "C: hosted function overridden")))))
    (ir-check p) (ir-check c)
    (nr-pass p (nr-summaries p true) true)
    (nr-pass c (nr-imports p c) true)
    (nr-specialize p c cb crc code)
    (let ((providers (nx-providers p c pb policy)))
      (ow-write (nr-module p pb hosted (node "") policy (node "")) (cat stage "/provider.o"))
      (ow-write (nr-module c cb hosted code policy providers) (cat stage "/consumer.o")))))
(defun nr-closed-options () unit
  (let ((flags (node "")) (policy (opt-policy)) (i (iv-num 5)))
    (while (< (pos i) (argc))
      (let ((flag (cf-option i)))
        (if (or (= flag "--opt-in") (= flag "--disable-rule"))
          (let ((rule (cf-option i)))
            (require (nx-known rule) "E_USAGE: unknown closed-link rule")
            (opt-select policy flag rule))
          (progn
            (require (and (nc-in flag "--hosted-libcalls --crc-instructions")
                          (not (found (lookup flags flag)))) "C: unexpected closed link option")
            (put flags flag)))))
    (nr-closed (arg 1) (arg 2) (arg 3) (arg 4) (found (lookup flags "--hosted-libcalls"))
               (found (lookup flags "--crc-instructions")) policy)))
