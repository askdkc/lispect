; Generate an image-specific bootstrap driver. Leave the generic compiler,
; its verifier, and the ordinary Lispect executable ABI untouched.
(defun splice-at ((s str) (match str) (insert str)) str
  (let ((i (anchor s match)))
    (cat (slice s 0 i) (cat insert (slice s (+ i (bytes match)) (bytes s))))))
(defun anchor ((s str) (part str)) i64
  (let ((p (node "0")) (n (bytes part)))
    (while (and (<= (+ (integer (tag p)) n) (bytes s))
                (let ((i (integer (tag p))))
                  (or (/= (byte-at s i) (byte-at part 0)) (/= (slice s i (+ i n)) part))))
      (set-tag! p (decimal (+ (integer (tag p)) 1))))
    (when (> (+ (integer (tag p)) n) (bytes s)) (error (cat "missing bootstrap anchor: " part)))
    (integer (tag p))))
; Keep the generic emitter intact. In the CL image, install the ARM64
; branch and immediate fixups at the same instruction selection sites.
(defun sb-image-arm64 ((src str)) str
  (let* ((a (splice-at src "(+ op (shl (logand (- target pc) 524287) 5))"
                           "(s64-branch op pc target true)"))
         (b (splice-at a "(+ 2483027968 (logand (- step (arm-pc f)) 67108863))"
                         "(s64-branch 2483027968 (arm-pc f) step false)"))
         (c (splice-at b "(+ 335544320 (pos (at (lookup funcs \"entry\") 0)))"
                         "(s64-branch 335544320 0 (pos (at (lookup funcs \"entry\") 0)) false)"))
         (d (splice-at c "(+ 2483027968 (logand delta 67108863))"
                         "(s64-branch 2483027968 0 delta false)"))
         (e (splice-at d "(+ 335544320 (- (arm-pc f) pc))"
                         "(s64-branch 335544320 pc (arm-pc f) false)"))
         (g (splice-at e "(+ 335544320 (logand (- pc (arm-pc f)) 67108863))"
                         "(s64-branch 335544320 (arm-pc f) pc false)"))
         (h (splice-at g "(+ 3531603968 (shl (logand v 65535) 5) rd)"
                         "(s64-move-wide (+ 3531603968 rd) (logand v 65535))")))
    (splice-at h "(+ 4068474880 (shl i 21) (shl h 5) rd)"
                 "(s64-move-wide (+ 4068474880 (shl i 21) rd) h)")))
