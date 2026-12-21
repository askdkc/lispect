; Every descriptor argument must be updated after a move. The ordinary
; ABI can leave copies on SP because its heap is nonmoving. This private
; ABI stages arguments in the same precise root arena as the caller.
(defun sb-service ((f node) (name str)) unit
  (let* ((table (at (at (at f 0) 6) 0))
         (id (fold (i 0 (size table)) (k -1) (if (= (get table i) name) i k))))
    (require (>= id 0) name) (arm-service f id)))
(defun arm-args ((f node) (vs node)) i64
  (let ((n (size vs)))
    (if (= n 0) (arm-imm f 1 0)
      (progn
        (arm-imm f 0 n) (sb-service f "sb_enter_args") (arm-add f 1 0 0)
        (fold (i 0 n) (k 0)
          (arm-add f 0 1 (* i 24)) (arm-copy-to f 0 (get vs i)) 0)
        (progn0))) n))
