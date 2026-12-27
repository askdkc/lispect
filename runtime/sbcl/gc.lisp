; Portable parts of SBCL 2.6.11 GENCGC (src/runtime/gc-common.c
; trans_list, scav_list_pointer and the boxed-vector transport path).
; See compiler/sbcl/COPYING. This backend has exact Lispect stack maps,
; no ambiguous roots, and a nonmoving host heap. Separate mixed and
; cons nursery regions promote survivors straight to old space.
;
; In a Lispect root, obj is either an aligned native Lispect pointer,
; a tagged cons (lowtag 7), or a headered object (lowtag 15). In a CL
; payload, 3 denotes a pointer to a nonmoving Lispect object. NIL has
; its own reserved word 7. It is never dereferenced or transported.
(defun sb_managed ((word i64)) bool
  (and (> word 15) (= (logand word 7) 7)))
(defun sb_base ((word i64)) i64 (logand word -16))
(defun sb_bytes ((count i64)) i64
  (when (or (< count 0) (> count 268435455)) (die (addr "invalid CL vector length")))
  (+ 16 (logand (+ (* count 8) 15) -16)))
; State 176 points to this runtime's region descriptors and worklists.
; 0,8,16 mixed backing, cons backing, region capacity. 24,32,40 old base,free,limit.
; 48,56,64 destination base,free,limit. 72 scan. 80 full collection.
; 88,96,104 dirty host object buffer, count, capacity.
; 112,120,128 dirty slot buffer, count, capacity.
; 136,144,152,160 minor count, full count, copies, forwarding hits.
; 168 transport scratch. 176..319 six alloc_region entries in SBCL order.
; 320..423 pinning state (see pinning.lisp).
; 424 elapsed GC nanoseconds, 432 native link requests, 440 retry worker.
(defun sb_get ((i i64)) i64 (field (global 176) i))
(defun sb_put ((i i64) (v i64)) i64 (st (+ (global 176) i) v))
(defun sb_space ((bytes i64)) i64
  (let* ((p (storage bytes)))
    (when (/= (logand p 15) 0) (die (addr "unaligned CL heap"))) p))
(defun sb_region ((id i64)) i64
  (+ (+ (global 176) 176) (sb_region_offset id)))
(defun sb_region_empty ((r i64)) i64
  (st r (sb_region_empty_word 0))
  (st (+ r 8) (sb_region_empty_word 8))
  (st (+ r 16) (sb_region_empty_word 16)))
(defun sb_close_regions () i64
  (fold (i 0 (sb_region_count)) (k 0) (sb_region_empty (sb_region i)) 0)
  (fold (i 0 (sb_region_count)) (k 0)
    (when (/= (field (sb_region i) 16) 0) (die (addr "open allocation region"))) 0))
(defun sb_region_open ((r i64) (base i64) (bytes i64)) i64
  (st r base) (st (+ r 8) (+ base bytes)) (st (+ r 16) base))
(defun sb_regional_bytes ((r i64)) i64 (sb_region_used (field r 16) (ld r)))
(defun sb_nursery_bytes () i64
  (+ (sb_regional_bytes (sb_region 0)) (sb_regional_bytes (sb_region 5))))
(defun sb_reset_nursery () i64
  (sb_close_regions)
  (sb_region_open (sb_region 0) (sb_get 0) (sb_get 16))
  (when (/= (sb_get 8) 0)
    (sb_region_open (sb_region 5) (sb_get 8) (sb_get 16))) 0)
(defun sb_init () i64
  (when (= (global 176) 0)
    (save 176 (storage (+ 352 (sb_region_offset (sb_region_count)))))
    (let* ((size (if (= (sys_getenv (addr "LISPECT_CL_SMALL_HEAP")) 0) 4194304 65536)))
      (sb_put 0 (sb_space size)) (sb_put 16 size) (sb_reset_nursery))) 0)
(defun sb_release () i64
  (unless (= (global 176) 0)
    (sb_close_regions) (sb_pin_release)
    (sys_free (sb_get 0)) (sys_free (sb_get 8)) (sys_free (sb_get 24))
    (sys_free (sb_get 88)) (sys_free (sb_get 112)) (sys_free (sb_get 448))
    (sys_free (global 176)) (save 176 0)) 0)
(defun sb_young ((word i64)) bool
  (and (sb_managed word) (/= (global 176) 0)
       (let* ((r (sb_region (sb_region_index (= (logand word 15) vm:list-pointer-lowtag)))))
         (sb_region_contains (field r 16) (ld r) word))))
