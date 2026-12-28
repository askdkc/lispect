; Emacs allocation registry. Each record covers [start,end). The sentinel
; is a black leaf. Its parent is scratch space during deletion only.
; Direction 0 selects the left child, 1 the right child.

(defun lp_mem_init () i64
  (let* ((leaf (rb_nil)))
    (rb_set_left leaf leaf)
    (rb_set_right leaf leaf)
    (rb_set_parent leaf (rb_null))
    (rb_set_color leaf 0)
    (rb_set_root leaf)
    (rb_set_low 0)
    (rb_set_high 0))
  0)

(defun lp_rb_lookup ((p region) (key i64)) region
  (if (= p (rb_nil)) p
    (if (< key (rb_start p))
      (lp_rb_lookup (rb_left p) key)
      (if (>= key (rb_end p)) (lp_rb_lookup (rb_right p) key) p))))

(defun lp_mem_find ((key i64)) region
  (if (or (< key (rb_low)) (>= key (rb_high))) (rb_nil)
    (lp_rb_lookup (rb_root) key)))

(defun lp_rb_child ((p region) (side i64)) region
  (if (= side 0) (rb_left p) (rb_right p)))

(defun lp_rb_set_child ((p region) (side i64) (child region)) i64
  (if (= side 0) (rb_set_left p child) (rb_set_right p child))
  0)

; Redirect the incoming edge. A root has a null parent.
(defun lp_rb_replace ((old region) (next region)) i64
  (let* ((parent (rb_parent old)))
    (rb_set_parent next parent)
    (if (= parent (rb_null)) (rb_set_root next)
      (if (= (rb_left parent) old) (rb_set_left parent next)
        (if (= (rb_right parent) old) (rb_set_right parent next)
          (host_bad_registry)))))
  0)

; Promote the child on SIDE and transfer its inner subtree to P.
(defun lp_rb_rotate ((p region) (side i64)) i64
  (let* ((other (- 1 side)) (up (lp_rb_child p side)))
    (when (= up (rb_nil)) (host_bad_registry))
    (let* ((inner (lp_rb_child up other)))
      (lp_rb_set_child p side inner)
      (unless (= inner (rb_nil)) (rb_set_parent inner p))
      (lp_rb_replace p up)
      (lp_rb_set_child up other p)
      (rb_set_parent p up)))
  0)

(defun lp_rb_fix_insert ((x region)) i64
  (when (and (/= x (rb_root)) (= (rb_color (rb_parent x)) 1))
    (let* ((p (rb_parent x)) (g (rb_parent p))
           (side (if (= p (rb_left g)) 0 1)) (other (- 1 side))
           (uncle (lp_rb_child g other)))
      (if (= (rb_color uncle) 1)
        (progn
          (rb_set_color p 0) (rb_set_color uncle 0)
          (rb_set_color g 1)
          (lp_rb_fix_insert g))
        (progn
          (if (= x (lp_rb_child p other))
            (progn (lp_rb_rotate p other) (rb_set_color x 0))
            (rb_set_color p 0))
          (rb_set_color g 1)
          (lp_rb_rotate g side)))))
  0)

; Check for overlap before allocating or publishing any record.
(defun lp_rb_parent_for ((p region) (parent region) (lo i64) (hi i64)) region
  (if (= p (rb_nil)) parent
    (if (<= hi (rb_start p)) (lp_rb_parent_for (rb_left p) p lo hi)
      (if (>= lo (rb_end p)) (lp_rb_parent_for (rb_right p) p lo hi)
        (host_bad_registry)))))

(defun lp_mem_insert ((lo i64) (hi i64) (kind i64) (owner i64)) region
  (when (or (<= lo 0) (<= hi lo)) (host_bad_registry))
  (let* ((p (lp_rb_parent_for (rb_root) (rb_null) lo hi))
         (x (rb_allocate)))
    (rb_set_left x (rb_nil)) (rb_set_right x (rb_nil))
    (rb_set_parent x p)
    (rb_set_start x lo) (rb_set_end x hi)
    (rb_set_type x kind) (rb_set_owner x owner)
    (rb_set_arena x 0) (rb_set_color x 1)
    (when (or (= (rb_low) 0) (< lo (rb_low))) (rb_set_low lo))
    (when (> hi (rb_high)) (rb_set_high hi))
    (if (= p (rb_null)) (rb_set_root x)
      (if (< lo (rb_start p)) (rb_set_left p x) (rb_set_right p x)))
    (lp_rb_fix_insert x)
    (rb_set_color (rb_root) 0)
    x))

(defun lp_rb_first ((p region)) region
  (if (= (rb_left p) (rb_nil)) p (lp_rb_first (rb_left p))))

(defun lp_rb_sibling ((p region) (side i64)) region
  (let* ((s (lp_rb_child p side)))
    (when (= s (rb_nil)) (host_bad_registry))
    s))

