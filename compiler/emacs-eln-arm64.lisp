; Darwin arm64 lowering for the expression language produced by en-unit.
; Only the internal statements are tokenized. Relocations, metadata and
; the public function names are taken from the checked unit directly.
(defun ma-word-byte ((c i64)) bool
  (or (= c 95) (and (>= c 65) (<= c 90))
      (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57))))
(defun ma-word-end ((s str) (i i64)) i64
  (if (ma-word-byte (peek s i)) (ma-word-end s (+ i 1)) i))
(defun ma-lex ((s str)) node
  (let ((p (iv-num 0)) (cursor (iv-num 0)))
    (while (< (pos cursor) (bytes s))
      (let* ((i (pos cursor)) (c (byte-at s i)) (b (peek s (+ i 1))))
        (cond
          ((<= c 32) (move cursor (+ i 1)))
          ((ma-word-byte c)
           (let ((end (ma-word-end s (+ i 1))))
             (put p (slice s i end)) (move cursor end)))
          ((or (and (= b 61) (or (= c 61) (= c 60) (= c 62) (= c 33)))
               (and (= c b) (or (= c 38) (= c 124) (= c 43) (= c 45) (= c 60) (= c 62))))
           (put p (slice s i (+ i 2))) (move cursor (+ i 2)))
          (else (put p (slice s i (+ i 1))) (move cursor (+ i 1))))))
    p))
(defun ma-look ((p node) (k i64)) str
  (let ((i (+ (pos p) k))) (if (< i (size p)) (get p i) "")))
(defun ma-at ((p node)) str (ma-look p 0))
(defun ma-take ((p node)) str
  (let ((s (ma-at p)))
    (require (/= s "") "ELN: truncated native operation")
    (mo-step p 1) s))
(defun ma-eat ((p node) (s str)) bool
  (if (= (ma-at p) s) (progn (mo-step p 1) true) false))
(defun ma-expect ((p node) (want str)) unit
  (unless (ma-eat p want)
    (error (cat4 "ELN: expected " want " near " (cat3 (ma-at p) " " (ma-look p 1))))))
(defun ma-skip ((p node) (left str) (right str)) unit
  (let ((depth (iv-num 1)))
    (while (> (pos depth) 0)
      (let ((s (ma-take p)))
        (when (= s left) (mo-step depth 1))
        (when (= s right) (mo-step depth -1))))))
(defun ma-prec ((op str)) i64
  (cond ((= op "=") 1) ((= op "?") 2) ((= op "||") 3) ((= op "&&") 4)
        ((= op "|") 5) ((= op "^") 6) ((= op "&") 7)
        ((or (= op "==") (= op "!=")) 8)
        ((or (= op "<") (= op ">") (= op "<=") (= op ">=")) 9)
        ((or (= op "<<") (= op ">>")) 10)
        ((or (= op "+") (= op "-")) 11)
        ((or (= op "*") (= op "/") (= op "%")) 12)
        (else 0)))
(defun ma-args ((p node) (name str) (end str)) node
  (let ((xs (one "call" (node name))))
    (unless (ma-eat p end)
      (push! xs (ma-expr p 1))
      (while (ma-eat p ",") (push! xs (ma-expr p 1)))
      (ma-expect p end))
    xs))
(defun ma-primary ((p node)) node
  (let ((s (ma-take p)))
    (cond
      ((= s "(")
       (cond ((or (= (ma-at p) "V") (= (ma-at p) "I"))
              (let ((ty (ma-take p)))
                (cond ((ma-eat p "[")
                       (let ((count (if (= (ma-at p) "]") -1 (ma-number (node (ma-take p))))))
                         (ma-expect p "]") (ma-expect p ")") (ma-expect p "{")
                         (let ((vector (ma-args p "vector" "}")))
                           (when (>= count 0)
                             (require (and (< count 65536) (<= (size vector) (+ count 1))) "ELN: vector count")
                             (while (< (size vector) (+ count 1)) (put vector "0")))
                           vector)))
                      (else (ma-eat p "*") (ma-expect p ")") (ma-primary p)))))
             (else (let ((x (ma-expr p 1))) (ma-expect p ")") x))))
      ((or (= s "-") (= s "+") (= s "!") (= s "~") (= s "++") (= s "&"))
       (one (cat "unary" s) (ma-primary p)))
      ((ma-eat p "[")
       (let ((index (ma-expr p 1))) (ma-expect p "]") (two "index" (node s) index)))
      ((ma-eat p "(")
       (if (= s "R")
         (let ((slot (ma-take p)))
           (ma-expect p ",") (ma-skip p "(" ")") (ma-expect p "(")
           (ma-args p (cat "R:" slot) ")"))
         (ma-args p s ")")))
      ((and (> (bytes s) 1) (= (peek s (- (bytes s) 1)) 76)
            (integer? (slice s 0 (- (bytes s) 1)))) (node (slice s 0 (- (bytes s) 1))))
      (else (node s)))))
