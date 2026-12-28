; Emacs src/alloc.c public allocation routines, Darwin arm64.
; The ABI exports are the Emacs symbols themselves. The host owns the
; nonlocal memory-full exit, the dump map and the profiler.
(defun lp_xmalloc ((size i64)) owned
  (let* ((p (lp_os_alloc size 0)))
    (when (= p 0) (host_oom size))
    (host_probe size)
    (move! p)))

(defun lp_xzalloc ((size i64)) owned
  (let* ((p (lp_os_alloc size 1)))
    (when (= p 0) (host_oom size))
    (host_probe size)
    (move! p)))

(defun lp_xrealloc ((old owned) (size i64)) owned
  (let* ((p (lp_os_resize (move! old) size)))
    (when (= p 0) (host_oom size))
    (host_probe size)
    (move! p)))

(defun lp_xfree ((p owned)) i64
  (when (/= p 0)
    (let* ((dumped (with-borrow (view p) (host_dumped view))))
      (when (= dumped 0) (lp_os_free (move! p)))))
  0)

(defun lp_xnmalloc ((count i64) (width i64)) owned
  (let* ((bytes (host_array_bytes count width)))
    (when (< bytes 0) (host_oom -1))
    (unsized (lp_xmalloc bytes))))

(defun lp_xnrealloc ((old owned) (count i64) (width i64)) owned
  (let* ((bytes (host_array_bytes count width)))
    (when (< bytes 0) (host_oom -1))
    (lp_xrealloc (move! old) bytes)))

(defun lp_xpalloc ((old owned) (count (borrow-mut 8)) (inc i64)
                   (limit i64) (width i64)) owned
  (let* ((prior (lp_mem_read count 8 0)))
    (when (= old 0) (lp_mem_write count 8 0 0))
    (let* ((n (host_capacity prior inc limit width)))
      (when (< n 0) (host_oom -1))
      (let* ((p (lp_xnrealloc (move! old) n width)))
        (lp_mem_write count 8 0 n)
        (move! p)))))

; Preserve embedded NUL bytes in Lisp strings by using the byte length.
; Do all allocation before replacing the old owner (the source may alias it).
(defun lp_copy_text ((src link) (n i64)) owned
  (when (<= n 0) (host_oom -1))
  (let* ((input (text-borrow src n)) (p (lp_xmalloc n)))
    (with-borrow-mut (out p)
      (when (= (lp_mem_move out n 0 input n 0 n) 0) (sys_abort)))
    (move! p)))

(defun lp_xstrdup ((src link)) owned
  (lp_copy_text src (+ (host_strlen src) 1)))

(defun lp_xlispstrdup ((obj link)) owned
  (lp_copy_text (host_sdata obj) (+ (host_sbytes obj) 1)))

(defun lp_dupstring ((slot (borrow-mut 8)) (src link)) i64
  (let* ((p (if (= src 0) 0 (lp_xstrdup src)))
         (old (replace-text! slot (move! p))))
    (lp_xfree (move! old))))

(defun lp_xputenv ((src link)) i64
  (when (/= (host_putenv src) 0) (host_oom 0))
  0)

; Conservative GC. Check the range once, scan only complete words, and
; submit both the literal word and Emacs's displaced symbol candidate.
(defun lp_mark_memory ((start link) (end link)) i64
  (let* ((a (stack-address start)) (b (stack-address end))
         (lo (if (< a b) a b)) (hi (if (< a b) b a)))
    (when (or (< lo 0) (/= (logand lo 7) 0) (and (= lo 0) (/= hi 0)))
      (host_bad_stack))
    (let* ((cap (- hi lo)) (stack (stack-borrow lo cap))
           (symbols (host_symbols)))
      (fold (i 0 (shr cap 3)) (unused 0)
        (let* ((word (lp_mem_read stack cap (* i 8))))
          (host_mark word 0)
          (host_mark (+ word symbols) 1)
          0)))))

; Only registration transfers storage into the managed family. Unregister
; before releasing the bytes, and leave borrowed dump objects untouched.
(defun lp_lisp_malloc ((size i64) (clear i64) (kind i64)) managed
  (let* ((p (lp_os_alloc size clear)))
    (when (= p 0) (host_oom size))
    (let* ((registered (lp_rb_register (move! p) (lp_mem_size size) kind)))
      (host_probe size)
      (move! registered))))

(defun lp_lisp_free ((p managed)) i64
  (when (/= p 0)
    (let* ((dumped (with-borrow (view p) (host_dumped view))))
      (when (= dumped 0)
        (lp_os_free (lp_rb_unregister (move! p))))))
  0)
