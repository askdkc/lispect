; The mark stack is shared by nested GC visitors. An entry owns no
; objects: it stores a tagged value or a borrowed range of Lisp words.
; No entry reference may survive growth or a call to the visitor.

(defun lp_mark_stack_empty_p () i64
  (if (= (gc_depth) 0) 1 0))

(defun lp_grow_mark_stack () i64
  (let* ((size (gc_size)) (inc (if (= size 0) 8192 1))
         (next (host_capacity size inc -1 16)))
    (when (/= (gc_depth) size) (host_bad_stack))
    (when (<= next size) (host_oom -1))
    (let* ((storage (lp_xrealloc (gc_take_buffer) (* next 16))))
      (gc_install (move! storage) next)))
  0)

(defun lp_mark_push ((value0 i64) (count i64)) i64
  (let* ((sp (gc_depth)))
    (when (= sp (gc_size)) (lp_grow_mark_stack))
    (let* ((entry (gc_slot sp)))
      (gc_set_count entry count)
      (gc_set_value entry value0))
    (gc_set_depth (+ sp 1)))
  0)

(defun lp_mark_stack_push_value ((value0 i64)) i64
  (lp_mark_push value0 0))

(defun lp_mark_stack_push_values ((values i64) (n i64)) i64
  (when (/= n 0)
    (when (or (<= values 0) (< n 0) (/= (logand values 7) 0)
              (> n (shr (- 9223372036854775807 values) 3)))
      (host_bad_stack))
    (lp_mark_push values n))
  0)

(defun lp_mark_stack_pop () i64
  ; gc_slot checks index < capacity with an unsigned comparison, so
  ; popping an empty stack fails before any memory access.
  (let* ((index (- (gc_depth) 1)) (entry (gc_slot index))
         (n (gc_count entry)))
    (if (= n 0)
      (let* ((v (gc_value entry)))
        (gc_finish entry index)
        v)
      (progn
        (when (or (< n 0) (= (gc_value entry) 0)) (host_bad_stack))
        (when (>= n 16)
          (let* ((first (gc_load_word entry)))
            (when (or (= (logand first 3) 2) (= first 0) (= first 7))
              (gc_skip entry))))
        (let* ((left (gc_count entry)) (ptr (gc_value entry)))
          (when (or (<= left 0) (> left n)) (host_bad_stack))
          (let* ((v (gc_load_word entry)))
            (if (= left 1)
              (gc_finish entry index)
              (progn (gc_set_value entry (+ ptr 8))
                     (gc_set_count entry (- left 1))))
            v))))))

(defun lp_process_mark_stack ((base i64)) i64
  (when (or (< base 0) (> base (gc_depth))) (host_bad_stack))
  (while (> (gc_depth) base)
    (gc_visit (lp_mark_stack_pop)))
  (when (/= base (gc_depth)) (host_bad_stack))
  0)

(defun lp_mark_object ((value0 i64)) i64
  (let* ((base (gc_depth)))
    ; The first value is already in hand. Only its descendants need
    ; stack space. A nested mark must preserve the caller's depth.
    (gc_visit value0)
    (unless (= (gc_depth) base) (lp_process_mark_stack base))
    0))

(defun lp_mark_objects ((values i64) (n i64)) i64
  (let* ((base (gc_depth)))
    (lp_mark_stack_push_values values n)
    (lp_process_mark_stack base)))