(defun ma-expr ((p node) (level i64)) node
  (let ((lhs (one "" (ma-primary p))))
    (while (>= (ma-prec (ma-at p)) level)
      (let ((op (ma-take p)) (x (at lhs 0)))
        (cond
          ((= op "?")
           (let ((yes (ma-expr p 1)))
             (ma-expect p ":")
             (let ((no (ma-expr p 2)))
               (set-at! lhs 0 (cond ((= (tag x) "0") no) ((= (tag x) "1") yes)
                                    (else (add (two "?" x yes) no)))))))
          (else
            (let* ((rhs (ma-expr p (+ (ma-prec op) (if (= op "=") 0 1))))
                   (flat (and (= (tag x) op) (or (= op "&&") (= op "||")))))
              (if flat (push! x rhs) (set-at! lhs 0 (two op x rhs))))))))
    (at lhs 0)))
; Function state: module, lexical frame, word cursor, maximum words,
; pending break targets, continue PC, name prefix. All Lisp values that
; can survive a call reside in stack slots visible to the collector.
(defun ma-frame ((m node) (name str)) node
  (let ((f (two "function" m (node ""))))
    (put f "0") (put f "0") (put f "") (put f "-1") (put f (cat name ":")) f))
(defun ma-reserve ((f node) (n i64)) i64
  (let* ((top (at f 2)) (peak (at f 3)) (base (pos top)))
    (require (and (>= n 0) (<= (+ n base) 131072)) "ELN: excessive native frame")
    (mo-step top n)
    (when (> (pos top) (pos peak)) (move peak (pos top)))
    base))
(defun ma-local ((f node) (name str) (kind str) (length i64)) i64
  (let ((off (ma-reserve f length)))
    (push! (at f 1) (add (two name (node kind) (iv-num off)) (iv-num length))) off))
(defun ma-mov ((m node) (dst i64) (src i64)) unit
  (unless (= dst src) (arm-word m (+ 2852127712 (shl src 16) dst))))
(defun ma-mem ((m node) (read bool) (reg i64) (base i64) (slot i64)) unit
  (require (and (>= slot 0) (< slot 1048576)) "ELN: bad word offset")
  (let ((opcode (if read 4181721088 4177526784)))
    (if (< slot 4096)
      (arm-word m (+ opcode (shl slot 10) (shl base 5) reg))
      (progn (arm-add m 15 base (* slot 8)) (arm-word m (+ opcode (* 15 32) reg))))))
(defun ma-get ((m node) (reg i64) (slot i64)) unit (ma-mem m true reg 31 slot))
(defun ma-set ((m node) (reg i64) (slot i64)) unit (ma-mem m false reg 31 slot))
(defun ma-branch ((m node) (pc i64) (dest i64)) unit
  (let ((delta (- dest pc)))
    (require (and (>= delta -33554432) (< delta 33554432)) "ELN: branch range")
    (arm-patch m pc (+ 335544320 (logand delta 67108863)))))
(defun ma-to ((m node) (dest i64)) unit
  (let ((pc (arm-pc m))) (arm-word m 0) (ma-branch m pc dest)))
(defun ma-skip-if ((m node) (zero bool)) i64
  ; Skip a following long branch when the test succeeds.
  (arm-word m (if zero 3019898944 3036676160))
  (let ((pc (arm-pc m))) (arm-word m 0) pc))
