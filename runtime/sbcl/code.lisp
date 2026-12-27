; Private code component for the Common Lisp image. The only producer
; is the embedded ARM64 linker. No user Lisp names, string addresses or
; movable object pointers are emitted into the instruction stream.
; Mappings transition from RW to RX and are released by the full GC.
(defun sb_code_free ((o i64)) i64
  (when (< (field o 48) 0)
    (unless (= (sys_munmap (field o 88) (- 0 (field o 48))) 0)
      (die (addr "unable to release CL code")))
    (save 184 (- (global 184) 1))) 0)
(defun p_sb_link ((d i64) (words i64)) i64
  (sb_init)
  (sb_put 432 (+ 1 (sb_get 432)))
  (let* ((root (enter 1)))
    (literal root (addr "machine-code"))
    (p_node d root) (leave root)
    (let* ((src (text words)) (len (length_of words)) (o (obj d)))
      (guard_image (prefix src (addr "// lispect-arm64-v1\n")))
      ; Each word has at least one digit and all but the last a newline.
      (let* ((limit (if (>= len 2097152) 4194304 (* len 2)))
             (p (sys_mmap 0 limit 3 4098 -1 0)))
        (if (= p -1)
          (literal (+ o 56) (addr "code-map-error"))
          (let* ((n (decode_words src p limit)))
            (sys_cacheflush p n)
            (if (= (sys_mprotect p limit 5) 0)
              (progn (st (+ o 48) (- 0 limit)) (st (+ o 88) p)
                (save 184 (+ (global 184) 1)))
              (progn (sys_munmap p limit) (literal (+ o 56) (addr "code-protect-error")))))))) 0))
(defun p_sb_run ((d i64) (code i64) (dispatch i64) (pool i64)) i64
  (let* ((o (obj code)))
    (when (or (= o 0) (sb_managed o) (>= (field o 48) 0) (= (field o 88) 0))
      (die (addr "invalid CL code component")))
    (let* ((frame (enter 2)))
      (transfer frame dispatch)
      (transfer (item frame 1) pool)
      (invoke d frame 0 (services) (field o 88))
      (leave frame))))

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
