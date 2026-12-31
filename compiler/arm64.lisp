; Apple AArch64. All instruction selection, branch patching and relocation
; are here. The image writer only packs the resolved little-endian words.
; x19 = root frame, x20 = parameters, x21 = captures, x22 = result address,
; x23 = runtime service vector. x9..x12 and x16 are caller-saved scratch.
(defun arm? ((f node)) bool (> (size f) 3))
(defun arm-unit () node
  (let ((services (read-all "enter leave clear closure requires ensures p_node p_same p_tag p_retag p_size p_at p_push p_set p_cons p_car p_cdr p_endp p_length p_showlist p_bytes p_byte p_slice p_cat p_join p_lower p_decimal p_numeric p_integer p_streq p_div p_rem p_print p_write p_showint p_showbool p_shownode p_showfn p_showunit p_assert p_argc p_arg p_argint p_argor p_read p_gc p_live p_cycles p_root20 p_z3 p_probe p_build p_run p_error p_assemble p_step p_isarm p_process p_console p_location")))
    (each (read-all "p_append p_shared p_exclusive p_unborrow p_mapbytes")
      (lambda ((name node)) unit (push! services name)))
    (two "arm64" services (node ""))))
(defun arm-word ((f node) (w i64)) unit (put (at f 3) (decimal w)))
(defun arm-pc ((f node)) i64 (size (at f 3)))
(defun arm-patch ((f node) (pc i64) (word i64)) unit
  (set-at! (at f 3) pc (node (decimal word))))
(defun arm-imm ((f node) (rd i64) (v i64)) unit
  ; MOVZ, followed by only the nonzero MOVK halfwords.
  (arm-word f (+ 3531603968 (shl (logand v 65535) 5) rd)) ; 0xd2800000
  (fold (i 1 4) (n 0)
    (let ((h (logand (shr v (* i 16)) 65535)))
      (when (/= h 0) (arm-word f (+ 4068474880 (shl i 21) (shl h 5) rd))) 0)) ; 0xf2800000
  (progn0))
(defun arm-add ((f node) (rd i64) (rn i64) (offset i64)) unit
  (require (and (>= offset 0) (< offset 16777216)) "ARM64 slot offset")
  (arm-word f (+ 2432696320 (shl (logand offset 4095) 10) (shl rn 5) rd)) ; 0x91000000
  (when (>= offset 4096)
    (arm-word f (+ 2436890624 (shl (shr offset 12) 10) (shl rd 5) rd)))) ; 0x91400000
(defun arm-base ((s str)) i64
  (cond ((begins s "s[") 19) ((begins s "a[") 20)
        ((begins s "self.o->items[") 21) (else (error "ARM64 invalid operand") 0)))
(defun arm-offset ((s str)) i64
  (* 24 (integer (slice s (if (= (peek s 1) 91) 2 14) (- (bytes s) 1)))))
(defun arm-addr ((f node) (rd i64) (s str)) unit (arm-add f rd (arm-base s) (arm-offset s)))
(defun arm-mem ((f node) (load bool) (reg i64) (s str)) unit
  (let ((op (if load 4181721088 4177526784)) (base (arm-base s)) (off (arm-offset s))) ; 0xf9400000, 0xf9000000
    (if (< off 32768)
      (arm-word f (+ op (shl off 7) (shl base 5) reg))
      (progn (arm-add f 12 base off) (arm-word f (+ op (shl 12 5) reg))))))