(defun ma-past ((m node) (pc i64)) unit (ma-branch m pc (arm-pc m)))
(defun ma-prologue ((m node)) i64
  (arm-word m 2847898621) ; stp fp,lr,[sp,#-16]!
  (arm-word m 2432697341)
  (arm-word m 2847888371) ; save x19,x20
  (let ((pc (arm-pc m)))
    (arm-word m 0) (arm-word m 0)
    (mo-address m "freloc_link_table" 19 0)
    (ma-mem m true 19 19 0)
    (mo-address m "d_reloc" 20 0)
    pc))
(defun ma-allocate ((m node) (pc i64) (words i64)) unit
  (let* ((n (mo-align (* words 8) 16)) (hi (shr n 12)) (lo (logand n 4095)))
    (if (< n 16384)
      (progn (arm-patch m pc (+ 3510633471 (shl hi 10)))
             (arm-patch m (+ pc 1) (+ 3506439167 (shl lo 10))))
      (progn
        ; Touch every guard page in a large initializer frame.
        (ma-branch m pc (arm-pc m))
        (arm-patch m (+ pc 1) (+ 3506439167 (shl lo 10)))
        (arm-imm m 10 (shr n 14))
        (arm-word m (+ 3510633471 (shl 4 10)))
        (arm-word m 4177527807)
        (arm-word m 4043310410)
        (arm-word m 1426063265)
        (arm-word m (+ 3510633471 (shl (logand hi 3) 10)))
        (ma-to m (+ pc 1))))))
(defun ma-return ((m node)) unit
  (arm-word m 2843694003) ; ldp x19,x20,[fp,#-16]
  (arm-word m 2432697279) (arm-word m 2831252477) (arm-word m 3596551104))
(defun ma-import-call ((m node) (idx i64)) unit
  (let ((cut (pos (at m 6))))
    (require (and (>= idx 0) (< idx 1501)) "ELN: invalid primitive index")
    (ma-mem m true 9 19 (if (and (> cut 0) (>= idx cut)) (+ idx 6) idx))
    (arm-word m 3594453280)))
(defun ma-external ((m node) (name str)) unit
  (mo-address m (mo-import m name) 9 0)
  (ma-mem m true 9 9 0)
  (arm-word m 3594453280))
(defun ma-number ((x node)) i64
  (require (integer? (tag x)) (cat "ELN: expected number " (tag x))) (pos x))
(defun ma-local-slot ((var node) (idx i64)) i64
  (require (and (>= idx 0) (< idx (pos (at var 2)))) (cat "ELN: bad local index " (tag var)))
  (+ (pos (at var 1)) idx))
(defun ma-index ((f node) (x node) (read bool) (address bool)) unit
  (let* ((m (at f 0)) (name (get x 0)) (idx (at x 1))
         (var (lookup (at f 1) name)))
    (cond
      ((= name "d_reloc")
       (let ((i (ma-number idx)))
         (require (and (>= i 0) (< i (+ (pos (at m 8)) (pos (at m 9))))) "ELN: relocation index")
         (ma-mem m read 0 20 i)))
      ((= name "dynamic_slot")
       (let ((i (ma-number idx)))
         (require (and (>= i 0) (< i (pos (at m 10)))) "ELN: dynamic index")
         (mo-address m name 9 i)
         (arm-word m (+ (if read 960495616 956301312) (* 9 32)))))
      ((and (found var) (= (get var 0) "array"))
       (let ((slot (ma-local-slot var (ma-number idx))))
         (if address (arm-add m 0 31 (* slot 8)) (ma-mem m read 0 31 slot))))
      ((and (found var) (= (get var 0) "ptr"))
       (if (integer? (tag idx))
         (progn (ma-get m 10 (ma-local-slot var 0))
                (if address (arm-add m 0 10 (* (pos idx) 8)) (ma-mem m read 0 10 (pos idx))))
         (progn
           (require (and read (not address) (= name "ctx")) "ELN: dynamic context store")
           (ma-value f idx)
           (ma-get m 10 (ma-local-slot var 0))
           (arm-word m 4167072064)))) ; ldr x0,[x10,x0,lsl #3]
      (else (error (cat "ELN: unknown array " name))))))
(defun ma-store ((f node) (x node)) unit
  (if (= (tag x) "index") (ma-index f x false false)
    (let ((v (lookup (at f 1) (tag x))))
      (require (found v) (cat "ELN: unknown destination " (tag x)))
      (ma-set (at f 0) 0 (ma-local-slot v 0)))))
(defun ma-cond ((op str)) i64
  (cond ((= op "==") 0) ((= op "!=") 1) ((= op ">=") 10)
        ((= op "<") 11) ((= op ">") 12) ((= op "<=") 13)
        (else (error (cat "ELN: bad comparison " op)) 0)))
(defun ma-bool ((m node) (condcode i64)) unit
  (arm-word m (+ 2594113504 (shl (logxor condcode 1) 12))))
(defun ma-fix ((m node)) unit
  (arm-word m 3548312576) (arm-word m 2994667520))
(defun ma-is ((m node) (mask i64) (tagged i64)) unit
  (arm-imm m 9 mask) (arm-word m 2315845632)
  (arm-word m (+ 4043309087 (shl tagged 10))) (ma-bool m 0))
(defun ma-bin ((m node) (op str)) unit
  ; Left in x9, right in x0, result in x0.
  (cond ((= op "+") (arm-word m 2332033312))
        ((= op "-") (arm-word m 3405775136))
        ((= op "*") (arm-word m 2600500512))
        ((= op "&") (arm-word m 2315256096))
        ((= op "|") (arm-word m 2852127008))
        ((= op "^") (arm-word m 3388997920))
        ((= op "<<") (arm-word m 2596282656))
        ((= op ">>") (arm-word m 2596284704))
        ((= op "/") (arm-word m 2596277536))
        ((= op "%") (arm-word m 2596277546) (arm-word m 2600510784))
        (else (arm-word m 3942646079) (ma-bool m (ma-cond op)))))
(defun ma-logical ((f node) (x node)) unit
  (let ((m (at f 0)) (edges (node "")) (all (= (tag x) "&&")))
    (fold (i 0 (size x)) (k 0)
      (ma-value f (at x i))
      (when (< (+ i 1) (size x)) (push! edges (iv-num (ma-skip-if m (not all))))) 0)
    (each edges (lambda ((slot node)) unit (ma-past m (pos slot))))
    (arm-word m 4043309087) (ma-bool m 1)))
(defun ma-conditional ((f node) (x node)) unit
  (let ((m (at f 0)))
    (ma-value f (at x 0))
    (let ((no (ma-skip-if m false)))
      (ma-value f (at x 1))
      (let ((end (arm-pc m)))
        (arm-word m 0) (ma-past m no)
        (ma-value f (at x 2)) (ma-past m end)))))
(defun ma-pack ((f node) (args node) (first i64)) i64
  (let* ((m (at f 0)) (n (- (size args) first)) (off (ma-reserve f n)))
    (fold (i 0 n) (k 0)
      (ma-value f (at args (+ first i)))
      (ma-set m 0 (+ off i)) 0)
    off))
(defun ma-registers ((f node) (args node) (first i64)) unit
  (let* ((m (at f 0)) (n (- (size args) first)))
    (require (and (<= n 8) (>= n 0)) "ELN: fixed ABI arity")
    (if (= n 1) (ma-value f (at args first))
      (let ((off (ma-pack f args first)))
        (fold (i 0 n) (k 0) (ma-get m i (+ off i)) 0) (progn0)))))
(defun ma-many ((f node) (args node) (first i64) (index i64)) unit
  (let* ((m (at f 0)) (n (- (size args) first)) (off (ma-pack f args first)))
    (arm-imm m 0 n)
    (if (> n 0) (arm-add m 1 31 (* off 8)) (arm-imm m 1 0))
    (ma-import-call m index)))
; Patch all failures to the same zero result. The shortest of the
; conditional branches below (TBNZ) encodes a signed 14-bit distance.
(defun ma-reject-edge ((m node) (edges node) (opcode i64)) unit
  (push! edges (one (decimal (arm-pc m)) (iv-num opcode)))
  (arm-word m 0))
(defun ma-guard-cmp ((m node) (edges node) (cmp i64) (fail-cc i64)) unit
  (arm-word m cmp) (ma-reject-edge m edges (+ 1409286144 fail-cc)))
; Fcurrent_buffer validates the buffer header in dp_buf_base. Use the
; audited Darwin offsets from emacs-defun.lisp only for the port ABI.
; Require the embedded text object, excluding indirect buffers. From
; here through the last LDRB there is no call, allocation or safepoint.
(defun ma-buffer-span ((m node) (edges node)) unit
  (arm-word m 2453669896) ; and x8,x0,#7
  (ma-guard-cmp m edges 4043314463 1) ; tag != 5
  (arm-word m 3506443264) ; sub x0,x0,#5
  (ma-mem m true 8 0 95) ; buffer->text
  (arm-add m 9 0 616)    ; &buffer->own_text
  (ma-guard-cmp m edges 3943235871 1) ; x8 != x9
  ; The coordinates from position-bytes must still be the current
  ; point and accessible end after all calls used to classify syntax.
  (ma-mem m true 9 0 97)  ; pt_byte
  (ma-guard-cmp m edges 3942842687 1) ; x9 != x3
  (ma-mem m true 9 0 101) ; zv_byte
  (ma-guard-cmp m edges 3942908223 1) ; x9 != x4
  (ma-mem m true 9 8 0) ; beg
  (ma-reject-edge m edges 3019898889) ; cbz x9
  (ma-mem m true 5 8 3) (ma-mem m true 6 8 4) (ma-mem m true 7 8 5)
  ; Byte positions are 1-based. Check [point,zv) and the gap against
  ; z_byte and reject overflow of both storage length and end address.
  (ma-guard-cmp m edges 4043310207 11) ; start < 1
  (ma-guard-cmp m edges 3942908031 10) ; start >= end
  (ma-guard-cmp m edges 3943039135 12) ; end > z_byte
  (ma-guard-cmp m edges 4043310271 11) ; gpt_byte < 1
  (ma-guard-cmp m edges 3943039167 12) ; gpt_byte > z_byte
  (ma-guard-cmp m edges 4043309311 11) ; gap_size < 0
  (ma-guard-cmp m edges 2869362888 6)  ; adds x8,x6,x7 (vs)
  (ma-guard-cmp m edges 2869428520 2)  ; adds x8,x9,x8 (cs)
  (arm-word m 3506439465) (arm-word m 2332229929) ; beg + start - 1
  ; Clamp the gap position to [start,end]. x3 and x14 are the two
  ; lengths. A zero-length first part begins on the far side of the gap.
  (arm-word m 3942908095) (arm-word m 2592354469) ; min(gpt_byte,end)
  (arm-word m 3942842559) (arm-word m 2592309413) ; max(split,start)
  (arm-word m 3406102670) ; sub x14,x4,x5
  (arm-word m 3942842531)) ; subs x3,x5,x3

; x1/x2 hold the low/high ASCII syntax masks. Count only zero-to-one
; transitions, preserving the preceding character's class across the gap.
(defun ma-ascii-runs ((f node) (args node)) unit
  (require (= (size args) 5) "ELN: ASCII scan arity")
  (let* ((m (at f 0)) (base (ma-pack f args 1)) (edges (node "")))
    (ma-import-call m 886)
    (fold (i 0 4) (k 0) (ma-get m (+ 1 i) (+ base i)) 0)
    (ma-buffer-span m edges)
    (arm-imm m 0 0) (arm-imm m 10 0) ; count, previous (preserve NZCV)
    (let ((empty (arm-pc m)))
      (arm-word m 0)
      (let ((loop (arm-pc m)))
        (arm-word m 943723819)  ; ldrb w11,[x9],#1
        (ma-reject-edge m edges 926416907) ; tbnz w11,#7 (unibyte high bit)
        (arm-word m 1914306943) ; tst w11,#64
        (arm-word m 2592210988) ; csel x12,x1,x2,eq
        (arm-word m 2597004684) ; lsrv x12,x12,x11
        (arm-word m 301990284)  ; and w12,w12,#1
        (arm-word m 170525069)  ; bic w13,w12,w10
        (arm-word m 2332884992) ; add x0,x0,x13
        (arm-word m 705430506)  ; mov w10,w12
        (arm-word m 4043310179) ; subs x3,x3,#1
        (arm-word m (+ 1409286145 (shl (logand (- loop (arm-pc m)) 524287) 5))) ; b.ne
        (arm-patch m empty (+ 1409286144 (shl (- (arm-pc m) empty) 5))) ; b.eq
        (let ((done (arm-pc m)))
          (arm-word m 0)
          (arm-word m 2332492073) ; add x9,x9,x7
          (ma-mov m 3 14) (arm-imm m 14 0) (ma-to m loop)
          (each edges (lambda ((edge node)) unit
            (let ((delta (- (arm-pc m) (pos edge))))
              (require (and (> delta 0) (< delta 8192)) "ELN: ASCII scan branch")
              (arm-patch m (pos edge) (+ (pos (at edge 0)) (shl delta 5))))))
          (arm-imm m 0 0)
          (arm-patch m done (+ 3019898894 (shl (- (arm-pc m) done) 5)))))))) ; cbz x14
(defun ma-func ((f node) (args node)) unit
  (let* ((m (at f 0)) (fn (get args 0)) (n (- (size args) 1)))
    (cond
      ((= fn "vector") (arm-add m 0 31 (* 8 (ma-pack f args 1))))
      ((= fn "LP_ASCII_RUNS") (ma-ascii-runs f args))
      ((= fn "LP_CONST")
       (let ((index (ma-number (at args 1))))
         (require (and (>= index 0) (< index (pos (at m 7)))) "ELN: constant slot")
         (arm-imm m 0 index) (mo-b m "lp_constant" true)))
      ((= fn "LP_SYMBOL")
       (let ((index (ma-number (at args 1))))
         (require (and (>= index 0) (< index (pos (at m 9)))) "ELN: symbol slot")
         (ma-mem m true 0 20 (+ (pos (at m 8)) index))))
      ((= fn "READ")
       (let ((index (ma-number (at args 1))))
         (require (and (>= index 0) (< index (pos (at m 11)))) "ELN: ephemeral slot")
         (mo-address m "d_reloc_eph" 9 (* index 8))
         (ma-mem m true 0 9 0)
         (ma-import-call m 1019)))
      ((= fn "POLL") (ma-import-call m 13) (ma-import-call m 14))
      ((= fn "__builtin_trap") (arm-word m 3558866944))
      ((= fn "SUBR")
       (require (= n 7) "ELN: registration arity")
       (ma-registers f args 2)
       (ma-mov m 6 5) (ma-mov m 5 4) (arm-imm m 4 0)
       (ma-import-call m (ma-number (at args 1))))
      ((or (= fn "FN") (= fn "MANY"))
       (let ((start (if (= fn "FN") 2 3)))
         (require (= (ma-number (at args (- start 1))) (- (size args) start)) "ELN: many count")
         (ma-many f args start (if (= fn "FN") 954 (ma-number (at args 1))))))
      ((or (= fn "F0") (= fn "F1") (= fn "F2") (= fn "F3"))
       (require (= (- n 1) (- (byte-at fn 1) 48)) "ELN: primitive arity")
       (ma-registers f args 2) (ma-import-call m (ma-number (at args 1))))
      ((begins fn "R:")
       (ma-registers f args 1) (ma-import-call m (integer (slice fn 2 (bytes fn)))))
      ((or (= fn "lp_add") (= fn "lp_sub") (= fn "lp_mul") (= fn "lp_div"))
       (ma-many f args 1 (cond ((= fn "lp_add") 1321) ((= fn "lp_sub") 1320)
                               ((= fn "lp_mul") 1319) (else 1318))))
      (else
        (ma-registers f args 1)
        (cond
          ((= fn "FIX") (ma-fix m))
          ((= fn "INT") (arm-word m 2470640640))
          ((= fn "BOOL")
           (arm-word m 4043309087) (ma-mem m true 9 20 0)
           (arm-word m 2594115872)) ; csel x0,x9,xzr,ne
          ((= fn "TRUTH") (progn0))
          ((= fn "UNBIND") (ma-fix m) (ma-import-call m 4))
          ((= fn "ISCONS") (ma-is m 7 3))
          ((= fn "ISINT") (ma-is m 3 2))
          ((= fn "ISSTR") (ma-is m 7 4))
          ((= fn "ISVEC") (ma-import-call m 1381))
          ((= fn "NARROW")
           (ma-mov m 10 0) (ma-is m 3 2)
           (let ((finish (ma-skip-if m false)))
             (arm-imm m 9 2147483648)
             (arm-word m 2332623168) ; x0 = tagged + 2^31
             (arm-word m 3546348544) ; lsr x0,x0,#32
             (arm-word m 4043309087) (ma-bool m 0)
             (ma-past m finish)))
          ((= fn "lp_cell") (ma-import-call m 1363))
          ((= fn "lp_length") (ma-import-call m 1257))
          ((= fn "lp_aref") (ma-import-call m 1331))
          ((= fn "lp_elt") (ma-import-call m 1226))
          ((= fn "lp_eq") (ma-import-call m 1401))
          ((= fn "lp_inc") (ma-import-call m 1308))
          ((= fn "lp_dec") (ma-import-call m 1307))
          ((= fn "lp_rem") (ma-import-call m 1317))
          ((= fn "lp_mod") (ma-import-call m 1316))
          ((or (= fn "internal_catch") (= fn "internal_condition_case_n")) (ma-external m fn))
          (else (mo-b m fn true)))))))
(defun ma-eval ((f node) (x node)) unit
  (let* ((m (at f 0)) (op (tag x)))
    (cond
      ((= op "call") (ma-func f x))
      ((= op "index") (ma-index f x true false))
      ((= op "=") (ma-value f (at x 1)) (ma-store f (at x 0)))
      ((= op "?") (ma-conditional f x))
      ((or (= op "&&") (= op "||")) (ma-logical f x))
      ((= op "unary&")
       (require (= (get x 0) "index") "ELN: expected indexed address")
       (ma-index f (at x 0) true true))
      ((begins op "unary")
       (ma-value f (at x 0))
       (cond ((= op "unary-") (arm-word m 3405775840))
             ((= op "unary+") (progn0))
             ((= op "unary!") (arm-word m 4043309087) (ma-bool m 0))
             ((= op "unary~") (arm-word m 2854224864))
             ((= op "unary++") (arm-word m 2432697344) (ma-store f (at x 0)))
             (else (error "ELN: invalid unary"))))
      ((= (size x) 2)
       (let ((tmp (ma-reserve f 1)))
         (ma-value f (at x 0)) (ma-set m 0 tmp)
         (ma-value f (at x 1))
         (when (and (= op "+") (= (get x 0) "a")) (arm-word m 3548246016))
         (ma-get m 9 tmp) (ma-bin m op)))
      ((or (= op "NIL") (= op "NULL")) (arm-imm m 0 0))
      ((= op "TRUE") (ma-mem m true 0 20 0))
      ((integer? op) (arm-imm m 0 (integer op)))
      (else
        (let ((var (lookup (at f 1) op)))
          (cond ((not (found var)) (mo-address m op 0 0))
                ((= (get var 0) "array") (arm-add m 0 31 (* 8 (ma-local-slot var 0))))
                ((= (get var 0) "const") (arm-imm m 0 (pos (at var 1))))
                (else (ma-get m 0 (ma-local-slot var 0)))))))))
(defun ma-value ((f node) (x node)) unit
  (let ((off (pos (at f 2))))
    (ma-eval f x)
    ; A generated compound literal stays live until the surrounding call.
    (unless (and (= (tag x) "call") (= (get x 0) "vector"))
      (move (at f 2) off))))
(defun ma-declare-one ((f node) (p node) (constant bool)) unit
  (let* ((pointer (ma-eat p "*")) (name (ma-take p)) (m (at f 0)))
    (cond
      (constant
       (ma-expect p "=")
       (let ((n (ma-number (node (ma-take p)))))
         (push! (at f 1) (two name (node "const") (iv-num n)))))
      ((ma-eat p "[")
       (let ((count (if (= (ma-at p) "]") -1 (ma-number (node (ma-take p))))))
         (ma-expect p "]")
         (if (ma-eat p "=")
           (progn
             (ma-expect p "{")
             (let* ((xs (ma-args p "vector" "}")) (n (- (size xs) 1))
                    (cap (if (< count 0) n count)) (off (ma-local f name "array" cap)))
               (require (and (>= cap n) (> cap 0)) "ELN: array initializer")
               (fold (i 0 n) (k 0)
                 (ma-value f (at xs (+ 1 i))) (ma-set m 0 (+ off i)) 0)
               (fold (i n cap) (k 0) (ma-set m 31 (+ off i)) 0)
               (progn0)))
           (progn (require (> count 0) "ELN: empty array")
                  (ma-local f name "array" count) (progn0)))))
      (else
        (let ((off (ma-local f name (if pointer "ptr" "scalar") 1)))
          (when (ma-eat p "=")
            (ma-value f (ma-expr p 1)) (ma-set m 0 off)))))))
(defun ma-declare ((f node) (p node)) unit
  (let ((constant (ma-eat p "const")) (ty (ma-take p)))
    (require (or (= ty "I") (= ty "V") (= ty "unsigned") (= ty "int")) "ELN: local type")
    (ma-declare-one f p constant)
    (while (ma-eat p ",") (ma-declare-one f p constant))
    (ma-expect p ";")))
(defun ma-body ((f node) (p node)) unit
  (let ((bindings (at f 1)) (top (pos (at f 2))))
    (set-at! f 1 (copy bindings))
    (while (not (ma-eat p "}")) (ma-statement f p))
    (move (at f 2) top) (set-at! f 1 bindings)))
(defun ma-finish-breaks ((f node) (before node)) unit
  (each (at f 4) (lambda ((b node)) unit (ma-past (at f 0) (pos b))))
  (set-at! f 4 before))
(defun ma-switch ((f node) (p node)) unit
  (let ((m (at f 0)) (before (at f 4)))
    (set-at! f 4 (node "switch"))
    (ma-expect p "(") (ma-value f (ma-expr p 1)) (ma-expect p ")") (ma-expect p "{")
    ; Every case generated by en-init-callback and en-multiple ends
    ; with a jump, a break, or a return. x0 is live on unmatched edges.
    (while (ma-eat p "case")
      (let ((n (ma-number (node (ma-take p)))))
        (ma-expect p ":")
        (arm-imm m 9 n) (arm-word m 3943235615) (arm-word m 1409286208)
        (let ((next (arm-pc m)))
          (arm-word m 0) (ma-statement f p) (ma-past m next))))
    (when (ma-eat p "default") (ma-expect p ":") (ma-statement f p))
    (ma-expect p "}")
    (ma-finish-breaks f before)))
(defun ma-loop ((f node) (p node) (kind str)) unit
  (let ((before (at f 4)) (again (at f 5)) (m (at f 0)))
    (set-at! f 4 (node "loop"))
    (unless (= kind "do") (ma-expect p "("))
    (when (and (= kind "for") (not (ma-eat p ";"))) (ma-declare f p))
    (set-at! f 5 (iv-num (arm-pc m)))
    (unless (= kind "do")
      (unless (and (= kind "for") (= (ma-at p) ";"))
        (ma-value f (ma-expr p 1))
        (push! (at f 4) (iv-num (ma-skip-if m false))))
      (when (= kind "for") (ma-expect p ";"))
      (ma-expect p ")"))
    (ma-statement f p)
    (if (= kind "do")
      (progn (ma-expect p "while") (ma-expect p "(") (ma-expect p "0")
             (ma-expect p ")") (ma-expect p ";"))
      (ma-to m (pos (at f 5))))
    (set-at! f 5 again)
    (ma-finish-breaks f before)))
(defun ma-if ((f node) (p node)) unit
  (ma-expect p "(")
  (let ((test (ma-expr p 1)) (m (at f 0)))
    (ma-expect p ")")
    (if (and (= (tag test) "0") (ma-eat p "{"))
      (progn (ma-skip p "{" "}") (when (ma-eat p "else") (ma-statement f p)))
      (progn
        (ma-value f test)
        (let ((no (ma-skip-if m false)))
          (ma-statement f p)
          (if (ma-eat p "else")
            (let ((done (arm-pc m)))
              (arm-word m 0) (ma-past m no)
              (ma-statement f p) (ma-past m done))
            (ma-past m no)))))))
(defun ma-statement ((f node) (p node)) unit
  (let ((m (at f 0)) (op (ma-at p)))
    (cond ((ma-eat p ";") (progn0))
          ((ma-eat p "{") (ma-body f p))
          ((ma-eat p "if") (ma-if f p))
          ((ma-eat p "switch") (ma-switch f p))
          ((ma-eat p "return")
           (unless (= (ma-at p) ";") (ma-value f (ma-expr p 1)))
           (ma-expect p ";") (ma-return m))
          ((or (= op "do") (= op "for") (= op "while")) (ma-loop f p (ma-take p)))
          ((ma-eat p "break")
           (require (found (at f 4)) "ELN: break without loop")
           (push! (at f 4) (iv-num (arm-pc m))) (arm-word m 0) (ma-expect p ";"))
          ((ma-eat p "continue")
           (require (>= (pos (at f 5)) 0) "ELN: continue without loop")
           (ma-to m (pos (at f 5))) (ma-expect p ";"))
          ((ma-eat p "goto")
           (mo-b m (cat (get f 6) (ma-take p)) false) (ma-expect p ";"))
          ((= (ma-look p 1) ":")
           (mo-label m (cat (get f 6) (ma-take p)) false) (ma-expect p ":"))
          ((or (= op "V") (= op "I") (= op "unsigned") (= op "const") (= op "int"))
           (ma-declare f p))
          (else
           (require (/= op "") "ELN: missing closing brace")
           (ma-value f (ma-expr p 1)) (ma-expect p ";")))))
(defun ma-parameter ((f node) (p node) (i i64)) i64
  (let* ((ty (ma-take p)) (pointer (ma-eat p "*")))
    (require (and (or (= ty "I") (= ty "V")) (< i 8)) "ELN: bad parameter")
    (unless (or (= (ma-at p) ",") (= (ma-at p) ")"))
      (ma-local f (ma-take p) (if pointer "ptr" "scalar") 1) (progn0))
    (+ i 1)))
(defun ma-function ((m node) (p node)) unit
  (let ((hidden (ma-eat p "static")) (ty (ma-take p)) (name (ma-take p)))
    (require (or (= ty "V") (= ty "void") (= ty "int")) (cat "ELN: unknown function " name))
    (ma-expect p "(")
    (let ((f (ma-frame m name)) (n (iv-num 0)))
      (unless (or (ma-eat p "void") (= (ma-at p) ")"))
        (move n (ma-parameter f p 0))
        (while (ma-eat p ",") (move n (ma-parameter f p (pos n)))))
      (ma-expect p ")")
      (unless (ma-eat p ";")
        (require (= (pos n) (pos (at f 2))) "ELN: anonymous parameter")
        (mo-label m name (not hidden))
        (let ((pc (ma-prologue m)))
          (fold (i 0 (pos n)) (k 0) (ma-set m i i) 0)
          (ma-expect p "{") (ma-body f p)
          (when (= ty "void") (ma-return m))
          (ma-allocate m pc (pos (at f 3))))))))
(defun ma-functions ((m node) (s str)) unit
  (let ((p (ma-lex s)))
    (while (< (pos p) (size p)) (ma-function m p))))
; Relocation blobs are serialized Lisp reader forms. The loader fills in
; all object addresses. No pointer from the translating process is saved.
(defun ma-blob ((m node) (name str) (s str)) unit
  (mo-data m (cat name "_blob") (cat (mo-q (+ 1 (bytes s))) (mo-cstr s)) 8 true))
(defun ma-pools ((m node) (u node) (abi node)) unit
  (let* ((pool (at u 0)) (n (pos u)) (lambdas (size (at u 4))) (symbols (at u 12))
         (slots (node "")) (reserved (node "")) (flags (+ 1 (pos (at u 14)))))
    (put m (get abi 0)) (put m (tag u)) (put m (decimal (+ 2 lambdas)))
    (put m (decimal (size symbols))) (put m (decimal flags)) (put m (decimal (size pool)))
    (fold (i 0 n) (k 0) (put slots "nil") 0)
    (fold (i 0 lambdas) (k 0) (put reserved "nil") 0)
    (each symbols (lambda ((s node)) unit (put reserved (tag s))))
    (mo-data m "current_thread_reloc" (mo-q 0) 8 true)
    (mo-data m "f_symbols_with_pos_enabled_reloc" (mo-q 0) 8 true)
    (mo-data m "freloc_link_table" (mo-q 0) 8 true)
    (mo-data m "comp_unit" (mo-q 0) 8 true)
    (mo-data m "dynamic_slot" (mo-zeros flags) 8 false)
    (mo-data m "d_reloc" (mo-zeros (* 8 (+ 2 (size reserved)))) 8 true)
    (mo-data m "d_reloc_eph" (mo-zeros (* 8 (+ 1 (size pool)))) 8 true)
    (ma-blob m "freloc_hash" (dialect-literal (tag abi)))
    (ma-blob m "text_optim_qly" "((native-comp-speed . 2) (native-comp-debug . 0) (lispect . t))")
    (ma-blob m "text_data_reloc" (cat4 "[t [" (join slots " ") "] " (cat (join reserved " ") "]")))
    (ma-blob m "text_data_reloc_eph" (cat3 "[" (join pool " ") "]"))
    (ma-blob m "text_data_fdoc" (cat3 "[" (join (at u 3) " ") "]"))))
(defun ma-helpers ((m node)) unit
  (ma-functions m (cat4 "static V lp_constant(V i){
    V pool=d_reloc[1];
    if(!ISVEC(pool)||F1(1257,pool)!=FIX(" (get m 7) ")||i>="
    (cat (get m 7) ")__builtin_trap();
    return F2(1331,pool,FIX(i));
  }")))
  (ma-functions m "static V lp_catch_body(V closure){return FN(1,closure);}"))
(defun ma-editor-helpers ((m node)) unit
  (ma-functions m "
static int lp_positive(V regex,V slash,V star,V question){
  if(!ISSTR(regex)||F1(1257,regex)==FIX(0))return 0;
  I c=INT(F2(1331,regex,FIX(0)));
  if(!((c>=97&&c<=122)||(c>=65&&c<=90)||(c>=48&&c<=57)))return 0;
  return !F3(1262,slash,regex,NIL)&&!F3(1262,star,regex,NIL)&&!F3(1262,question,regex,NIL);
}
static int lp_preloaded(V sym,V unit_file,V needle){
  V fn=F1(1357,sym);
  if(!F1(1372,fn))return 0;
  V unit=F1(1299,fn);
  if(!unit||!F2(1249,F1(1303,fn),F1(1354,sym)))return 0;
  V file=FN(2,unit_file,unit);
  return ISSTR(file)&&F3(1262,needle,file,NIL)!=NIL;
}
static void lp_cache(V sym,V property,I j){
  V g=F2(1212,sym,property);
  if(!F1(1380,g)||F1(1257,g)!=FIX(6))return;
  V m=F2(1331,g,FIX(3)), fn=F1(1357,sym);
  if(!ISCONS(m)||F1(1362,m)||!fn||fn!=F2(1331,g,FIX(5)))return;
  F3(1330,d_reloc[1],FIX(j),fn);
  F3(1330,d_reloc[1],FIX(j+1),g);
  F3(1330,d_reloc[1],FIX(j+2),m);
}
static int lp_current(V sym,V fn,V generic,V methods){
  return fn && fn==F1(1357,sym) && methods==F2(1331,generic,FIX(3));
}"))
(defun ma-eln ((u node) (abi node)) node
  (let ((m (mo-new)))
    (ma-pools m u abi)
    (ma-helpers m)
    (when (found (at u 15))
      (ma-functions m (en-ascii-helper (en-buffer-abi abi))))
    (unless (en-library-mode) (ma-editor-helpers m))
    (each (at u 1) (lambda ((fn node)) unit (ma-functions m (tag fn))))
    (ma-functions m (cat3 "V top_level_run(V unit){" (join (at u 2) "\n") "return TRUE;}"))
    m))
