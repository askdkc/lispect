; Trusted Darwin arm64 boundary, built with the scalar runtime compiler.
; A region is a live allocation or borrow supplied by the Emacs ABI.
; Check its entire address range and the requested span before addition.
(defun lp_mem_span ((base i64) (cap i64) (off i64) (n i64)) i64
  (if (and (> base 0) (>= cap 0) (<= cap (- 9223372036854775807 base))
           (>= off 0) (<= off cap) (>= n 0) (<= n (- cap off)))
      (+ base off) 0))

(defun lp_mem_word ((base i64) (cap i64) (off i64)) i64
  (if (= (logand (logior base off) 7) 0) (lp_mem_span base cap off 8) 0))

(defun lp_mem_size ((request i64)) i64
  (if (< request 0) 0 (if (= request 0) 1 request)))

; The caller owns the old allocation until realloc succeeds. Zero-byte
; requests get one byte so failure can never silently consume the owner.
(defun lp_os_alloc ((request i64) (zero i64)) i64
  (let* ((n (lp_mem_size request)))
    (if (= n 0) 0 (if (= zero 0) (sys_malloc n) (sys_calloc 1 n)))))

(defun lp_os_resize ((old i64) (request i64)) i64
  (let* ((n (lp_mem_size request)))
    (if (= n 0) 0 (sys_realloc old n))))

(defun lp_os_free ((owner i64)) i64
  (when (/= owner 0) (sys_free owner))
  0)

(defun lp_mem_read ((base i64) (cap i64) (off i64)) i64
  (let* ((p (lp_mem_word base cap off)))
    (if (= p 0) (sys_abort) (ld p))))

(defun lp_mem_write ((base i64) (cap i64) (off i64) (word i64)) i64
  (let* ((p (lp_mem_word base cap off)))
    (if (= p 0) (sys_abort) (st p word)))
  0)

(defun lp_mem_move ((dst i64) (dcap i64) (d i64)
                    (src i64) (scap i64) (s i64) (n i64)) i64
  (let* ((to (lp_mem_span dst dcap d n)) (from (lp_mem_span src scap s n)))
    (if (or (= to 0) (= from 0)) 0 (sys_memmove to from n))))

(defun lp_mem_zero ((base i64) (cap i64) (off i64) (n i64)) i64
  (let* ((p (lp_mem_span base cap off n)))
    (if (= p 0) 0 (sys_memset p 0 n))))

; Sixteen aligned 32 KiB slots. The owner word lies outside the payload.
; Publish neither allocation until every backlink has been initialized.
(defun lp_os_arena () i64
  (let* ((meta (lp_os_alloc 32 1)))
    (if (= meta 0) 0
      (let* ((slots (sys_aligned_alloc 32768 524288)))
        (if (= slots 0) (lp_os_free meta)
          (progn
            (lp_mem_write meta 32 0 slots)
            (fold (i 0 16) (unused 0)
              (lp_mem_write slots 524288 (+ (* i 32768) 32760) meta))
            meta))))))

(defun lp_os_retire ((meta i64)) i64
  (let* ((slots (lp_mem_read meta 32 0)))
    (if (or (= slots 0) (/= (logand slots 32767) 0)
            (/= (lp_mem_read meta 32 8) 0) (/= (lp_mem_read meta 32 16) 0)
            (/= (lp_mem_read meta 32 24) 0))
      (sys_abort)
      (progn (lp_mem_write meta 32 0 0)
             (lp_os_free slots)
             (lp_os_free meta)))))

; Transfer two distinct pointer fields together. Validate both offsets
; before clearing either. No access to the owner after a foreign call.
(defun lp_drop_pair ((base i64) (cap i64) (a i64) (b i64)
                     (drop_a i64) (drop_b i64)) i64
  (let* ((pa (lp_mem_word base cap a)) (pb (lp_mem_word base cap b)))
    (if (or (= pa 0) (= pb 0) (= pa pb) (= drop_a 0) (= drop_b 0)) 0
      (let* ((x (ld pa)) (y (ld pb)))
        (if (and (/= x 0) (= x y)) 0
          (progn
            (st pa 0) (st pb 0)
            (when (/= x 0) (drop_one x drop_a))
            (when (/= y 0) (drop_one y drop_b))
            1))))))

; A user finalizer must run even if its opaque argument is NULL.
(defun lp_drop_user ((base i64) (cap i64) (callback i64) (data i64)) i64
  (let* ((pf (lp_mem_word base cap callback)) (pd (lp_mem_word base cap data)))
    (if (or (= pf 0) (= pd 0) (= pf pd)) 0
      (let* ((fn (ld pf)) (arg (ld pd)))
        (st pf 0) (st pd 0)
        (when (/= fn 0) (drop_one arg fn))
        1))))

(defun lp_drop_embedded ((base i64) (cap i64) (off i64) (n i64) (fn i64)) i64
  (let* ((p (lp_mem_span base cap off n)))
    (if (or (= p 0) (<= n 0) (/= (logand p 7) 0) (= fn 0)) 0
      (progn (drop_one p fn) 1))))

; The caller validates list membership and reciprocal links while GC
; owns the list. Resolve both writable words before changing either.
(defun lp_set_links ((node0 i64) (width i64) (prev i64) (next i64)
                     (left i64) (right i64)) i64
  (let* ((a (lp_mem_word node0 width prev)) (b (lp_mem_word node0 width next)))
    (if (or (= a 0) (= b 0) (= a b)) 0
      (progn (st a left) (st b right) 1))))

(defun lp_connect ((left i64) (right i64) (width i64) (prev i64) (next i64)
                   (middle i64)) i64
  (let* ((a (lp_mem_word left width next)) (b (lp_mem_word right width prev)))
    (if (or (= a 0) (= b 0) (= a b)) 0
      (progn
        (st a (if (= middle 0) right middle))
        (st b (if (= middle 0) left middle))
        1))))