(defun arm-copy-to ((f node) (dst i64) (src str)) unit
  (arm-addr f 12 src)
  (arm-word f 2839554441) ; ldp x9,x10,[x12]
  (arm-word f 4181723531) ; ldr x11,[x12,#16]
  (arm-word f (+ 2835359753 (shl dst 5))) ; 0xa9002809
  (arm-word f (+ 4177528843 (shl dst 5)))) ; 0xf900080b
(defun arm-copy ((f node) (dst node) (src node)) unit
  (when (arm? f)
    (if (numeric-type? (get src 0))
      (progn (arm-mem f true 9 (tag src)) (arm-mem f false 9 (tag dst)))
      (progn (arm-addr f 0 (tag dst)) (arm-copy-to f 0 (tag src))))))
(defun arm-service ((f node) (id i64)) unit
  (arm-word f (+ 4181721840 (shl id 10))) ; ldr x16,[x23,#8*id]
  (arm-word f 3594453504)) ; blr x16
(defun arm-begin ((f node) (name str)) unit
  (push! f (node name)) (push! f (node ""))
  (arm-word f 2847702013) ; stp fp,lr,[sp,#-64]!
  (arm-word f 2432697341) ; mov fp,sp
  (arm-word f 2835436531) (arm-word f 2835504117) (arm-word f 4177533943) ; 0xa90153f3, 0xa9025bf5, 0xf9001bf7
  (arm-add f 22 0 0) (arm-add f 20 1 0) (arm-add f 21 2 0) (arm-add f 23 3 0)
  (arm-word f 0) (arm-word f 0) ; slots patched at end
  (arm-service f 0) (arm-add f 19 0 0))
; The final scratch extent is known only after both arms have been lowered.
; Patch each tail transfer with add x20,x19,#lo and add x20,x20,#hi,lsl #12.
(defun arm-tail-patches ((f node) (tail node)) unit
  (when (arm? f)
    (let ((off (* (pos f) 24)))
      (require (< off 16777216) "ARM64 tail argument offset")
      (fold (i 1 (size tail)) (n 0)
        (let ((pc (pos (at tail i))))
          (arm-patch f pc (+ 2432696320 (shl (logand off 4095) 10) (shl 19 5) 20))
          (arm-patch f (+ pc 1) (+ 2436890624 (shl (shr off 12) 10) (shl 20 5) 20)) 0))
      (progn0))))
(defun arm-end ((f node) (v node) (stack bool)) unit
  (let ((count (pos f)))
    (require (<= count 1048576) "ARM64 root frame too large")
    (arm-patch f 9 (+ 3531603968 (shl (logand count 65535) 5))) ; 0xd2800000
    (arm-patch f 10 (+ 4070572032 (shl (shr count 16) 5)))) ; 0xf2a00000
  (if stack
    (let ((bytes (logand (+ (* (pos f) 24) 15) -16)))
      ; Only numeric leaves qualify. No references, allocation or user calls.
      (arm-patch f 9 (+ 3531603977 (shl bytes 5))) ; movz x9,bytes
      (arm-patch f 10 3408487423) ; sub sp,sp,x9
      (arm-patch f 11 2432697331) ; mov x19,sp
      (arm-patch f 12 3573751839) (arm-patch f 13 3573751839) ; nop
      (arm-mem f true 9 (tag v))
      (arm-word f 2835381961) ; stp x9,xzr,[x22]
      (arm-word f 4177529567) ; str xzr,[x22,#16]
      (arm-word f 2432697279)) ; mov sp,fp
    (progn (arm-copy-to f 22 (tag v)) (arm-add f 0 19 0) (arm-service f 1)))
  (arm-word f 4181728247) (arm-word f 2839698421) (arm-word f 2839630835) ; 0xf9401bf7, 0xa9425bf5, 0xa94153f3
  (arm-word f 2831449085) (arm-word f 3596551104) ; 0xa8c47bfd, 0xd65f03c0
  (push! (at (at (at f 0) 6) 1) (one (tag (at f 3)) (two "0" (at f 3) (at f 4)))))
(defun arm-fix ((f node) (name str) (op str)) unit
  (push! (at f 4) (two (decimal (arm-pc f)) (node name) (node op)))
  (arm-word f 0))
; A tool built from several compiler sources can exceed the image even
; though its entry uses only part of them. Both direct calls and closure
; addresses have fixups. Keep the original order when assigning addresses.
(defun arm-reachable ((all node) (labels node)) node
  (let ((todo (one "" (named-lookup labels "entry"))) (cursor (iv-num 0)))
    (set-tag! (at (at todo 0) 0) "live")
    (while (< (pos cursor) (size todo))
      (let ((fn (at (at todo (pos cursor)) 0)))
        (tick cursor)
        (each (at fn 1) (lambda ((fix node)) unit
          (let ((target (named-lookup labels (get fix 0))))
            (unless (= (get target 0) "live")
              (set-tag! (at target 0) "live")
              (push! todo target)))))))
    (fold (i 0 (size all)) (out (node ""))
      (if (= (get (at all i) 0) "live") (add out (at all i)) out))))
(defun arm-link ((unit node)) str
  (let* ((all (at unit 1)) (labels (name-index all)) (text (node ""))
         (total (fold (i 0 (size all)) (n 1) (+ n (size (at (at (at all i) 0) 0)))))
         (funcs (if (> total 1048576) (arm-reachable all labels) (share all)))
         (words (fold (i 0 (size funcs)) (pc 1)
           (let ((fn (at (at funcs i) 0)))
             (move fn pc) (+ pc (size (at fn 0)))))))
    (require (<= words 1048576) "ARM64 code exceeds 4 MiB")
    (put text "// lispect-arm64-v1")
    (put text (decimal (+ 335544320 (pos (at (lookup funcs "entry") 0))))) ; 0x14000000
    (each funcs (lambda ((item node)) unit
      (let* ((fn (at item 0)) (code (at fn 0)))
        (each (at fn 1) (lambda ((fix node)) unit
          (let* ((pc (pos fix)) (target (named-lookup labels (get fix 0)))
                 (delta (- (pos (at target 0)) (+ (pos fn) pc))))
            (if (= (get fix 1) "bl")
              (set-at! code pc (node (decimal (+ 2483027968 (logand delta 67108863))))) ; 0x94000000
              (let ((dist (* 4 (if (< delta 0) (- delta) delta))))
                ; ADR x3, . then add/sub a full section-relative byte displacement.
                (set-at! code pc (node "268435459"))
                (set-at! code (+ pc 1) (node (decimal (+ 3531603977 (shl (logand dist 65535) 5))))) ; 0xd2800009
                (set-at! code (+ pc 2) (node (decimal (+ 4070572041 (shl (shr dist 16) 5))))) ; 0xf2a00009
                (set-at! code (+ pc 3) (node (decimal (if (< delta 0) 3406364771 2332622947))))))))) ; 0xcb090063, 0x8b090063
        (put text (join code "\n")))))
    (join text "\n")))

; CBZ/CBNZ and B. Conditional jumps skip an unrestricted forward B, so a
; large function never silently truncates a 19-bit conditional displacement.
(defun arm-mark ((f node)) i64 (if (arm? f) (arm-pc f) 0))
(defun arm-hole ((f node)) i64
  (let ((pc (arm-mark f))) (when (arm? f) (arm-word f 0)) pc))
(defun arm-test ((f node) (test node) (invert bool)) i64
  (when (arm? f)
    (arm-mem f true 9 (tag test))
    (arm-word f (if invert 3019898953 3036676169))) ; 0xb4000049, 0xb5000049
  (arm-hole f))
(defun arm-here ((f node) (pc i64)) unit
  (when (arm? f) (arm-patch f pc (+ 335544320 (- (arm-pc f) pc))))) ; 0x14000000
(defun arm-back ((f node) (pc i64)) unit
  (when (arm? f) (arm-word f (+ 335544320 (logand (- pc (arm-pc f)) 67108863))))) ; 0x14000000
(defun arm-number ((f node) (ty str) (n i64)) node
  (let ((v (scalar f ty (if (= n -9223372036854775808) "num(INT64_MIN)" (cat3 "num(" (decimal n) ")")))))
    (when (arm? f) (arm-imm f 9 n) (arm-mem f false 9 (tag v))) v))
(defun arm-string ((f node) (s str)) node
  (let ((v (scalar f "str" (module-string (at f 0) s))))
    (when (arm? f)
      (let ((n (+ 1 (/ (bytes s) 4))))
        (arm-addr f 0 (tag v))
        (arm-word f 268435561) ; adr x9, .+12
        (arm-word f 4177528841) ; str x9,[x0,#16]
        (arm-word f (+ 335544321 n)) ; 0x14000001
        (fold (i 0 n) (unused 0)
          (arm-word f (fold (j 0 4) (word 0)
            (let ((c (peek s (+ (* 4 i) j))))
              (if (< c 0) word (+ word (shl c (* j 8))))))) 0)
        (progn0))) v))
; Recheck the lowered tree before letting ARM-END put scalar temporaries
; on the machine stack. Borrowed string arguments remain rooted by
; the caller. None of the admitted operations can allocate or reach GC.
(defun arm-scalar-tree? ((x node)) bool
  (let ((op (head x)))
    (cond ((not (group? x)) (and (/= (tag x) "nil") (/= (tag x) "\"")))
          ((or (= op "let") (= op "let*"))
           (and (= (size x) 3) (group? (at x 1))
                (fold (i 0 (size (at x 1))) (ok true)
                  (let ((b (at (at x 1) i)))
                    (and ok (= (size b) 2) (arm-scalar-tree? (at b 1)))))
                (arm-scalar-tree? (at x 2))))
          ((iv-arity x "fold" 3)
           (and (= (size (at x 1)) 3) (= (size (at x 2)) 2)
                (arm-scalar-tree? (at (at x 1) 1)) (arm-scalar-tree? (at (at x 1) 2))
                (arm-scalar-tree? (at (at x 2) 1)) (arm-scalar-tree? (at x 3))))
          (else (and (or (scalar-op? op) (= op "/") (= op "rem")
                         (= op "bytes") (= op "byte-at") (= op "integer") (= op "integer?"))
                     (fold (i 1 (size x)) (ok true) (and ok (arm-scalar-tree? (at x i)))))))))

(defun arm-scalar-frame? ((f node) (params node) (ret node) (body node) (start i64) (captures node)) bool
  (and (numeric-type? (tag ret)) (= (size captures) 0)
       (= (size (at (at f 0) 4)) 0)
       (fold (i 0 (size params)) (ok true)
         (let ((type (get (at params i) 1)))
           (and ok (or (numeric-type? type) (= type "str")))))
       (fold (i start (size body)) (ok true)
         (and ok (arm-scalar-tree? (at body i))))))
(defun arm-scalar-frame-marked? ((f node)) bool
  (and (> (size f) 5) (= (get f 5) "scalar")))
(defun arm-clear ((f node) (base i64)) unit
  ; No collection can observe scratch words in a checked leaf.
  (when (and (arm? f) (not (arm-scalar-frame-marked? f)))
    (arm-clear-interval f base (if (> (size f) 5) (pos (at f 5)) (pos f)))))
(defun arm-clear-interval ((f node) (base i64) (end i64)) unit
  (when (> end base)
    (if (and (< base 21) (<= (- end base) 2))
      (progn
        (fold (i base end) (n 0)
          (arm-word f (+ 2835349504 (shl (* i 3) 15) (shl 31 10) (shl 19 5) 31))
          (arm-word f (+ 4177526784 (shl (+ (* i 3) 2) 10) (shl 19 5) 31)) 0)
        (progn0))
      (progn (arm-add f 0 19 (* base 24)) (arm-imm f 1 (- end base)) (arm-service f 2)))))
(defun arm-loop ((f node) (i node) (hi node)) i64
  (when (arm? f)
    (arm-mem f true 9 (tag i)) (arm-mem f true 10 (tag hi))
    (arm-word f 3943301439) ; cmp x9,x10
    (arm-word f 1409286219)) ; b.lt .+8
  (arm-hole f))
(defun arm-next ((f node) (i node) (start i64) (end i64)) unit
  (when (arm? f)
    (arm-mem f true 9 (tag i)) (arm-word f 2432697641) (arm-mem f false 9 (tag i)) ; 0x91000529
    (arm-back f start) (arm-here f end)))
(defun arm-guard ((f node) (v node) (pre bool)) unit
  (when (arm? f)
    (arm-mem f true 9 (tag v)) (arm-word f 3036676201) ; cbnz x9, .+12
    (arm-service f (if pre 4 5))))

; Typed i64 and Boolean operations. These instructions need no tag tests.
(defun arm-alu ((op str)) i64
  (cond ((= op "p_add") 2332688681) ((= op "p_sub") 3406430505) ; 0x8b0a0129, 0xcb0a0129
        ((= op "p_mul") 2601155881) ((= op "p_band") 2315911465) ; 0x9b0a7d29, 0x8a0a0129
        ((= op "p_bor") 2852782377) ((= op "p_xor") 3389653289) ; 0xaa0a0129, 0xca0a0129
        ((= op "p_shl") 2596938025) ((= op "p_shr") 2596940073) ; 0x9aca2129, 0x9aca2929
        ((= op "p_not") 3527409961) ; 0xd2400129
        ; Inverse condition code for CSET (CSINC X9,XZR,XZR,cond).
        ((= op "p_eq") 1) ((= op "p_lt") 10) ((= op "p_le") 12)
        ((= op "p_gt") 13) ((= op "p_ge") 11) (else -1)))
 ; Build one slot map per translation unit, not one scan of every
; runtime entry for each primitive. Small JIT units use the linear path.
(defun arm-service-index ((names node)) node
  (name-index (fold (i 0 (size names)) (rows (node ""))
                (add rows (one (get names i) (iv-num i))))))
(defun arm-service-id ((m node) (op str)) i64
  (if (and (> (size m) 11) (> (size (at m 11)) 0))
    (let ((slot (named-lookup (at m 11) op))) (if (found slot) (pos (at slot 0)) -1))
    (let ((names (at (at m 6) 0)))
      (fold (i 0 (size names)) (k -1) (if (= (get names i) op) i k)))))
(defun arm-runtime-op ((f node) (dst node) (op str) (args node)) unit
  (let ((id (arm-service-id (at f 0) op)))
    (require (>= id 0) (cat "ARM64 missing service " op))
    (arm-addr f 0 (tag dst))
    (fold (i 0 (size args)) (n 0) (arm-addr f (+ i 1) (get args i)) 0)
    (arm-service f id)))
; SDIV truncates toward zero. Route a zero denominator to the ordinary
; service so diagnostics and termination match the reference backend.
(defun arm-divide ((f node) (dst node) (op str) (args node)) unit
  (arm-mem f true 10 (get args 1))
  (unless (and (ao-enabled f) (= (get (at (at f 0) 6) 2) "cl-scalar"))
    (let ((skip (arm-hole f)))
      (arm-runtime-op f dst op args)
      (arm-patch f skip (+ 3036676106 (shl (- (arm-pc f) skip) 5)))))
  (arm-mem f true 9 (get args 0))
  (arm-word f 2596932907) ; sdiv x11,x9,x10
  (if (= op "p_rem")
    (progn (arm-word f 2601166185) (arm-mem f false 9 (tag dst))) ; msub x9,x11,x10,x9
    (arm-mem f false 11 (tag dst))))
(defun arm-primitive ((f node) (dst node) (op str) (args node)) unit
  (when (arm? f)
    (let ((ins (arm-alu op)))
      (cond ((>= ins 0)
             (arm-mem f true 9 (get args 0))
             (when (= (size args) 2) (arm-mem f true 10 (get args 1)))
             (if (< ins 16)
               (progn (arm-word f 3943301439) (arm-word f (+ 2594113513 (shl ins 12))))
               (arm-word f ins))
             (arm-mem f false 9 (tag dst)))
            ((or (= op "p_div") (= op "p_rem")) (arm-divide f dst op args))
            (else (arm-runtime-op f dst op args))))))
(defun arm-prim-value ((f node) (ty str) (op str) (args node)) node
  (let ((dst (scalar f ty (cat4 op "(" (join args ",") ")"))))
    (arm-primitive f dst op args) dst))
(defun arm-args ((f node) (vs node)) i64
  ; All originals are still in traced caller slots. Keep SP 16-byte aligned.
  (let ((n (logand (+ (* (size vs) 24) 15) -16)))
    (require (< n 65536) "ARM64 argument vector too large")
    (when (> n 0)
      (arm-imm f 9 n) (arm-word f 3408487423) ; sub sp,sp,x9
      (fold (i 0 (size vs)) (k 0)
        (arm-add f 0 31 (* i 24)) (arm-copy-to f 0 (get vs i)) 0))
    (arm-add f 1 31 0) n))
(defun arm-call ((f node) (dst node) (kind str) (callee str) (args node)) node
  (when (arm? f)
    (let ((n (arm-args f args)))
      (arm-addr f 0 (tag dst))
      (cond ((= kind "closure")
             (arm-imm f 2 (size args))
             (arm-fix f callee "adr") (arm-word f 0) (arm-word f 0) (arm-word f 0)
             (arm-service f 3))
            ((= kind "indirect")
             (arm-addr f 12 callee) (arm-word f 4181722505) ; object
             (arm-word f 4181731618) (arm-word f 4181732656) ; items, code
             (arm-add f 3 23 0) (arm-word f 3594453504)) ; 0xd63f0200
            (else (arm-imm f 2 0) (arm-add f 3 23 0) (arm-fix f callee "bl")))
      (when (> n 0) (arm-imm f 9 n) (arm-word f 2334745599)))) ; add sp,sp,x9
  dst)