(defun sb_old ((word i64)) bool
  (and (sb_managed word) (>= word (sb_get 24)) (< word (sb_get 32))))
(defun sb_record ((buffer i64) (v i64)) i64
  (let* ((count (sb_get (+ buffer 8))) (cap (sb_get (+ buffer 16))))
    (when (= count cap)
      (let* ((size (if (= count 0) 256 (* count 2))))
        (when (> size 1073741824) (die (addr "CL remembered set overflow")))
        (sb_put buffer (check_ptr (sys_realloc (sb_get buffer) (* 8 size))))
        (sb_put (+ buffer 16) size)))
    (st (+ (sb_get buffer) (* count 8)) v)
    (sb_put (+ buffer 8) (+ count 1))))
; Store the object and not its item array, which can be reallocated.
; Host mark 2 means dirty, 1 means live during full marking.
(defun sb_host_barrier ((o i64) (v i64)) i64
  (when (and (sb_young (obj v)) (= (field o 16) 0))
    (st (+ o 16) 2) (sb_record 88 o)) 0)
(defun sb_reserve ((size i64)) i64
  (let* ((p (sb_get 56)))
    (when (> size (- (sb_get 64) p)) (die (addr "CL transport overflow")))
    (sb_put 56 (+ p size)) (sb_put 152 (+ 1 (sb_get 152))) p))
(defun sb_from_space ((word i64)) bool
  (and (not (sb_pin_has 328 word))
       (or (sb_young word)
           (and (/= (sb_get 80) 0) (or (sb_old word) (sb_pin_has 352 word))))))
; Linearize the CDR chain. Save the next pointer before overwriting the
; source with FORWARDING_HEADER and destination. Encountering an existing
; forwarding pointer also terminates cycles.
(defun sb_trans_list ((word i64)) i64
  (let* ((start (sb_get 56)) (work (+ (global 176) 168)))
    (st work word)
    (while (and (= (logand (ld work) 15) vm:list-pointer-lowtag) (sb_from_space (ld work)))
      (let* ((src (sb_base (ld work))))
        (if (= (ld src) 1)
          (progn (sb_put 160 (+ 1 (sb_get 160))) (st work (field src 8)))
          (let* ((dest (sb_reserve 16)) (next (field src 8)))
            (st dest (ld src)) (st (+ dest 8) next)
            (st src 1) (st (+ src 8) (+ dest vm:list-pointer-lowtag))
            (when (/= dest start) (st (- dest 8) (+ dest vm:list-pointer-lowtag)))
            (st work next)))))
    (when (/= (sb_get 56) start) (st (- (sb_get 56) 8) (ld work)))
    (field (sb_base word) 8)))
(defun sb_transport ((word i64)) i64
  (if (not (sb_from_space word)) word
    (let* ((p (sb_base word)))
      (cond ((= (ld p) 1) (sb_put 160 (+ (sb_get 160) 1)) (field p 8))
            ((= (logand word 15) vm:list-pointer-lowtag) (sb_trans_list word))
            (else
              (unless (sb_headered (sb_tag p)) (die (addr "bad boxed header")))
              (let* ((n (sb_object_bytes p)) (to (sb_reserve n)))
                (sys_memcpy to p n) (st p 1) (st (+ p 8) (+ to vm:other-pointer-lowtag)) (+ to vm:other-pointer-lowtag)))))))
(defun sb_mark_host ((o i64)) i64
  (when (and (/= o 0) (= (sb_get 80) 1) (/= (field o 16) 1))
    (st (+ o 16) 1) (st (+ o 8) (global 64)) (save 64 o)) 0)
(defun sb_roots ((p i64) (n i64)) i64
  (fold (i 0 n) (k 0)
    (let* ((v (item p i)) (o (obj v)))
      (if (sb_managed o)
        (progn (when (/= (ld v) 0) (sb_mark_host (ld v)))
               (st (+ v 8) (sb_transport o)))
        (sb_mark_host o)) 0)))
(defun sb_scav_word ((p i64)) i64
  (let* ((word (ld p)))
    (cond ((= (logand word 15) 3) (sb_mark_host (sb_base word)))
          ((sb_managed word) (st p (sb_transport word)))
          (else 0))))
(defun sb_scan_object ((o i64)) i64
  (sb_roots (+ o 56) 1)
  (sb_roots (field o 80) (field o 32)))
