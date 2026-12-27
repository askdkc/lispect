; SBCL src/compiler/pack.lisp PACK-GREEDY, SELECT-LOCATION and
; PACK-WIRED-TN. CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. Each component owns its location occupancy
; lists. Interference is queried using LIFE's TN conflict information.
(defun pk-original ((tn node)) node
  (if (ci-has " save save-once specified-save " (ci-kw (at tn 2))) (at tn 15) tn))
(defun pk-stack? ((sc node)) bool (= (ci-kw (at (at sc 3) 2)) "unbounded"))
(defun pk-frame ((ctx node) (base node)) node
  (let ((old (fold (i 0 (size ctx)) (f (missing))
               (if (same-node? (at (at ctx i) 0) base) (at ctx i) f))))
    (if (found old) old
      (let* ((n (pos (at base 3)))
             (slots (fold (i 0 n) (xs (node "slots")) (add xs (ci-nil))))
             (frame (add (two "frame" base slots) (iv-num 0))))
        (push! ctx frame) frame))))
(defun pk-align ((n i64) (alignment i64)) i64
  (logand (+ n (- alignment 1)) (- alignment)))
(defun pk-grow ((s node) (frame node) (end i64)) unit
  (let ((slots (at frame 1)))
    (when (> end (size slots))
      (if (or (/= (ci-kw (at (at frame 0) 2)) "unbounded") (> end 2097152))
        (progn (ci-error s "error" "storage base overflow") (progn0))
        (progn (fold (i (size slots) end) (k 0) (push! slots (ci-nil)) k) (progn0))))))
(defun pk-conflict ((s node) (frame node) (tn node) (sc node) (offset i64)) i64
  (let ((slots (at frame 1)) (end (+ offset (pos (at sc 4)))))
    (fold (i offset end) (hit -1)
      (cond ((>= hit 0) hit) ((or (< i 0) (>= i (size slots))) i)
            (else
             (let ((p (dl-box (at slots i))) (found0 (missing)))
               (while (and (ci-more p) (not (found found0)) (ci-ok s))
                 (when (lf-conflict? s tn (ci-pop p)) (set-tag! found0 "yes")))
               (if (found found0) i -1)))))))
(defun pk-record ((frame node) (tn node) (sc node) (offset i64) (wired bool)) unit
  (let ((slots (at frame 1)))
    (fold (i offset (+ offset (pos (at sc 4)))) (k 0)
      (set-at! slots i (dl-pair tn (at slots i))) k)
    (when (and wired (not (pk-stack? sc)))
      (set-at! frame 2 (iv-num (logior (pos (at frame 2)) (shl 1 offset)))))))
(defun pk-member? ((mask i64) (i i64)) bool
  (and (>= i 0) (< i 32) (/= (logand mask (shl 1 i)) 0)))
(defun pk-try-mask ((s node) (frame node) (tn node) (sc node) (mask i64)) i64
  (fold (i 0 32) (posn -1)
    (if (and (< posn 0) (pk-member? mask i) (= (rem i (pos (at sc 16))) 0)
             (< (pk-conflict s frame tn sc i) 0)) i posn)))
(defun pk-select ((s node) (frame node) (tn node) (sc node) (reserved bool)) i64
  (if (pk-stack? sc)
    (let ((n (size (at frame 1))) (width (pos (at sc 4))) (align (pos (at sc 16)))
          (p (iv-num 0)) (posn (iv-num -1)))
      (while (and (< (pos posn) 0) (<= (+ (pos p) width) n) (ci-budget s))
        (let ((hit (pk-conflict s frame tn sc (pos p))))
          (if (< hit 0) (move posn (pos p)) (move p (pk-align (+ hit 1) align)))))
      (pos posn))
    (let* ((locations (pos (at sc 5))) (reserve (pos (at sc 17)))
           (wired (logand (pos (at frame 2)) (logxor reserve -1)))
           (first (pk-try-mask s frame tn sc (logand locations (logxor wired -1)))))
      (if (>= first 0) first
        (let ((other (pk-try-mask s frame tn sc (logand locations wired))))
          (if (and (< other 0) reserved) (pk-try-mask s frame tn sc reserve) other))))))
(defun pk-target ((s node) (frame node) (tn node) (sc node) (target node)) i64
  (if (not (and (tn-valid? target) (not (same-node? target tn)) (integer? (get target 17))
                (not (ci-null (at target 16))))) -1
    (let ((other (at target 16)) (loc (pos (at target 17))))
      (if (and (same-node? (at other 3) (at sc 3)) (= (get other 4) (get sc 4))
               (or (pk-stack? sc) (pk-member? (pos (at sc 5)) loc))
               (= (rem loc (pos (at sc 16))) 0) (< (pk-conflict s frame tn sc loc) 0)) loc -1))))
(defun pk-preferred ((s node) (frame node) (tn node) (sc node)) i64
  (fold (i 7 9) (offset -1)
    (let ((p (dl-box (at tn i))) (choice (iv-num offset)))
      (while (and (< (pos choice) 0) (tn-ref? (at p 0)) (ci-budget s))
        (let* ((ref (at p 0)) (other (at ref 8)))
          (when (tn-ref? other) (move choice (pk-target s frame tn sc (at other 1))))
          (set-at! p 0 (at ref 3))))
      (pos choice))))
(defun pk-wired ((s node) (ctx node) (tn node)) unit
  (let ((sc (at tn 16)) (off (at tn 17)))
    (if (or (ci-null sc) (not (integer? (tag off))) (< (pos off) 0))
      (progn (ci-type-error s "invalid wired location") (progn0))
      (let ((frame (pk-frame ctx (at sc 3))) (original (pk-original tn)))
        (pk-grow s frame (+ (pos off) (pos (at sc 4))))
        (when (ci-ok s)
          (if (>= (pk-conflict s frame original sc (pos off)) 0)
            (progn (ci-error s "error" "wired location conflict") (progn0))
            (pk-record frame original sc (pos off) true)))))))
(defun pk-allocate ((s node) (ctx node) (tn node) (restricted bool) (allow-stack bool)) bool
  (let* ((original (pk-original tn)) (first (at tn 16))
         (choices (dl-box (if restricted (ci-one first) (dl-pair first (at first 7))))))
    (while (and (ci-null (at tn 17)) (ci-more choices) (ci-budget s))
      (let* ((sc (ci-pop choices)) (frame (pk-frame ctx (at sc 3))) (stack (pk-stack? sc)))
        (when (and (or allow-stack (not stack))
                   (or restricted (not (dl-truth (at sc 9))) (>= (pos (at tn 18)) 0)))
          (let* ((target (pk-preferred s frame original sc))
                 (offset (if (>= target 0) target (pk-select s frame original sc restricted)))
                 (loc (if (and stack (< offset 0)) (pk-align (size (at frame 1)) (pos (at sc 16))) offset)))
            (when (and (ci-ok s) (>= loc 0))
              (pk-grow s frame (+ loc (pos (at sc 4))))
              (when (ci-ok s)
                (pk-record frame original sc loc false) (set-at! tn 16 sc) (set-at! tn 17 (iv-num loc))))))))
    (not (ci-null (at tn 17)))))
