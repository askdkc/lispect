; Integer mask indices and numerical SDPA are separate checks. With no
; arguments run the self-contained suite. The optional driver supplies
; paired performance samples and raw IEEE words for an external oracle.
(defun document ((i i64) (n i64) (layout i64)) i64
  (cond ((= layout 0) 0)
        ((= layout 1) (/ i (+ (/ n 3) 1)))
        ((= layout 2) (rem i 2))
        ((= layout 3) (if (< i 2) -9223372036854775808 9223372036854775807))
        (else (* (rem i 2) 4294967296))))

(defun documents ((b i64) (n i64) (layout i64)) list
  (fold (j 0 (* b n)) (ids nil)
    (cons (document (rem (- (* b n) (+ j 1)) n) n layout) ids)))

(defun visible ((i i64) (j i64) (n i64) (w i64) (layout i64)) bool
  (and (<= j i) (< (- i j) w) (= (document i n layout) (document j n layout))))

(defun check-mask ((b i64) (n i64) (w i64) (layout i64)) i64
  (let ((mask (mx-window-mask b n w (documents b n layout))))
    (assert (and (= (mx-dim mask 0) b) (= (mx-dim mask 1) 1)
                 (= (mx-dim mask 2) n) (= (mx-dim mask 3) n)))
    (fold (p 0 (* b n n)) (count 0)
      (let ((i (rem (/ p n) n)) (j (rem p n)))
        (assert (= (mx-item mask p) (if (visible i j n w layout) 1 0)))
        (+ count 1)))))

(defun dense ((b i64) (q i64) (n i64) (w i64) (mode i64) (offset i64) (kind i64)) node
  (let* ((len (* b q n)) (buf (mx-buffer (if (= kind 2) "f32" "u8") len)))
    (fold (p 0 len) (s 0)
      (let ((i (+ (rem (/ p n) q) offset)) (j (rem p n)))
        (if (= kind 2)
          (mx-store! buf p (- (rem (+ i j) 5) 2) 16)
          (mx-store! buf p (if (or (= kind 1) (not (visible i j n w mode))) 1 0) 1))
        s))
    (let ((matrix (mx-array buf (list b 1 q n))))
      (if (= kind 2) matrix (mx-is-zero matrix)))))

(defun values ((b i64) (n i64) (d i64) (seed i64) (dtype str)) node
  (let* ((len (* b n d)) (buf (mx-buffer dtype len)))
    (fold (i 0 len) (k 0)
      (mx-store! buf i (- (rem (+ (* 443 seed) (* i (+ seed 13)) (* i i 7)) 61) 30) 64)
      k)
    (mx-array buf (list b 1 n d))))

(defun sync ((x node)) unit
  (let ((batch (node "")))
    (push! batch (share x))
    (mx-submit x)
    (mx-eval batch)))

(defun eligible ((q i64) (n i64) (w i64) (offset i64) (kind i64) (scale i64) (d i64)) bool
  (and (= q n) (> w 0) (= offset 0) (= kind 0) (= scale d)))

(defun audit ((b i64) (q i64) (n i64) (d i64) (w i64) (mode i64)
              (offset i64) (kind i64) (scale i64) (dtype str) (show bool)) unit
  (let* ((x (values b q d 1 dtype)) (k (values b n d 2 dtype)) (v (values b n d 3 dtype))
         (normal (dense b q n w mode offset kind))
         (ok (eligible q n w offset kind scale d))
         (mask (if ok (mx-window-mask b n w (documents b n mode)) (share normal)))
         (a (mx-contiguous (mx-masked-sdpa x k v scale normal)))
         (z (mx-contiguous (mx-masked-sdpa x k v scale mask))))
    (sync a) (sync z)
    (assert (and (= (mx-dim z 0) b) (= (mx-dim z 1) 1) (= (mx-dim z 2) q) (= (mx-dim z 3) d)))
    (when show (print (if ok "window-mask" "explicit-mask")))
    (fold (i 0 (* b q d)) (s 0)
      (let ((bits (mx-float-bits z i)))
        (assert (= bits (mx-float-bits a i)))
        (when show (print bits)) s))
    ; Audit the independent compiled control before timing it. A
    ; different reduction order is not automatically interchangeable.
    (when show
      (let* ((worker (lambda ((queries node)) node (mx-masked-sdpa queries k v scale normal)))
             (compiled (mx-contiguous (mx-compiled worker x))))
        (sync compiled)
        (print (fold (i 0 (* b q d)) (different 0)
                 (+ different (if (= (mx-float-bits a i) (mx-float-bits compiled i)) 0 1))))))))

