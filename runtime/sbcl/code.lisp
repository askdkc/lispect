; Private code component for the Common Lisp image. The only producer
; is the embedded ARM64 linker. No user Lisp names, string addresses or
; movable object pointers are emitted into the instruction stream.
; Mappings transition from RW to RX and are released by the full GC.
(defun sb_code_free ((o i64)) i64
  (when (< (field o 48) 0)
    (unless (= (sys_munmap (field o 88) (- 0 (field o 48))) 0)
      (die (addr "unable to release CL code")))
    (save 184 (- (global 184) 1))) 0)
; SBCL src/compiler/generic/sanctify.lisp. Keep the text size apart
; from the mmap limit. Only a private linked component has this tail.
(defun sb_code_ready ((o i64)) bool
  (and (/= o 0) (not (sb_managed o)) (= (field o 24) 104)
       (< (field o 48) 0) (/= (field o 88) 0)
       (> (field o 96) 0) (<= (field o 96) (- 0 (field o 48)))
       (= (logand (field o 96) 3) 0)))
(defun sb_sanctify ((o i64)) i64
  (sys_cacheflush (field o 88) (field o 96)) o)
(defun p_sb_sanctify ((d i64) (code i64)) i64
  (let* ((o (obj code)))
    (if (sb_code_ready o)
      (progn (sb_sanctify o) (boolean_out d true))
      (boolean_out d false))))
(defun p_sb_link ((d i64) (words i64)) i64
  (sb_init)
  (sb_put 432 (+ 1 (sb_get 432)))
  (let* ((component (allocate 8)))
    (st (+ component 48) 0)
    (literal (+ component 56) (addr "machine-code"))
    (ref_out d component)
    (let* ((src (text words)) (len (length_of words)) (o (obj d)))
      (guard_image (prefix src (addr "// lispect-arm64-v1\n")))
      ; Each word has at least one digit and all but the last a newline.
      (let* ((limit (if (>= len 2097152) 4194304 (* len 2)))
             (p (sys_mmap 0 limit 3 4098 -1 0)))
        (if (= p -1)
          (literal (+ o 56) (addr "code-map-error"))
          (let* ((n (decode_words src p limit)))
            (st (+ o 88) p) (st (+ o 96) n)
            (sb_sanctify o)
            (if (= (sys_mprotect p limit 5) 0)
              (progn (st (+ o 48) (- 0 limit)) (save 184 (+ (global 184) 1)))
              (progn (sys_munmap p limit) (st (+ o 88) 0) (st (+ o 96) 0)
                     (literal (+ o 56) (addr "code-protect-error")))))))) 0))
(defun p_sb_run ((d i64) (code i64) (dispatch i64) (pool i64)) i64
  (let* ((o (obj code)))
    (when (not (sb_code_ready o))
      (die (addr "invalid CL code component")))
    (let* ((frame (enter 2)))
      (transfer frame dispatch)
      (transfer (item frame 1) pool)
      (invoke d frame 0 (services) (field o 88))
      (leave frame))))

; A compiler-owned scalar entry borrows one i64 argument in its
; caller's root frame. No dispatch closure, boxed integer or pool.
(defun p_sb_run_i64 ((d i64) (code i64) (arg i64)) i64
  (let* ((o (obj code)))
    (unless (sb_code_ready o) (die (addr "invalid CL scalar component")))
    (invoke d arg 0 (services) (field o 88)) 0))

; A pure unary component cannot allocate, rebind a function, or cross a
; safepoint. The caller keeps the component rooted throughout the batch.
; Validate the mapping once, and call the entry for every operand.
(defun p_sb_sum_i64 ((d i64) (code i64) (arg i64) (count i64)) i64
  (let* ((o (obj code)))
    (unless (sb_code_ready o) (die (addr "invalid CL scalar component")))
    (let* ((entry (field o 88)) (table (services)) (n (ld count)))
      ; Peel the tail and amortize the back edge. Each operand still
      ; executes its compiled entry with the original argument.
      (let* ((blocks (/ n 4))
             (subtotal (fold (i 0 blocks) (sum 0)
                         (let* ((a (progn (invoke d arg 0 table entry) (ld d)))
                                (b (progn (invoke d arg 0 table entry) (ld d)))
                                (c (progn (invoke d arg 0 table entry) (ld d)))
                                (e (progn (invoke d arg 0 table entry) (ld d))))
                           (+ sum (+ (+ a b) (+ c e)))))))
        (number_out d (fold (i (* blocks 4) n) (sum subtotal)
                        (invoke d arg 0 table entry)
                        (+ sum (ld d))))))))