; The private Common Lisp image represents shared symbols, pairs and
; environments by copyable handles. Lower implicit transfers like (share v)
; at binding, graph and fold boundaries. Explicit move! still consumes a
; handle. Keep all access checks and the normal Lispect frontend intact.
(defun sb-image-handles ((compiler str)) str
  (let* ((decl "(defun oc-take ((f node) (v node)) unit")
         (src (splice-at compiler decl
                (cat "(defun sb-copy-handle ((f node) (v node)) node
                       (oc-live f v) (oc-access f v false)
                       (two (tag v) (at v 0) (oc-origin v)))\n" decl)))
         (binding (splice-at src "(progn (oc-take f v) (add (two"
                            "(progn (oc-take f (sb-copy-handle f v)) (add (two"))
         (seed (splice-at binding "(oc-take f init)" "(oc-take f (sb-copy-handle f init))"))
         (step (splice-at seed "(oc-take f step)" "(oc-take f (sb-copy-handle f step))")))
    (splice-at step "(oc-take f (at args (- (size args) 1)))"
                    "(oc-take f (sb-copy-handle f (at args (- (size args) 1))))")))
(defun emit-driver ((timer bool)) unit
  (let* ((inputs (read-file "compiler/lispect.lisp"))
         (capacity 16777216)
         (compiler (splice-at (slice inputs 0 (- (bytes inputs) 7))
                      "(require (<= words 1048576) \"ARM64 code exceeds 4 MiB\")"
                      (cat "(require (<= words " (cat (decimal (/ capacity 4))
                            ") \"ARM64 code exceeds CL image capacity\")"))))
         (names (if timer " p_bench_ns" ""))
         (calls (if timer " (bench-ns bench_ns i64)" ""))
         (checks (if timer " (bench-ns p_bench_ns i64)" ""))
         (src (splice-at compiler "p_console p_location\")"
                    (cat "p_console p_location p_sb_cons p_sb_vector p_sb_gc p_sb_stat p_sb_kind p_sb_link p_sb_run p_sb_string p_sb_bits p_sb_packed p_sb_lane_get p_sb_lane_set p_sb_parts p_sb_big sb_enter_args sb_leave_args p_sb_cell p_sb_symbol p_sb_symbol_name p_sb_measure p_sb_clock p_sb_divide p_sb_attempt p_sb_advance p_sb_follow p_sb_frame p_sb_site" (cat names "\")"))))
         (a (splice-at src "(diagnostic-at location unit str i64 bool)"
            (cat "(diagnostic-at location unit str i64 bool)
             (sb-cons-raw sb_cons node node node) (sb-vector-raw sb_vector node node)
             (sb-cell-raw sb_cell node node) (sb-symbol-raw sb_symbol node node node)
             (sb-symbol-name-raw sb_symbol_name node node) (sb-measure-raw sb_measure i64 node bool) (sb-clock-raw sb_clock i64 i64) (sb-divide-raw sb_divide node str str)
             (sb-attempt-raw sb_attempt i64)
             (sb-frame-raw sb_frame node node str bool) (sb-site-raw sb_site i64 node node)
             (sb-advance-raw sb_advance i64 i64) (sb-follow-raw sb_follow i64 i64)
             (sb-gc-raw sb_gc unit bool) (sb-stat-raw sb_stat i64 i64) (sb-kind-raw sb_kind i64 node)
             (sb-string-raw sb_string node str) (sb-bits-raw sb_bits node node)
             (sb-packed-raw sb_packed node i64 i64 i64 i64)
             (sb-lane-get-raw sb_lane_get i64 node i64)
             (sb-lane-set-raw sb_lane_set unit node i64 i64)
             (sb-parts-raw sb_parts node i64 node node) (sb-big-raw sb_big node node node)
             (sb-link-raw sb_link node str) (sb-run-raw sb_run node node (fn (i64 node) node) node)" calls)))
         (b (splice-at a "(diagnostic-at p_location unit str i64 bool)"
            (cat "(diagnostic-at p_location unit str i64 bool)
             (sb-cons-raw p_sb_cons node node node) (sb-vector-raw p_sb_vector node node)
             (sb-cell-raw p_sb_cell node node) (sb-symbol-raw p_sb_symbol node node node)
             (sb-symbol-name-raw p_sb_symbol_name node node) (sb-measure-raw p_sb_measure i64 node bool) (sb-clock-raw p_sb_clock i64 i64) (sb-divide-raw p_sb_divide node str str)
             (sb-attempt-raw p_sb_attempt i64)
             (sb-frame-raw p_sb_frame node node str bool) (sb-site-raw p_sb_site i64 node node)
             (sb-advance-raw p_sb_advance i64 i64) (sb-follow-raw p_sb_follow i64 i64)
             (sb-gc-raw p_sb_gc unit bool) (sb-stat-raw p_sb_stat i64 i64) (sb-kind-raw p_sb_kind i64 node)
             (sb-string-raw p_sb_string node str) (sb-bits-raw p_sb_bits node node)
             (sb-packed-raw p_sb_packed node i64 i64 i64 i64)
             (sb-lane-get-raw p_sb_lane_get i64 node i64)
             (sb-lane-set-raw p_sb_lane_set unit node i64 i64)
             (sb-parts-raw p_sb_parts node i64 node node) (sb-big-raw p_sb_big node node node)
             (sb-link-raw p_sb_link node str) (sb-run-raw p_sb_run node node (fn (i64 node) node) node)" checks)))
         (boot (splice-at (read-file "bootstrap/native.lisp") "(calloc 2)"
                      "(pipe 1 int) (write 3) (mmap 6) (munmap 2 int) (mprotect 3 int) (cacheflush 2 ptr \\\"sys_icache_invalidate\\\") (calloc 2)"))
         (c (splice-at boot "(src (rt-source))" "(src (sb-runtime (rt-source)))"))
         (d (splice-at c "(calloc 2)" "(clock_gettime_nsec_np 1) (calloc 2)"))
         (shell (splice-at d ".space 4194304" (cat ".space " (decimal capacity)))))
    (unless (= (slice inputs (- (bytes inputs) 7) (bytes inputs)) "(main)\n") (error "unexpected compiler trailer"))
    (let* ((start (anchor b "(defun arm-args ")) (end (anchor b "(defun arm-call "))
           (tail (splice-at (slice b end (bytes b))
                    "(arm-imm f 9 n) (arm-word f 2334745599)))) ; add sp,sp,x9"
                    "(arm-imm f 0 n) (sb-service f \"sb_leave_args\"))))")))
      (print (slice b 0 start)) (print (read-file "compiler/sbcl/arm-args.lisp")) (print tail))
    (print (cat "(defun sb-image-capacity () i64 " (cat (decimal capacity) ")")))
    (print (read-file "compiler/sbcl/link-runtime.lisp"))
    (print (if timer (splice-at shell "(put cmd \"runtime/image.lisp\") cmd))"
                     "(put cmd \"runtime/image.lisp\") (put cmd \"bench/sbcl/clock.lisp\") cmd))") shell))))
; The standalone dialects keep portable node constructors. Only the
; live Common Lisp image uses the private GC and tagged services.
(defun emit-image () unit
  (let* ((src (read-file "compiler/lispect.lisp")) (end (- (bytes src) 7))
         (runtime (read-file "compiler/dialect-runtime.lisp"))
         (common (read-file "compiler/dialect-common.lisp"))
         (rest (slice common (anchor common "(defun dl-random-state ") (bytes common))))
    (unless (= (slice src end (bytes src)) "(main)\n") (error "unexpected compiler trailer"))
    ; Keep only the REPL serialization and string helpers used by the
    ; compiler and dialects. The interactive REPL would overflow the 4 MiB image.
    (print (sb-image-arm64 (slice src 0 (anchor src "(defun repl-flag "))))
    (print (slice src (anchor src "(defun repl-trim ") (anchor src "(defun repl-commands ")))
    (print (slice src (anchor src "(defun repl-contains ") (anchor src "(defun repl-redraw ")))
    (print (slice src (anchor src "; END REPL") (anchor src "; END DIALECTS")))
    (print (slice runtime 0 (anchor runtime "(defun dl-pair ")))
    (print "(defun dl-pair ((x node) (y node)) node (sb-cons-raw x y))")
    (print (slice runtime (anchor runtime "(defun dl-part ") (bytes runtime)))
    (print (slice common 0 (anchor common "(defun dl-vector ")))
    (print "(defun dl-vector ((args node)) node (sb-vector-raw args))")
    (let* ((part (slice common (anchor common "(defun dl-make-vector ") (anchor common "(defun dl-random-state ")))
           (start (anchor part "(defun dl-divmod "))
           (end (anchor part "(defun dl-gcd-int "))
           (division (slice part start end))
           (slow (anchor division "(else\n      (let* ((start (- (bytes v) 1))"))
           (numeric (cat (cat (slice part 0 (+ start slow)) "(else (sb-divide-raw a b)))))\n") (slice part end (bytes part)))))
      (print (splice-at numeric "(dl-append (dl-append (node \"ratio\") top) bottom)"
                                "(sb-parts-raw 21 top bottom)")))
    ; The PRNG updates two mutable decimal counters. They are internal
    ; Lispect cells and must never be converted to CL immediate values.
    (print (splice-at rest "(dl-pair (node (decimal" "(two \"random-state\" (node (decimal"))
    (let* ((src (read-file "compiler/dialect-numbers.lisp"))
           (nums (splice-at src "(dl-append (dl-append (node \"complex\") (dl-to-float a kind)) (dl-to-float b kind))"
                             "(sb-parts-raw 33 (dl-to-float a kind) (dl-to-float b kind))")))
      (print (splice-at nums "(dl-append (dl-append (node \"complex\") a) b)" "(sb-parts-raw 33 a b)")))
    (fold (i 1 (argc)) (n 0)
      (let ((file (arg i)) (body (read-file (arg i))))
        (print (if (and (>= (bytes file) 13) (= (slice file (- (bytes file) 13) (bytes file)) "cl-state.lisp"))
                 (splice-at (splice-at body "(ci-frame env key true)" "(sb-frame-raw env key true)")
                   "(ci-frame env key false)" "(sb-frame-raw env key false)") body))) 0)
    (assert true)))
(if (and (> (argc) 0) (= (arg 0) "--image")) (emit-image)
  (emit-driver (and (> (argc) 0) (= (arg 0) "--timer"))))