(defun accurate ((b i64) (n i64) (d i64) (w i64) (mode i64)
                 (heads i64) (kv i64) (backend str) (show bool)) unit
  (let* ((q (mx-reshape (values (* b heads) n d 1 "f32") (list b heads n d)))
         (k (mx-reshape (values (* b kv) n d 2 "f32") (list b kv n d)))
         (v (mx-reshape (values (* b kv) n d 3 "f32") (list b kv n d)))
         (out (mx-contiguous (mx-window-sdpa-f32 q k v d w (documents b n mode) backend))))
    (sync out)
    (assert (and (= (mx-dim out 0) b) (= (mx-dim out 1) heads)
                 (= (mx-dim out 2) n) (= (mx-dim out 3) d)))
    (when show
      (print backend)
      (fold (i 0 (* b heads n d)) (s 0) (print (mx-float-bits out i)) s)
      (assert true))))

(defun single ((q node) (k node) (v node) (scale i64) (prepared node) (worker (fn (node) node))
               (which i64) (b i64) (n i64) (w i64) (layout i64) (ids list)) node
  (cond ((= which 0) (mx-masked-sdpa q k v scale prepared))
        ((= which 1) (mx-compiled worker q))
        ((= which 2) (mx-masked-sdpa q k v scale (dense b n n w layout 0 0)))
        ((= which 3) (mx-masked-sdpa q k v scale (mx-window-mask b n w ids)))
        (else (mx-window-sdpa-f32 q k v scale w ids (if (= which 4) "mlx" "metal")))))

(defun measure ((b i64) (queries i64) (n i64) (d i64) (w i64) (layout i64)
                (dtype str) (rounds i64) (reps i64)) unit
  (let* ((q (values b queries d 1 dtype)) (k (values b n d 2 dtype)) (v (values b n d 3 dtype))
         (ids (documents b n layout)) (count (* b queries d)) (dest (mx-buffer "f32" count))
         (mask (dense b queries n w layout (- n queries) 0))
         (key (share k)) (value (share v)) (fixed (share mask))
         (worker (lambda ((x node)) node (mx-masked-sdpa x key value d fixed)))
         (modes (if (= queries n) (if (= dtype "f32") 6 4) 2)))
    (sync q) (sync k) (sync v) (sync mask)
    (fold (round 0 (+ 1 rounds)) (s 0)
      (fold (slot 0 modes) (t 0)
        (let* ((order (if (= (rem round 2) 0) slot (- modes (+ 1 slot))))
               (which (rem (+ order (/ round 2)) modes)))
          (gc)
          (mx-reset-peak!)
          (let ((active (mx-active-bytes)) (start (clock-us)))
            (fold (rep 0 (if (= round 0) 1 reps)) (last 0)
              (let ((answer (mx-contiguous (single q k v d mask worker which b n w layout ids))))
                (sync answer)
                (mx-copy! dest 0 answer 0 count) last))
            (let ((dt (- (clock-us) start)) (peak (mx-peak-bytes)))
              (print which) (print dt) (print active) (print peak)))
          t))
      s)
    (assert true)))

(defun constant ((n i64) (v i64)) node
  (let ((buf (mx-buffer "f32" n)))
    (fold (i 0 n) (s 0) (mx-store! buf i v 1) s)
    (mx-array buf (list n))))