; Alternate the host gray list and the Cheney scan until both are empty.
; A cons CAR cannot have a header byte: fixnums are even,
; character immediates end in 0x51, and all pointers end in 3, 7 or 15.
(defun sb_drain () i64
  (while (or (/= (global 64) 0) (< (sb_get 72) (sb_get 56)))
    (if (/= (global 64) 0)
      (let* ((o (global 64))) (save 64 (field o 8)) (sb_scan_object o))
      (let* ((p (sb_get 72)) (n (sb_refs p)) (slots (sb_first p)))
        (sb_put 72 (+ p (sb_object_bytes p)))
        (when (> (sb_get 72) (sb_get 56)) (die (addr "invalid CL scan")))
        (fold (i 0 n) (k 0) (sb_scav_word (+ slots (* 8 i))) 0)))) 0)
(defun sb_trace ((full bool) (request i64)) i64
  (sb_init) (sb_pin_prepare)
  (let* ((old (- (sb_get 32) (sb_get 24))) (young (sb_nursery_bytes))
         (needed (+ (+ old (sb_pin_bytes)) (+ young request)))
         (major (or full (> needed (- (sb_get 40) (sb_get 24)))))
         (capacity (if major (logand (+ (* 2 needed) 1048575) -65536) 0))
         (dest (if major (sb_space capacity) (sb_get 32))))
    (sb_put 80 (if major 1 0))
    (sb_put 48 dest) (sb_put 56 dest) (sb_put 72 dest)
    (sb_put 64 (if major (+ dest capacity) (sb_get 40)))
    (save 64 0)
    (sb_pin_scan major)
    (sb_roots (global 0) (global 8))
    (unless major
      (fold (i 0 (sb_get 96)) (k 0)
        (let* ((o (field (sb_get 88) (* 8 i))))
          (st (+ o 16) 0) (sb_scan_object o)))
      (fold (i 0 (sb_get 120)) (k 0)
        (sb_scav_word (field (sb_get 112) (* 8 i))) 0))
    (sb_drain)
    (sb_id_after_trace major)
    (sb_pin_finish major)
    (sb_reset_nursery) (sb_put 96 0) (sb_put 120 0)
    (if major
      (progn
        (sb_put 24 dest) (sb_put 40 (sb_get 64))
        (sb_put 144 (+ (sb_get 144) 1)))
      (sb_put 136 (+ (sb_get 136) 1)))
    (sb_put 32 (sb_get 56)) (if major 1 0)))
(defun sb_sweep () i64
  (let* ((link (+ (state) 72)))
    (st link (+ (state) 24))
    (while (/= (ld (ld link)) 0)
      (let* ((o (ld (ld link))))
        (if (= (field o 16) 1)
          (progn (st (+ o 16) 0) (st link o))
          (progn (st (ld link) (ld o))
                 (save 40 (- (global 40) (field o 24))) (save 32 (- (global 32) 1))
                 (when (= o (sb_get 320)) (sb_put 320 0))
                 (sb_code_free o) (free_object o)))))
    (save 56 (+ 262144 (* 2 (global 40)))) (save 48 (+ 1 (global 48)))))
(defun sb_collect ((full bool) (request i64)) i64
  (let* ((start (sys_clock_gettime_nsec_np 4)))
    (when (= (sb_trace full request) 1) (sb_sweep))
    (sb_put 424 (+ (sb_get 424) (- (sys_clock_gettime_nsec_np 4) start)))) 0)
(defun collect () i64 (sb_collect true 0))
; START has already flushed output. Sweeping the shared heap just before
; exit would copy dirty pages into a worker that can no longer use them.
; The kernel reclaims its private heap and code mappings on process exit.
(defun sb_exit_collect () i64
  (unless (and (/= (global 176) 0) (/= (sb_get 440) 0)) (collect)) 0)
(defun sb_minor ((request i64)) i64 (sb_collect false request))
(defun sb_bump ((r i64) (size i64)) i64
  (let* ((start (ld r)) (next (sb_region_request start (field r 8) size)))
    (if (= next 0) 0 (progn (st r next) start))))
(defun sb_alloc_region ((size i64) (cons0 bool)) i64
  (sb_init)
  (when (/= (global 120) 0) (collect))
  (if (> size (sb_get 16))
    (progn
      (when (> size (- (sb_get 40) (sb_get 32))) (sb_minor size))
      (let* ((p (sb_get 32))) (sb_put 32 (+ p size)) p))
    (let* ((r (sb_region (sb_region_index cons0))))
      (when (and cons0 (= (sb_get 8) 0))
        (sb_put 8 (sb_space (sb_get 16)))
        (sb_region_open r (sb_get 8) (sb_get 16)))
      (let* ((p (sb_bump r size)))
        (if (/= p 0) p
          (progn (sb_minor 0) (check_ptr (sb_bump r size))))))))
