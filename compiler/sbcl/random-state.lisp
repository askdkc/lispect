; SBCL 2.6.11 src/code/random.lisp and src/code/target-random.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; MT19937 by Makoto Matsumoto and Takuji Nishimura, ACM TOMACS 8 (1998).
; The read-only STATE slot holds a mutable simple UB32 vector. Its first
; three words are the two twist constants and the next untempered index.
(defun mt-vector () node
  (two "array" (one "vector" (iv-num 627))
       (one "(unsigned-byte 32)" (sb-packed-raw 173 627 0 0))))
(defun mt-state ((vector node)) node (two "struct" (node "random-state") vector))
(defun mt-state? ((x node)) bool
  (and (= (tag x) "struct") (= (size x) 2) (= (get x 0) "random-state")))
(defun mt-storage ((state node)) node (sa-raw-data (at state 1)))
(defun mt-copy ((state node)) node
  (let* ((src (mt-storage state)) (v (mt-vector)) (dest (sa-raw-data v)))
    (fold (i 0 627) (k 0) (sb-lane-set-raw dest i (sb-lane-get-raw src i)) 0)
    (mt-state v)))
(defun mt-low ((x i64)) i64 (logand x 4294967295))
(defun mt-mix ((word i64) (scale i64)) i64
  (* scale (logxor word (shr word 30))))
(defun mt-init ((vector node) (seed i64)) node
  (let ((data (sa-raw-data vector)))
    (sb-lane-set-raw data 0 0)
    (sb-lane-set-raw data 1 2567483615)
    (sb-lane-set-raw data 2 624)
    (sb-lane-set-raw data 3 seed)
    (fold (i 1 624) (prev seed)
      (let ((word (mt-low (+ (mt-mix prev 1812433253) i))))
        (sb-lane-set-raw data (+ 3 i) word) word))
    vector))
(defun mt-seed ((seed i64)) node (mt-state (mt-init (mt-vector) seed)))
(defun mt-key-step ((data node) (i i64) (scale i64) (term i64)) i64
  (let* ((p (+ 3 i)) (mixed (mt-mix (sb-lane-get-raw data (- p 1)) scale))
         (word (mt-low (+ (logxor (sb-lane-get-raw data p) mixed) term))))
    (sb-lane-set-raw data p word)
    (if (= i 623) (progn (sb-lane-set-raw data 3 word) 1) (+ i 1))))
(defun mt-key-seed ((len i64) (word (fn (i64) i64))) node
  (let* ((state (mt-seed 19650218)) (data (mt-storage state))
         (next (fold (k 0 (dt-max 624 len)) (i 1)
                 (let ((j (rem k len)))
                   (mt-key-step data i 1664525 (+ (funcall word j) j))))))
    (fold (k 0 623) (i next) (mt-key-step data i 1566083941 (- i)))
    (sb-lane-set-raw data 3 2147483648)
    state))
(defun mt-byte-seed ((len i64) (octet (fn (i64) i64))) node
  (mt-key-seed (/ (+ len 3) 4)
    (lambda ((j i64)) i64
      (let ((start (* j 4)))
        (fold (i 0 (dt-min 4 (- len start))) (v 0)
          (logior v (shl (funcall octet (+ start i)) (* i 8))))))))
; The wraparound references already updated words. In particular, the
; final combination uses word 3 after the first twist, not its old value.
(defun mt-update ((data node)) unit
  (fold (i 3 627) (k 0)
    (let* ((next (if (= i 626) 3 (+ i 1))) (ahead (if (< i 230) (+ i 397) (- i 227)))
           (y (logior (logand (sb-lane-get-raw data i) 2147483648)
                      (logand (sb-lane-get-raw data next) 2147483647))))
      (sb-lane-set-raw data i (logxor (sb-lane-get-raw data ahead)
                              (logxor (shr y 1) (sb-lane-get-raw data (logand y 1))))) 0))
  (progn0))
(defun mt-temper ((word i64)) i64
  (let* ((a (logxor word (shr word 11))) (b (logxor a (logand (shl a 7) 2636928640)))
         (c (logxor b (logand (shl b 15) 4022730752))))
    (logxor c (shr c 18))))
(defun mt-chunk ((state node)) i64
  (let* ((data (mt-storage state)) (cursor (sb-lane-get-raw data 2))
         (k (if (>= cursor 624) (progn (mt-update data) 0) cursor)))
    (sb-lane-set-raw data 2 (+ k 1))
    (mt-temper (sb-lane-get-raw data (+ 3 k)))))
(defun mt-big-chunk ((state node)) i64
  (let ((hi (mt-chunk state))) (cn-join-words hi (mt-chunk state))))