; Nonfinite values must not affect rows in other documents. Include
; IDs with equal low 32 bits. The last two IDs reappear within W.
(defun boundary ((backend str)) unit
  (let* ((z (mx-reshape (constant 1 0) '(1 1)))
         (a (mx-reshape (constant 1 9000000000000000000) '(1 1)))
         (b (mx-addmm z a a))
         (inf (mx-addmm z b b))
         (neg (mx-divide inf -1 1))
         (nan (mx-add inf neg))
         (one (mx-reshape (constant 32 1) '(1 1 1 32)))
         (parts (node ""))
         (v (progn
              (push! parts (share one))
              (push! parts (mx-broadcast (mx-reshape inf '(1 1 1 1)) '(1 1 1 32)))
              (push! parts (mx-broadcast (mx-reshape neg '(1 1 1 1)) '(1 1 1 32)))
              (push! parts (mx-broadcast (mx-reshape nan '(1 1 1 1)) '(1 1 1 32)))
              (push! parts (share one))
              (mx-concat parts 2)))
         (q (mx-reshape (constant 160 0) '(1 1 5 32)))
         (out (mx-contiguous (mx-window-sdpa-f32 q q v 32 5 '(0 4294967296 2 3 0) backend))))
    (sync out)
    (assert (= (mx-float-bits out 0) 1065353216))
    (assert (= (mx-float-bits out 32) 2139095040))
    (assert (= (mx-float-bits out 64) 4286578688))
    (assert (> (logand (mx-float-bits out 96) 2147483647) 2139095040))
    (assert (= (mx-float-bits out 128) 1065353216))))

(defun suite () unit
  (let* ((lengths '(1 2 7 31 32 33 127 128 129 512))
         (total (fold (j 0 10) (sum 0)
           (let ((n (car (fold (p 0 j) (tail lengths) (cdr tail)))))
             (fold (b 0 2) (s sum)
               (fold (kind 0 3) (r s)
                 (fold (k 0 4) (count r)
                   (+ count (check-mask (if (= b 0) 1 4) n
                       (cond ((= k 0) 1) ((= k 1) 2) ((= k 2) n) (else (+ n 1))) kind)))))))))
    (print total))
  (assert (= (check-mask 1 3 3 2) 9))
  (assert (= (check-mask 1 4 9223372036854775807 3) 16))
  (let ((mask (mx-window-mask 2 3 3 '(0 1 0 8 8 8))))
    (assert (and (= (mx-item mask 6) 1) (= (mx-item mask 7) 0)
                 (= (mx-item mask 8) 1) (= (mx-item mask 16) 1))))
  (audit 1 7 7 32 3 2 0 0 32 "f32" false)
  (audit 4 31 31 32 9 1 0 0 32 "f16" false)
  (audit 1 1 31 32 9 1 30 0 32 "f32" false)
  (audit 1 7 7 32 3 2 0 1 32 "f32" false)
  (audit 1 7 7 32 3 2 0 2 32 "f32" false)
  (audit 1 7 7 32 3 2 0 0 64 "f32" false)
  (accurate 2 7 32 5 2 4 2 "metal" false)
  (accurate 2 7 32 5 2 4 2 "mlx" false)
  (boundary "mlx") (boundary "metal")
  (print "OK"))

(mlx-configure 67108864 536870912)
(cond ((= (argc) 0) (suite))
      ((= (arg 0) "reject")
       (sync (mx-window-mask (arg-int 1) (arg-int 2) (arg-int 3) '(1 2))))
      ((= (arg 0) "audit")
       (audit (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4) (arg-int 5)
              (arg-int 6) (arg-int 7) (arg-int 8) (arg-int 9) (arg 10) true))
      ((= (arg 0) "f32")
       (accurate (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4)
                 (arg-int 5) (arg-int 6) (arg-int 7) (arg 8) true))
      ((= (arg 0) "time")
       (measure (arg-int 1) (arg-int 2) (arg-int 3) (arg-int 4) (arg-int 5) (arg-int 6)
                (arg 7) (arg-int 8) (arg-int 9)))
      (else (error "expected audit or time")))
