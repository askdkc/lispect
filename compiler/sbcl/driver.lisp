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
(defun sb-register-emitter ((src str)) str
  (let* ((start (anchor src "(defun ao-op ")) (end (anchor src "(defun ao-literal "))
         (text (cat (slice src 0 start) (cat "(defun ao-op ((op str)) i64 (s64-ao-op op))\n" (slice src end (bytes src))))))
    (splice-at text "(+ base d (shl a 5) (shl b 16))" "(s64-reg3 base d a b)")))
(defun sb-image-arm64 ((src str)) str
  (let* ((a (splice-at (sb-register-emitter src) "(+ op (shl (logand (- target pc) 524287) 5))"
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
    (let ((wide (splice-at h "(+ 4068474880 (shl i 21) (shl h 5) rd)"
                  "(s64-move-wide (+ 4068474880 (shl i 21) rd) h)")))
      (splice-at wide "(defun arm-imm ((f node) (rd i64) (v i64)) unit"
        "(defun arm-imm ((f node) (rd i64) (v i64)) unit
           (let ((word (s64-move-mask rd v)))
             (if (< word 0) (s64-arm-wide f rd v) (arm-word f word))))
         (defun s64-arm-wide ((f node) (rd i64) (v i64)) unit"))))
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
; Darwin ARM64 scalar libm calls in SBCL src/code/irrat.lisp. The
; service index is generated from the same list for both sides of the ABI.
(defun sb-libm-names () str
  "sin cos tan atan atan2 acos asin cosh sinh tanh asinh acosh atanh exp log1p pow log")
(defun sb-libm-append ((out node) (line str)) unit (push! out (node line)))
(defun sb-libm-rows () node
  (let ((src (cat (sb-libm-names) " ")) (start (node "0")) (rows (node "")))
    (fold (i 0 (bytes src)) (k 0)
      (when (= (byte-at src i) 32)
        (sb-libm-append rows (slice src (integer (tag start)) i))
        (set-tag! start (decimal (+ i 1)))) 0)
    rows))
(defun sb-libm-call ((name str) (index i64)) str
  (let ((code (node "")))
    (sb-libm-append code (cat "cmp x0,#" (decimal index)))
    (sb-libm-append code "b.ne 3f\nfmov d0,x1")
    (when (or (= name "atan2") (= name "pow")) (sb-libm-append code "fmov d1,x2"))
    (sb-libm-append code (cat "bl _" name))
    (sb-libm-append code "fmov x0,d0\nb 4f\n3:")
    (join code "\n")))
(defun sb-libm-ops ((boot str)) str
  (let ((names (sb-libm-rows)) (code (node "")))
    (fold (i 0 (size names)) (k 0)
      (sb-libm-append code (sb-libm-call (tag (at names i)) i)) 0)
    (sb-libm-append code "brk #1\n4:")
    (splice-at boot "(mapped_size 3"
      (cat "(sb_math 3 \\\"" (cat (join code "\n") "\\\")\n    (mapped_size 3")))))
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
         (src (splice-at (sb-image-handles compiler) "p_console p_location\")"
                    (cat "p_console p_location p_sb_cons p_sb_vector p_sb_gc p_sb_stat p_sb_kind p_sb_link p_sb_run p_sb_string p_sb_bits p_sb_packed p_sb_lane_get p_sb_lane_set p_sb_parts p_sb_big sb_enter_args sb_leave_args p_sb_cell p_sb_env p_sb_symbol p_sb_symbol_name p_sb_measure p_sb_clock p_sb_timezone p_sb_nanosleep p_sb_libm p_sb_host_string p_sb_multiply p_sb_divide p_sb_attempt p_sb_watch p_sb_sanctify p_sb_has p_sb_name_hash p_sb_advance p_sb_follow p_sb_read_table p_sb_fasl_digest p_sb_file_date p_sb_upper p_sb_binding p_sb_lookup p_sb_frame p_sb_operator_frame p_sb_site p_sb_identity p_sb_worker p_sb_octets p_sb_octet_hex p_sb_directory p_sb_logbit p_sb_run_i64 p_sb_sum_i64 p_sb_map_sum" (cat names "\")"))))
         (a (splice-at src "(diagnostic-at location unit str i64 bool)"
            (cat "(diagnostic-at location unit str i64 bool)
             (sb-cons-raw sb_cons node node node) (sb-vector-raw sb_vector node node)
             (sb-cell-raw sb_cell node node) (sb-env-raw sb_env node node str node) (sb-symbol-raw sb_symbol node node node)
             (sb-symbol-name-raw sb_symbol_name node node) (sb-measure-raw sb_measure i64 node bool) (sb-clock-raw sb_clock i64 i64) (sb-timezone-raw sb_timezone i64 i64) (sb-nanosleep-raw sb_nanosleep i64 i64 i64) (sb-libm-raw sb_libm i64 i64 i64 i64) (sb-host-string-raw sb_host_string str i64 str) (sb-multiply-raw sb_multiply node str str) (sb-divide-raw sb_divide node str str)
             (sb-attempt-raw sb_attempt i64) (sb-has-raw sb_has bool str str) (sb-name-hash-raw sb_name_hash i64 str)
             (sb-read-table-raw sb_read_table bool str node node) (sb-directory-raw sb_directory bool str node node) (sb-logbit-raw sb_logbit bool node i64) (sb-fasl-digest-raw sb_fasl_digest str node i64)
             (sb-file-date-raw sb_file_date str str)
             (sb-upper-raw sb_upper str str) (sb-binding-raw sb_binding node node str) (sb-lookup-raw sb_lookup node node str bool)
             (sb-frame-raw sb_frame node node str bool) (sb-operator-frame-raw sb_operator_frame node node str bool) (sb-site-raw sb_site i64 node node)
             (sb-advance-raw sb_advance i64 i64) (sb-follow-raw sb_follow i64 i64) (sb-identity-raw sb_identity i64 node) (sb-worker-raw sb_worker i64 i64)
             (sb-octets-raw sb_octets bool node node node i64 i64 i64 bool) (sb-octet-hex-raw sb_octet_hex str node) (sb-watch-raw sb_watch unit node) (sb-sanctify-raw sb_sanctify bool node)
             (sb-gc-raw sb_gc unit bool) (sb-stat-raw sb_stat i64 i64) (sb-kind-raw sb_kind i64 node)
             (sb-string-raw sb_string node str) (sb-bits-raw sb_bits node node)
             (sb-packed-raw sb_packed node i64 i64 i64 i64)
             (sb-lane-get-raw sb_lane_get i64 node i64)
             (sb-lane-set-raw sb_lane_set unit node i64 i64)
             (sb-parts-raw sb_parts node i64 node node) (sb-big-raw sb_big node node node)
             (sb-map-sum-raw sb_map_sum i64 node node i64 i64) (sb-sum-i64-raw sb_sum_i64 i64 node i64 i64) (sb-run-i64-raw sb_run_i64 i64 node i64) (sb-link-raw sb_link node str) (sb-run-raw sb_run node node (fn (i64 node) node) node)" calls)))
         (b (splice-at a "(diagnostic-at p_location unit str i64 bool)"
            (cat "(diagnostic-at p_location unit str i64 bool)
             (sb-cons-raw p_sb_cons node node node) (sb-vector-raw p_sb_vector node node)
             (sb-cell-raw p_sb_cell node node) (sb-env-raw p_sb_env node node str node) (sb-symbol-raw p_sb_symbol node node node)
             (sb-symbol-name-raw p_sb_symbol_name node node) (sb-measure-raw p_sb_measure i64 node bool) (sb-clock-raw p_sb_clock i64 i64) (sb-timezone-raw p_sb_timezone i64 i64) (sb-nanosleep-raw p_sb_nanosleep i64 i64 i64) (sb-libm-raw p_sb_libm i64 i64 i64 i64) (sb-host-string-raw p_sb_host_string str i64 str) (sb-multiply-raw p_sb_multiply node str str) (sb-divide-raw p_sb_divide node str str)
             (sb-attempt-raw p_sb_attempt i64) (sb-has-raw p_sb_has bool str str) (sb-name-hash-raw p_sb_name_hash i64 str)
             (sb-read-table-raw p_sb_read_table bool str node node) (sb-directory-raw p_sb_directory bool str node node) (sb-logbit-raw p_sb_logbit bool node i64) (sb-fasl-digest-raw p_sb_fasl_digest str node i64)
             (sb-file-date-raw p_sb_file_date str str)
             (sb-upper-raw p_sb_upper str str) (sb-binding-raw p_sb_binding node node str) (sb-lookup-raw p_sb_lookup node node str bool)
             (sb-frame-raw p_sb_frame node node str bool) (sb-operator-frame-raw p_sb_operator_frame node node str bool) (sb-site-raw p_sb_site i64 node node)
             (sb-advance-raw p_sb_advance i64 i64) (sb-follow-raw p_sb_follow i64 i64) (sb-identity-raw p_sb_identity i64 node) (sb-worker-raw p_sb_worker i64 i64)
             (sb-octets-raw p_sb_octets bool node node node i64 i64 i64 bool) (sb-octet-hex-raw p_sb_octet_hex str node) (sb-watch-raw p_sb_watch unit node) (sb-sanctify-raw p_sb_sanctify bool node)
             (sb-gc-raw p_sb_gc unit bool) (sb-stat-raw p_sb_stat i64 i64) (sb-kind-raw p_sb_kind i64 node)
             (sb-string-raw p_sb_string node str) (sb-bits-raw p_sb_bits node node)
             (sb-packed-raw p_sb_packed node i64 i64 i64 i64)
             (sb-lane-get-raw p_sb_lane_get i64 node i64)
             (sb-lane-set-raw p_sb_lane_set unit node i64 i64)
             (sb-parts-raw p_sb_parts node i64 node node) (sb-big-raw p_sb_big node node node)
             (sb-map-sum-raw p_sb_map_sum i64 node node i64 i64) (sb-sum-i64-raw p_sb_sum_i64 i64 node i64 i64) (sb-run-i64-raw p_sb_run_i64 i64 node i64) (sb-link-raw p_sb_link node str) (sb-run-raw p_sb_run node node (fn (i64 node) node) node)" checks)))
         (boot (splice-at (read-file "bootstrap/native.lisp") "(calloc 2)"
                      "(pipe 1 int) (write 3) (mmap 6) (munmap 2 int) (mprotect 3 int) (cacheflush 2 ptr \\\"sys_icache_invalidate\\\") (calloc 2)"))
         (c (splice-at (sb-libm-ops boot) "(src (rt-source))" "(src (sb-runtime (rt-source)))"))
         (d (splice-at c "(calloc 2)" "(clock_gettime_nsec_np 1) (localtime_r 2) (nanosleep 2 int) (sysctlbyname 5 int) (gethostname 2 int) (getuid 0) (getpwuid_r 5 int) (opendir 1) (readdir 1) (closedir 1 int) (getpid 0 int) (calloc 2)"))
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
; Keep the portable lookup definitions for non-native callers and
; select the scalar implementations only in the private CL image.
(defun sb-image-lookups ((body str)) str
  (splice-at (splice-at (splice-at (splice-at
    (splice-at (splice-at (splice-at (splice-at body
      "(two key (sb-cell-raw v) env)" "(sb-env-raw env key v)")
      "(let ((b (ci-find t key))) (if (found b) (at b 0) (missing)))"
      "(if (= key \"\") (missing) (sb-lookup-raw t key true))")
      "(ci-frame env key true)" "(sb-frame-raw env key true)")
      "(ci-frame env key false)" "(sb-frame-raw env key false)")
    "(lookup (ci-bucket t key) key)" "(sb-lookup-raw t key false)")
    "(b (lookup xs key))" "(b (sb-binding-raw xs key))")
    "(and (> (bytes name) 0) (repl-contains options (cat3 \" \" name \" \")))"
    "(sb-has-raw options name)")
    "(fold (i 0 (bytes key)) (h 5381) (+ (* h 33) (byte-at key i)))"
    "(sb-name-hash-raw key)"))
; The standalone dialects keep portable node constructors. Only the
; live Common Lisp image uses the private GC and tagged services.
(defun emit-image () unit
  (let* ((src (read-file "compiler/lispect.lisp")) (end (- (bytes src) 7))
         (runtime (read-file "compiler/dialect-runtime.lisp"))
         (common (read-file "compiler/dialect-common.lisp"))
         (rest (slice common (anchor common "(defun dl-shift ") (bytes common))))
    (unless (= (slice src end (bytes src)) "(main)\n") (error "unexpected compiler trailer"))
    ; Keep only the REPL serialization and string helpers used by the
    ; compiler and dialects. The interactive REPL would overflow the 4 MiB image.
    (print (sb-image-arm64 (slice src 0 (anchor src "(defun repl-flag "))))
    (print (slice src (anchor src "(defun ri-expanded ") (anchor src "(defun ri-at ")))
    (print (slice src (anchor src "(defun repl-trim ") (anchor src "(defun repl-commands ")))
    (print (slice src (anchor src "(defun repl-contains ") (anchor src "(defun repl-redraw ")))
    (print (slice src (anchor src "; END REPL") (anchor src "(defun dialect-upper ")))
    (print "(defun dialect-upper ((s str)) str (sb-upper-raw s))")
    (print (slice src (anchor src "(defun dialect-digits? ") (anchor src "; END DIALECTS")))
    (print (slice runtime 0 (anchor runtime "(defun dl-pair ")))
    (print "(defun dl-pair ((x node) (y node)) node (sb-cons-raw x y))")
    (let* ((first (anchor runtime "(defun dl-part "))
           (mul (anchor runtime "(defun dl-mul "))
           (end (anchor runtime "(defun dl-expt "))
           (slow (anchor (slice runtime mul end) "(else (let* ((u (dl-mag a))")))
      (print (slice runtime first (+ mul slow)))
      (print "(else (sb-multiply-raw a b)))))")
      (print (slice runtime end (bytes runtime))))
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
    ; The CL image uses SBCL's MT19937 port. Leave the portable dialect
    ; generator out of this image.
    (print rest)
    (let* ((src (read-file "compiler/dialect-numbers.lisp"))
           (nums (splice-at src "(dl-append (dl-append (node \"complex\") (dl-to-float a kind)) (dl-to-float b kind))"
                             "(sb-parts-raw 33 (dl-to-float a kind) (dl-to-float b kind))")))
      (print (splice-at nums "(dl-append (dl-append (node \"complex\") a) b)" "(sb-parts-raw 33 a b)")))
    (print (cat "(defun cn-libm-names () str \"" (cat (sb-libm-names) "\")")))
    (fold (i 1 (argc)) (n 0)
      (let ((file (arg i)) (body (read-file (arg i))))
        (print (if (and (>= (bytes file) 13) (= (slice file (- (bytes file) 13) (bytes file)) "cl-state.lisp"))
                 (sb-image-lookups body) body))) 0)
    (assert true)))
(cond ((and (> (argc) 0) (= (arg 0) "--image")) (emit-image))
      ; A portable unit probe needs the image handle ownership rules,
      ; but no tagged runtime imports or executable image generation.
      ((and (> (argc) 0) (= (arg 0) "--unit-driver"))
       (print (sb-image-handles (read-file "compiler/lispect.lisp"))))
      (else (emit-driver (and (> (argc) 0) (= (arg 0) "--timer")))))
