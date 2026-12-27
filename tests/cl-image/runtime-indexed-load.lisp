; Exact typed syntax receives a leaf load. Other expressions must retain
; the generic emitter, including effects before the load.
(defun indexed_probe ((base i64) (offset i64)) i64 (ld (+ base offset)))
(defun indexed_swapped ((base i64) (offset i64)) i64 (ld (+ offset base)))
(defun indexed_constant ((base i64) (offset i64)) i64 (ld (+ base 8)))
(defun indexed_narrow ((base i64) (offset i64)) i64 (ld32 (+ base offset)))
(defun indexed_effect ((base i64) (offset i64)) i64 (st base 0) (ld (+ base offset)))
(defun indexed_caller ((base i64) (offset i64)) i64
  (indexed_probe base offset))
(defun indexed_checked ((base i64) (offset i64)) i64
  (indexed_effect base offset))