; Single-threaded CL image only. Keep the original stack, heap and RX
; mappings untouched while one child runs the rest of the invocation.
(defun sb_retry_worker ((d i64)) i64
  (sb_init) (sb_put 440 1) (number_out d -1))
(defun p_sb_attempt ((d i64)) i64
  (flush_output)
  (let* ((pid (sys_fork)))
    (if (= pid 0) (sb_retry_worker d)
      (let* ((status (wait_child pid)))
        (when (= status 0) (sys_exit 0))
        (number_out d status)))))
; Optional advancing checkpoints for the single-threaded CL driver.
; Keep one supervisor attached to the original invocation and one saved
; prefix. A successful fork of the successor retires the old prefix.
; The supervisor accepts success only from a worker that finished its
; invocation. EOF (including a failed promotion) is always failure.
(defun sb_follow_supervisor () i64
  (let* ((fds (storage 8)))
    (when (/= (sys_pipe fds) 0) (die (addr "cannot open checkpoint pipe")))
    (let* ((source (ld32 fds)) (sink (ld32 (+ fds 4))) (pid (sys_fork)))
      (if (= pid 0)
        (progn (sys_close source) (sys_free fds) sink)
        (progn
          (sys_close sink)
          (wait_child pid)
          (st8 fds 0)
          (while (< (sys_read source fds 1) 0)
            (unless (= (ld32 (sys___error)) 4) (sys__exit 1)))
          (sys_close source)
          (sys__exit (if (= (ld8 fds) 89) 0 1)))))))
(defun p_sb_advance ((d i64) (old i64)) i64
  (flush_output)
  (if (< (ld old) 0)
    (number_out d (sb_follow_supervisor))
    (let* ((pid (sys_fork)))
      (when (< pid 0) (die (addr "cannot advance checkpoint")))
      ; Exit 75 means a successor owns the status pipe. This is never
      ; interpreted as successful execution by the supervisor.
      (when (> pid 0) (sys__exit 75))
      (number_out d (ld old)))))
(defun p_sb_follow ((d i64) (sink i64)) i64
  (flush_output)
  (let* ((pid (sys_fork)))
    (if (= pid 0) (sb_retry_worker d)
      (let* ((status (wait_child pid)))
        (when (= status 75) (sys__exit 0))
        (when (= status 0)
          (unless (= (sys_write (ld sink) (addr "Y") 1) 1) (sys__exit 1))
          (sys__exit 0))
        (number_out d status)))))

; Darwin host boundary for SB-COLD::PARALLEL-MAKE-HOST-2.
; Child code stays in this native image. Preserve waitpid's full status,
; including signal death. The signed result -1 denotes a syscall error.
(defun sb_wait_worker () i64
  (let* ((pair (storage 16)))
    (st pair (sys_waitpid -1 (+ pair 8) 0))
    (while (and (< (ld pair) 0) (= (ld32 (sys___error)) 4))
      (st pair (sys_waitpid -1 (+ pair 8) 0)))
    (let* ((pid (ld pair)) (status (ld32 (+ pair 8))))
      (sys_free pair)
      (if (< pid 0) -1 (+ (shl pid 32) (logand status 4294967295))))))
(defun p_sb_worker ((d i64) (request i64)) i64
  (let* ((op (ld request)))
    (cond ((= op -1) (number_out d (sys_getpid)))
          ((= op -2) (flush_output) (number_out d (sys_fork)))
          ((= op -3) (number_out d (sb_wait_worker)))
          ((and (>= op 0) (< op 256)) (flush_output) (sys__exit op))
          (else (die (addr "invalid cold worker operation"))))))

; The CL caller has proved the mapped argument range and evaluation
; budget. Run both immutable, allocation-free scalar entries every time.
; A negative result requests the signed/bignum path before any commit.
(defun p_sb_map_sum ((d i64) (mapper i64) (callee i64) (base i64) (count i64)) i64
  (let* ((a (obj mapper)) (b (obj callee)))
    (unless (and (sb_code_ready a) (sb_code_ready b))
      (die (addr "invalid CL scalar component")))
    (let* ((map-entry (field a 88)) (entry (field b 88)) (table (services))
           (n (ld count)) (prefix (ld base))
           (frame (enter 2)) (arg (item frame 1))
           (total (fold (i 0 n) (sum 0)
                    (if (< sum 0) sum
                      (progn
                        (number_out frame (logior prefix i))
                        (invoke arg frame 0 table map-entry)
                        (invoke d arg 0 table entry)
                        (let* ((v (ld d))) (if (< v 0) -1 (+ sum v))))))))
      (leave frame)
      (number_out d total))))
