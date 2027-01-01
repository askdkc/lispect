; Windows runner for trusted Lispect ARM64 images. The private native-step
; bridge exposes binary reads, instruction records and the execution engine.
(defun bridge ((op i64) (a i64) (b i64)) i64 (unsafe (native-step op a b)))
(defun bad ((reason str)) i64 (error reason) 0)
(defun check-image ((ok bool) (reason str)) unit (unless ok (error reason)))
(defun u32 ((offset i64)) i64 (bridge -1 offset 0))
(defun mach-name ((offset i64) (s str)) bool
  (fold (i 0 16) (ok true)
    (and ok (= (bridge -2 (+ offset i) 0) (if (< i (bytes s)) (byte-at s i) 0)))))
(defun sections ((cmd i64) (len i64) (limit i64) (file-size i64)) i64
  (check-image (>= len 72) "short segment")
  (let ((count (u32 (+ cmd 64))))
    (check-image (<= (+ 72 (* count 80)) len) "invalid section count")
    (fold (i 0 count) (found 0)
      (let ((s (+ cmd 72 (* i 80))))
        (if (and (mach-name s "__lispect") (mach-name (+ s 16) "__TEXT"))
          (let ((offset (u32 (+ s 48))) (n (u32 (+ s 40))))
            (check-image (and (= found 0) (= (u32 (+ s 44)) 0)
                              (> n 4) (<= n 4194304) (= (rem n 4) 0)
                              (>= offset limit) (<= (+ offset n) file-size))
                         "invalid Lispect section")
            (bridge -3 offset n))
          found)))))
(defun mach-program ((file-size i64)) i64
  (check-image (and (>= file-size 32) (= (u32 0) 4277009103)
                    (= (u32 4) 16777228) (= (u32 12) 2))
               "expected a thin Lispect ARM64 executable")
  (let ((limit (+ 32 (u32 20))))
    (check-image (<= limit file-size) "truncated Mach-O")
    (check-image
      (= limit (fold (i 0 (u32 16)) (p 32)
          (check-image (<= (+ p 8) limit) "missing command")
          (let ((len (u32 (+ p 4))))
            (check-image (and (>= len 8) (<= (+ p len) limit)) "bad command size")
            (when (= (u32 p) 25) (sections p len limit file-size))
            (+ p len))))
      "invalid command extent")
    (bridge -4 0 0)))

(defun word ((pc i64)) i64 (bridge -5 pc 0))
(defun bits ((w i64) (start i64) (mask i64)) i64 (logand (shr w start) mask))
(defun signed-field ((w i64) (width i64)) i64
  (shr (shl w (- 64 width)) (- 64 width)))
(defun emit ((op i64) (pc i64) (value i64)) i64
  (bridge op pc value) (+ pc 1))
(defun skip-frame ((w i64)) bool
  ; Host frames are private. Ignore only the encoder's register saves,
  ; restores, frame pointer moves and padding.
  (or (= w 2432697341) (= w 2835436531) (= w 2835504117) (= w 4177533943)
      (= w 4181728247) (= w 2839698421) (= w 2839630835) (= w 2831449085)
      (= w 2432697279) (= w 3573751839) (= w 2847898621) (= w 2831252477)
      (= w 2831242227) (= w 2831244277)
      (= w 1841244136) (= w 1841246186) (= w 1841248236) (= w 1841250286)
      (= w 1824604142) (= w 1824602092) (= w 1824600042) (= w 1824597992)))
(defun literal ((pc i64) (table bool) (count i64)) i64
  (let* ((start (+ pc (if table 2 3))) (jump (word (- start 1)))
         (end (+ (- start 1) (logand jump 67108863))))
    (check-image (and (= (shr jump 26) 5) (> end start) (< end count)) "bad literal span")
    (if table
      (progn
        (check-image (>= (- end start) 256) "short byte table")
        (fold (i 0 256) (unused 0)
          (let ((desc (word (+ start i))))
            (check-image (or (= desc 0)
                             (and (>= (shr desc 8) 1024)
                                  (<= (+ (shr desc 8) (logand desc 255)) (* 4 (- end start)))))
                         "invalid byte table") 0))
        (emit 8 pc end))
      (progn
        (check-image (and (= (word (+ pc 1)) 4177528841) (= (shr (word (- end 1)) 24) 0))
                     "invalid literal string")
        (emit 7 pc end)))
    end))
(defun closure-target ((pc i64)) i64
  (let ((lo (word (+ pc 1))) (hi (word (+ pc 2))) (op (word (+ pc 3))))
    (check-image (and (= (logand lo 4292870175) 3531603977)
                      (= (logand hi 4292870175) 4070572041)
                      (or (= op 3406364771) (= op 2332622947))) "invalid closure relocation")
    (let ((n (+ (bits lo 5 65535) (shl (bits hi 5 65535) 16))))
      (check-image (= (rem n 4) 0) "unaligned closure")
      (emit 9 pc (+ pc (/ n (if (= op 3406364771) -4 4))))
      (+ pc 4))))
(defun predicate ((cc i64)) i64
  (check-image (or (< cc 2) (and (>= cc 10) (<= cc 13))) "unsupported condition")
  cc)
; Decode N:immr:imms once. Each power-of-two lane is a rotated run
; of ones. Testing source bits avoids signed shifts of the high bit.
(defun logical-mask ((w i64)) i64
  (let* ((s (bits w 10 63)) (r (bits w 16 63))
         (sizes (+ (* 64 (bits w 22 1)) (logxor 63 s)))
         (width (fold (i 1 7) (n 0) (if (>= sizes (shl 1 i)) (shl 1 i) n)))
         (lane (- width 1)) (last (logand s lane)))
    (check-image (and (> width 0) (< last lane) (/= (logand w 31) 31))
                 "invalid logical immediate or stack destination")
    (fold (i 0 64) (mask 0)
      (if (<= (logand (+ i r) lane) last) (logior mask (shl 1 i)) mask))))