(defun sb_allocate ((size i64)) i64 (sb_alloc_region size false))
(defun sb_alloc_list ((size i64)) i64 (sb_alloc_region size true))

(defun sb_enter_args ((n i64)) i64
  (let* ((top (global 8)))
    (when (> n (- 1048576 top)) (die (addr "argument root stack exhausted")))
    (save 8 (+ top n)) (item (global 0) top)))
(defun sb_leave_args ((n i64)) i64
  (when (< (global 8) n) (die (addr "argument root stack underflow")))
  (save 8 (- (global 8) n)))
; SBCL 2.6.11 src/code/target-hash-table.lisp %EQ-HASH/MID and
; src/runtime/gc-common.c. Keep the Lisp bucket key stable while the
; moving collector changes addresses. This weak index stores no roots.
; Its lookup addresses are private, and only a serial reaches Lisp.
; See compiler/sbcl/COPYING and CREDITS.
; 448 rows, 456 mask, 464 occupied, 472 last serial, 480 probe index,
; 488 new nursery keys since the last collection.
(defun sb_id_slot ((word i64)) i64
  (let* ((mask (sb_get 456)) (table (sb_get 448))
         (cursor (+ (global 176) 480))
         (hash (+ (+ (logxor 60102311 (shr word 1)) (shr word 4))
                  (+ (shr word 13) (shr word 21)))))
    (st cursor (logand hash mask))
    (while (and (/= (field table (* 16 (ld cursor))) 0)
                (/= (field table (* 16 (ld cursor))) word))
      (st cursor (logand (+ (ld cursor) 1) mask)))
    (+ table (* 16 (ld cursor)))))
(defun sb_id_insert ((slot i64) (word i64) (serial i64)) i64
  (st slot word) (st (+ slot 8) serial)
  (sb_put 464 (+ 1 (sb_get 464))) serial)
; Read the forwarding pointer while both semispaces and the host mark
; bits are still live. A dead key must disappear before address reuse.
(defun sb_id_live ((word i64)) i64
  (cond ((sb_managed word)
         (if (sb_from_space word)
           (if (= (ld (sb_base word)) 1) (field (sb_base word) 8) 0)
           word))
        ((or (= (sb_get 80) 0) (= (field word 16) 1)) word)
        (else 0)))
(defun sb_id_reindex ((capacity i64) (gc bool)) i64
  (when (> capacity 1073741824) (die (addr "CL identity table overflow")))
  (let* ((old (sb_get 448)) (count (+ 1 (sb_get 456))))
    (sb_put 448 (storage (* 16 capacity)))
    (sb_put 456 (- capacity 1)) (sb_put 464 0)
    (when (/= old 0)
      (fold (i 0 count) (k 0)
        (let* ((slot (+ old (* 16 i))) (key (ld slot)))
          (when (/= key 0)
            (let* ((word (if gc (sb_id_live key) key)))
              (when (/= word 0)
                (sb_id_insert (sb_id_slot word) word (field slot 8)))))) 0)
      (sys_free old))) 0)
(defun sb_id_after_trace ((major bool)) i64
  (when (and (/= (sb_get 448) 0) (or major (/= (sb_get 488) 0)))
    (sb_id_reindex (+ (sb_get 456) 1) true)
    (sb_put 488 0)) 0)
(defun p_sb_identity ((d i64) (x i64)) i64
  (sb_init)
  (let* ((word (obj x)))
    (when (= word 0) (die (addr "expected CL identity key")))
    (when (= (sb_get 448) 0) (sb_id_reindex 256 false))
    (let* ((slot (sb_id_slot word)))
      (if (/= (ld slot) 0)
        (number_out d (field slot 8))
        (let* ((grow (> (* 2 (sb_get 464)) (sb_get 456)))
               (serial (+ (sb_get 472) 1)))
          (when grow (sb_id_reindex (* 2 (+ (sb_get 456) 1)) false))
          (when (sb_young word) (sb_put 488 1))
          (sb_put 472 serial)
          (number_out d (sb_id_insert (if grow (sb_id_slot word) slot) word serial)))))))
