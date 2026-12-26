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
(defun p_sb_attempt ((d i64)) i64
  (flush_output)
  (let* ((pid (sys_fork)))
    (if (= pid 0) (number_out d -1)
      (let* ((status (wait_child pid)))
        (when (= status 0) (sys_exit 0))
        (number_out d status)))))