(defun scalar ((pc i64) (w i64)) i64
  (let ((op (logand w 4292934656)) (kind (logand w 4286578688))
        (shift (bits w 10 63)))
    (cond
      ((= (logand w 4292934687) 3942645791) (emit 20 pc 0)) ; cmp
      ((= w 4043310179) (emit 21 pc 0)) ; subs x3
      ((or (= kind 3531603968) (= kind 4068474880))
       (emit (if (= kind 3531603968) 22 23) pc
             (shl (bits w 5 65535) (* 16 (bits w 21 3))))) ; movz/movk
      ((or (= kind 2432696320) (= kind 3506438144))
       (let ((n (shl (bits w 10 4095) (* 12 (bits w 22 1)))))
         (emit 24 pc (if (= kind 2432696320) n (- n)))))
      ((= (logand w 4292870144) 2600468480)
       (emit (if (= (bits w 15 1) 0) 25 26) pc (bits w 10 31))) ; madd/msub
      ((= (logand w 4294905824) 2594113504) (emit 27 pc (predicate (logxor (bits w 12 15) 1))))
      ((= (logand w 4292873216) 2592079872) (emit 28 pc (predicate (bits w 12 15))))
      ((= (logand w 4290837504) 3544251392) (emit 29 pc (bits w 16 63))) ; lsr
      ((and (= (logand w 4290772992) 3544186880) (= (bits w 16 63) (+ shift 1)))
       (emit 43 pc (- 63 shift))) ; lsl alias of ubfm
      ((= kind 2449473536) (emit 30 pc (logical-mask w)))
      ((= kind 3523215360) (emit 31 pc (logical-mask w)))
      ((= kind 2986344448) (emit 42 pc (logical-mask w)))
      ((= op 2596277248) (emit 32 pc 0)) ; sdiv
      ((= op 2596282368) (emit 33 pc 0))
      ((= op 2596284416) (emit 34 pc 0))
      ((= (logand w 4292870144) 2332033024) (emit 35 pc shift))
      ((= (logand w 4292870144) 3405774848) (emit 36 pc shift))
      ((= (logand w 4292870144) 2315255808) (emit 37 pc shift))
      ((= (logand w 4292870144) 2852126720) (emit 38 pc shift))
      ((= (logand w 4292870144) 3388997632) (emit 39 pc shift))
      (else (bad (cat "unsupported ARM64 word at index " (decimal pc)))))))
(defun lower-word ((pc i64) (count i64)) i64
  (let* ((w (word pc)) (kind (shr w 24)))
    (cond
      ((or (= w 2847702013) (= w 2847888371) (= w 2847890421)) (emit 1 pc 0))
      ((skip-frame w) (emit 2 pc 0))
      ((= w 3596551104) (emit 3 pc 0))
      ((= w 2847868896) (emit 4 pc 0))
      ((= w 2831222752) (emit 5 pc 0))
      ((= w 3408487423)
       (check-image (= (logand (word (- pc 1)) 4292870175) 3531603977) "bad frame extent")
       (emit 6 pc (bits (word (- pc 1)) 5 65535)))
      ((= w 2334745599) (emit 40 pc 0))
      ((or (= w 268435561) (= w 268435522)) (literal pc (= w 268435522) count))
      ((= w 268435459) (closure-target pc))
      ((= (shr w 26) 5) (emit 10 pc (+ pc (signed-field w 26))))
      ((= kind 84) (predicate (logand w 15)) (emit 11 pc (+ pc (signed-field (shr w 5) 19))))
      ((= (logand w 2113929216) 872415232)
       (emit 12 pc (+ pc (signed-field (shr w 5) 19))))
      ((or (= (logand w 4290774015) 4181721840) (= (logand w 4290774015) 4181721744))
       (check-image (= (word (+ pc 1)) 3594453504) "bad service call")
       (emit 13 pc (bits w 10 4095)) (+ pc 2))
      ((= (shr w 26) 37) (emit 14 pc (+ pc (signed-field w 26))))
      ((= w 3594453504)
       (check-image (= (word (- pc 2)) 4181732656) "bad indirect call")
       (emit 15 pc 0))
      ((or (= (logand w 4286578688) 4177526784) (= (logand w 4286578688) 2835349504))
       (let ((pair (= (bits w 28 15) 10)))
         (check-image (/= (bits w 5 31) 31) "unexpected stack access")
         (emit (+ 16 (if pair 2 0) (bits w 22 1)) pc
               (* 8 (if pair (signed-field (shr w 15) 7) (bits w 10 4095))))))
      ((or (= kind 30) (= kind 78) (= kind 79) (= kind 94) (= kind 110) (= kind 111) (= kind 158))
       (emit 41 pc w))
      (else (scalar pc w)))))
(defun translate-image ((count i64)) unit
  (check-image (= (shr (word 0) 26) 5) "missing Lispect entry branch")
  (let ((end (bridge -6 count 0)))
    (check-image (= end (fold (i 1 end) (pc 1)
        (if (= i pc) (lower-word pc count) pc))) "invalid end of program")
    (check-image (= (bridge -7 (logand (word 0) 67108863) end) 0) "execution failed")))
(if (or (= (argc) 0) (= (arg 0) "--help"))
  (print "Usage: Rosetta.exe PROGRAM-ARM64 [ARG ...]")
  (translate-image (mach-program (bridge 0 0 0))))