; Convert a red sibling into a black one, then either propagate a black
; deficit upward or discharge it with one or two rotations.
(defun lp_rb_fix_delete ((x region)) i64
  (if (or (= x (rb_root)) (= (rb_color x) 1))
    (progn (rb_set_color x 0) 0)
    (let* ((p (rb_parent x))
           (near (if (= x (rb_left p)) 0 1)) (far (- 1 near))
           (first (lp_rb_sibling p far)))
      (when (= (rb_color first) 1)
        (rb_set_color first 0) (rb_set_color p 1)
        (lp_rb_rotate p far))
      (let* ((w (lp_rb_sibling p far)))
        (if (and (= (rb_color (rb_left w)) 0) (= (rb_color (rb_right w)) 0))
          (progn (rb_set_color w 1) (lp_rb_fix_delete p))
          (progn
            (when (= (rb_color (lp_rb_child w far)) 0)
              (rb_set_color (lp_rb_child w near) 0)
              (rb_set_color w 1)
              (lp_rb_rotate w near))
            (let* ((last (lp_rb_sibling p far)))
              (rb_set_color last (rb_color p))
              (rb_set_color p 0)
              (rb_set_color (lp_rb_child last far) 0)
              (lp_rb_rotate p far))))))))

(defun lp_mem_delete ((z region)) i64
  (when (or (= z (rb_null)) (= z (rb_nil))) (host_bad_registry))
  (let* ((y (if (or (= (rb_left z) (rb_nil)) (= (rb_right z) (rb_nil)))
                z (lp_rb_first (rb_right z))))
         (child (if (= (rb_left y) (rb_nil)) (rb_right y) (rb_left y))))
    (lp_rb_replace y child)
    (unless (= y z)
      (rb_set_start z (rb_start y)) (rb_set_end z (rb_end y))
      (rb_set_type z (rb_type y)) (rb_set_owner z (rb_owner y))
      (rb_set_arena z (rb_arena y)))
    (when (= (rb_color y) 0) (lp_rb_fix_delete child))
    (rb_set_parent (rb_nil) (rb_null))
    (rb_retire y)))

(defun lp_rb_root_for_audit () region (rb_root))

; Register first, then change the owner type. Raw addresses are used
; only as keys. A lookup never follows a candidate as a pointer.
(defun lp_rb_register ((p owned) (bytes i64) (kind i64)) managed
  (let* ((base (with-borrow (v p) (rb_address v))))
    (lp_mem_insert base (+ base bytes) kind 0)
    (rb_manage (move! p))))

(defun lp_rb_unregister ((p managed)) owned
  (let* ((base (with-borrow (v p) (rb_address v)))
         (entry (lp_mem_find base)))
    (when (or (= entry (rb_nil)) (/= (rb_start entry) base) (/= (rb_owner entry) 0))
      (host_bad_registry))
    (lp_mem_delete entry)
    (rb_unmanage (move! p))))

; Table buffers belong to family 3 and are opaque to marking. Count
; storage separately from consing: GC retirement only changes storage.
(defun lp_hash_table_alloc_bytes ((bytes i64)) table
  (if (= bytes 0) 0
    (progn
      (when (or (< bytes 0) (> bytes (- 9223372036854775807 (rb_usage))))
        (host_oom -1))
      (let* ((p (lp_xmalloc bytes))
             (base (with-borrow (v p) (rb_address v))))
        (lp_mem_insert base (+ base bytes) 0 3)
        (rb_set_usage (+ (rb_usage) bytes))
        (host_tally bytes)
        (rb_table (move! p))))))

(defun lp_rb_storage_valid ((base i64) (bytes i64)) region
  (let* ((entry (lp_mem_find base)))
    (if (and (/= entry (rb_nil)) (= (rb_owner entry) 3)
             (= (rb_start entry) base) (= (- (rb_end entry) base) bytes)
             (<= bytes (rb_usage)))
      entry (rb_null))))

(defun lp_rb_storage_release ((p table) (bytes i64)) i64
  (when (/= p 0)
    (let* ((dumped (with-borrow (v p) (host_dumped v))))
      (when (= dumped 0)
        (let* ((base (with-borrow (v p) (rb_address v)))
               (entry (lp_rb_storage_valid base bytes)))
          (when (= entry (rb_null)) (host_bad_registry))
          (lp_mem_delete entry)
          (rb_set_usage (- (rb_usage) bytes))
          (lp_os_free (rb_untable (move! p)))))))
  0)

(defun lp_hash_table_free_bytes ((p table) (bytes i64)) i64
  (when (or (< bytes 0) (and (= p 0) (/= bytes 0))) (host_bad_registry))
  (lp_rb_storage_release (move! p) bytes)
  (host_tally (- 0 bytes))
  0)

(defun lp_rb_usage_for_gc () i64 (rb_usage))
