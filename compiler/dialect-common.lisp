; Runtime shared by the two standalone dialects. A result packet carries
; zero or several CL values. Ordinary single values need no wrapper.
(defun dl-primary ((v node)) node
  (if (= (tag v) "values") (if (= (size v) 0) (node "nil") (at v 0)) v))
(defun dl-values ((v node)) node
  (if (= (tag v) "values") v (dl-append (node "values") v)))
(defun dl-get ((args node) (i i64)) node
  (if (< i (size args)) (at args i) (node "nil")))
(defun dl-pack ((out node) (xs node)) node
  (let ((p (dl-box xs)))
    (while (dl-truth (at p 0))
      (push! out (dl-part (at p 0) 0))
      (dl-store p (dl-part (at p 0) 1))) out))
(defun dl-suffix ((args node) (start i64)) node
  (fold (i start (size args)) (tail (node "nil"))
    (dl-pair (at args (- (- (size args) 1) (- i start))) tail)))
(defun dl-packet-append ((out node) (v node)) node
  (if (= (tag v) "values")
    (fold (i 0 (size v)) (args out) (dl-append args (at v i)))
    (dl-append out v)))
(defun dl-require-arity ((args node) (lo i64) (hi i64)) unit
  (when (or (< (size args) lo) (and (>= hi 0) (> (size args) hi)))
    (error "E_ARITY: wrong number of arguments")))
(defun dl-key-index ((args node) (start i64) (key str)) i64
  (fold (j 0 (/ (- (size args) start) 2)) (found-index -1)
    (let* ((i (+ start (* 2 j))) (k (at args i)))
      (if (and (< found-index 0) (= (tag k) "sym") (= (tag (at k 0)) key)) (+ i 1) found-index))))
(defun dl-keys ((args node) (start i64) (keys node) (allow bool)) unit
  (when (> (size args) start)
    (unless (= 0 (rem (- (size args) start) 2)) (error "E_ARITY: unpaired keyword"))
    (let ((a (dl-key-index args start ":ALLOW-OTHER-KEYS")))
      (unless (or allow (and (>= a 0) (dl-truth (at args a))))
        (fold (j 0 (/ (- (size args) start) 2)) (n 0)
          (let ((k (at args (+ start (* j 2)))))
            (unless (and (= (tag k) "sym")
                         (or (= (tag (at k 0)) ":ALLOW-OTHER-KEYS")
                             (fold (i 0 (size keys)) (ok false)
                               (or ok (= (tag (at keys i)) (tag (at k 0)))))))
              (error "E_ARITY: unknown keyword")) 0))))))
(defun dl-rplac ((pair node) (index i64) (value node)) node
  (unless (= (tag pair) "pair") (error "expected cons"))
  (set-at! pair index value) pair)
(defun dl-copy-tree ((v node)) node
  (if (= (tag v) "pair") (dl-pair (dl-copy-tree (at v 0)) (dl-copy-tree (at v 1))) v))
(defun dl-nthcdr ((n node) (xs node)) node
  (let ((p (dl-box xs)) (i (node "0")))
    (when (dl-neg? (dl-number n)) (error "negative list index"))
    (while (and (dl-truth (at p 0)) (< (dl-cmp i n) 0))
      (dl-store p (dl-part (at p 0) 1))
      (set-tag! i (decimal (+ 1 (integer (tag i))))))
    (at p 0)))
(defun dl-member ((item node) (xs node) (test str) (assoc bool)) node
  (let ((p (dl-box xs)) (answer (dl-box (node "nil"))))
    (while (and (dl-truth (at p 0)) (not (dl-truth (at answer 0))))
      (let* ((v (dl-part (at p 0) 0)) (k (if assoc (dl-part v 0) (share v))))
        (when (and (or (not assoc) (dl-truth v))
                   (if (= test "equal") (dl-equal item k) (dl-eq item k)))
          (dl-store answer (if assoc v (at p 0))))
        (dl-store p (dl-part (at p 0) 1))))
    (at answer 0)))
(defun dl-vector ((args node)) node
  (fold (i 0 (size args)) (out (node "vector")) (dl-append out (at args i))))
(defun dl-make-vector ((n node) (v node)) node
  (let ((len (integer (dl-number n))))
    (when (< len 0) (error "negative vector length"))
    (fold (i 0 len) (out (node "vector")) (dl-append out v))))
(defun dl-index ((v node) (i node)) i64
  (let ((k (integer (dl-number i))))
    (unless (and (or (= (tag v) "vector") (= (tag v) "bits")) (<= 0 k) (< k (size v))) (error "invalid vector access")) k))
(defun dl-aset ((v node) (index node) (item node)) node
  (when (and (= (tag v) "bits") (not (or (= (tag item) "0") (= (tag item) "1")))) (error "expected bit"))
  (set-at! v (dl-index v index) (share item)) item)
(defun dl-aref ((v node) (index node)) node (at v (dl-index v index)))
(defun dl-elt ((v node) (index node)) node
  (if (= (tag v) "vector") (dl-aref v index) (dl-nth index v)))
(defun dl-reduce ((xs node) (step (fn (node node) node)) (init node) (supplied bool)) node
  (let* ((args (if (= (tag xs) "vector") xs (dl-pack (node "args") xs)))
         (first (if supplied 0 1)))
    (when (and (not supplied) (= (size args) 0)) (error "empty reduction without initial value"))
    (fold (i first (size args)) (acc (if supplied init (at args 0)))
      (dl-primary (funcall step acc (at args i))))))

; Exact signed quotient and remainder. The long-division path keeps the
; partial remainder smaller than ten times the divisor (at most 9 steps).
(defun dl-divmod ((x node) (y node)) node
  (let* ((a (dl-number x)) (b (dl-number y)) (u (dl-mag a)) (v (dl-mag b)))
    (when (= b "0") (error "division by zero"))
    (cond
      ((= b "1") (dl-pair x (node "0")))
      ((= b "-1") (dl-pair (dl-neg x) (node "0")))
      ((and (integer? a) (integer? b))
       (dl-pair (node (decimal (/ (integer a) (integer b)))) (node (decimal (rem (integer a) (integer b))))))
      ((< (dl-mag-cmp u v) 0) (dl-pair (node "0") x))
      (else
      (let* ((start (- (bytes v) 1)) (r (node (if (= start 0) "0" (slice u 0 start))))
             (q (fold (i start (bytes u)) (digits "")
                  (let ((d (node "0")) (next (slice u i (+ 1 i))))
                    (set-tag! r (if (= (tag r) "0") next (cat (tag r) next)))
                    (while (>= (dl-mag-cmp (tag r) v) 0)
                      (set-tag! r (dl-combine (tag r) v -1))
                      (set-tag! d (decimal (+ 1 (integer (tag d))))))
                    (if (and (= digits "") (= (tag d) "0")) "" (cat digits (tag d)))))))
        (dl-pair (node (dl-sign (if (= q "") "0" q) (/= (dl-neg? a) (dl-neg? b))))
                 (node (dl-sign (tag r) (dl-neg? a)))))))))
; Switch to machine remainders as soon as both magnitudes fit.
(defun dl-gcd-int ((a i64) (b i64)) i64
  (if (= b 0) a (dl-gcd-int b (rem a b))))
; Batch Euclidean steps using leading digits. Every matrix step swaps
; rows and subtracts a multiple of the new first row, preserving the GCD
; even if the estimated quotient differs from the full-width quotient.
; Accept a batch only if both absolute values strictly decrease.
(defun dl-gcd-combine ((x str) (y str) (a i64) (b i64)) str
  (let ((u (dl-combine "0" x (if (< a 0) (- a) a)))
        (v (dl-combine "0" y (if (< b 0) (- b) b))))
    (if (< (dl-mag-cmp u v) 0) (dl-combine v u -1) (dl-combine u v -1))))
(defun dl-gcd-steps ((pair node) (x i64) (y i64) (a i64) (b i64) (c i64) (d i64)) bool
  (let ((q (if (= y 0) 0 (/ x y))))
    (if (and (> q 0) (<= q 100000000)
             (<= -100000000 (- a (* q c))) (<= (- a (* q c)) 100000000)
             (<= -100000000 (- b (* q d))) (<= (- b (* q d)) 100000000))
      (dl-gcd-steps pair y (rem x y) c d (- a (* q c)) (- b (* q d)))
      (and (/= a 0) (/= b 0)
        (let* ((u (tag (at pair 0))) (v (tag (at pair 1))) (r (dl-gcd-combine u v a b))
               (s (dl-gcd-combine u v c d)) (order (dl-mag-cmp r s))
               (high (if (< order 0) s r)) (low (if (< order 0) r s)))
          (and (< (dl-mag-cmp high u) 0) (< (dl-mag-cmp low v) 0)
            (progn (set-at! pair 0 (node high)) (set-at! pair 1 (node low)) true)))))))
(defun dl-gcd-batch ((pair node)) bool
  (let* ((u (tag (at pair 0))) (v (tag (at pair 1))) (n (- (bytes v) (- (bytes u) 17))))
    (and (>= (bytes u) 19) (<= 10 n) (<= n 17)
      (dl-gcd-steps pair (integer (slice u 0 17)) (integer (slice v 0 n)) 1 0 0 1))))
(defun dl-gcd ((x node) (y node)) node
  (let ((p (dl-pair (node (dl-mag (dl-number x))) (node (dl-mag (dl-number y))))))
    (while (and (/= (tag (at p 1)) "0")
                (not (and (integer? (tag (at p 0))) (integer? (tag (at p 1))))))
      (unless (dl-gcd-batch p)
        (let ((r (at (dl-divmod (at p 0) (at p 1)) 1)))
          (set-at! p 0 (at p 1)) (set-at! p 1 r))))
    (if (= (tag (at p 1)) "0") (at p 0)
      (node (decimal (dl-gcd-int (integer (tag (at p 0))) (integer (tag (at p 1)))))))))
(defun dl-lcm ((x node) (y node)) node
  (if (or (= (dl-number x) "0") (= (dl-number y) "0")) (node "0")
    (node (dl-mag (tag (dl-mul (at (dl-divmod x (dl-gcd x y)) 0) y))))))
(defun dl-rational? ((v node)) bool (or (dl-number? v) (= (tag v) "ratio")))
(defun dl-num ((v node)) node
  (cond ((dl-float? v) (dl-num (at v 0))) ((= (tag v) "ratio") (at v 0)) (else (dl-number v) v)))
(defun dl-den ((v node)) node
  (cond ((dl-float? v) (dl-den (at v 0))) ((= (tag v) "ratio") (at v 1)) (else (dl-number v) (node "1"))))
(defun dl-ratio ((n node) (d node)) node
  (when (= (dl-number d) "0") (error "division by zero"))
  (if (= (tag d) "1") n
    (let* ((g (dl-gcd n d)) (a (at (dl-divmod n g) 0)) (b (at (dl-divmod d g) 0))
           (top (if (dl-neg? (tag b)) (dl-neg a) a)) (bottom (node (dl-mag (tag b)))))
      (if (= (tag bottom) "1") top (dl-append (dl-append (node "ratio") top) bottom)))))
(defun dl-qcmp ((x node) (y node)) i64
  (if (and (dl-number? x) (dl-number? y)) (dl-cmp x y)
    (let ((a (dl-num x)) (b (dl-den x)) (c (dl-num y)) (d (dl-den y)))
      (if (= (tag b) (tag d)) (dl-cmp a c)
        (dl-cmp (dl-mul a d) (dl-mul c b))))))
(defun dl-exact-op ((x node) (y node) (op str)) node
  (cond
    ((= op "min") (if (<= (dl-qcmp x y) 0) x y))
    ((= op "max") (if (>= (dl-qcmp x y) 0) x y))
    ((and (dl-number? x) (dl-number? y) (/= op "/"))
     (cond ((= op "+") (dl-add x y)) ((= op "-") (dl-sub x y)) (else (dl-mul x y))))
    (else
      (let ((a (dl-num x)) (b (dl-den x)) (c (dl-num y)) (d (dl-den y)))
        (cond ((= op "/") (dl-ratio (dl-mul a d) (dl-mul b c)))
              ((= op "*") (dl-ratio (dl-mul a c) (dl-mul b d)))
              ((= (tag b) (tag d)) (dl-ratio (if (= op "+") (dl-add a c) (dl-sub a c)) b))
              (else (let ((p (dl-mul a d)) (q (dl-mul b c)))
                      (dl-ratio (if (= op "+") (dl-add p q) (dl-sub p q)) (dl-mul b d)))))))))
(defun dl-quotient ((x node) (y node) (op str)) node
  (let* ((a (dl-mul (dl-num x) (dl-den y))) (b (dl-mul (dl-den x) (dl-num y)))
         (qr (dl-divmod a b)) (q (at qr 0)) (r (at qr 1))
         (negative (/= (dl-neg? (tag a)) (dl-neg? (tag b))))
         (adjust (and (/= (tag r) "0") (or (and negative (= op "floor"))
                     (and (not negative) (= op "ceiling"))
                     (and (= op "round")
                       (let ((cmp (dl-mag-cmp (tag (dl-mul r (node (if (dl-neg? (tag r)) "-2" "2")))) (dl-mag (tag b)))))
                         (or (> cmp 0) (and (= cmp 0) (= (rem (dl-digit (tag q) 0) 2) 1))))))))
         (v (if adjust (dl-add q (node (if negative "-1" "1"))) q)))
    (dl-append (dl-append (node "values") v)
      (if (and (dl-number? x) (dl-number? y))
        (if adjust (if negative (dl-add r y) (dl-sub r y)) r)
        (dl-qmath x (dl-qmath y v "*") "-")))))
(defun dl-qpow ((x node) (power node)) node
  (let* ((s (dl-number power)) (n (node (dl-mag s)))
         (a (dl-expt (dl-num x) n)) (b (dl-expt (dl-den x) n)))
    (if (dl-neg? s) (dl-ratio b a) (dl-ratio a b))))
(defun dl-comparison ((args node) (op str)) node
  (dl-require-arity args 1 -1)
  (fold (i 0 (size args)) (n 0)
    (unless (if (or (= op "=") (= op "/=")) (dl-numeric? (at args i)) (dl-real? (at args i)))
      (error "expected number")) 0)
  (dl-bool (fold (i 1 (size args)) (ok true)
    (and ok
      (if (= op "/=")
        (fold (j 0 i) (distinct true)
          (and distinct (not (dl-number-equal (at args j) (at args i)))))
        (if (= op "=") (dl-number-equal (at args (- i 1)) (at args i))
          (let ((d (dl-qcmp (at args (- i 1)) (at args i))))
            (cond ((= op "<") (< d 0)) ((= op ">") (> d 0))
                  ((= op "<=") (<= d 0)) (else (>= d 0))))))))))
(defun dl-math ((op str) (args node)) node
  (let ((n (size args)))
    (cond
      ((or (= op "gcd") (= op "lcm"))
       (fold (i 0 n) (v (node (if (= op "gcd") "0" "1")))
         (if (= op "gcd") (dl-gcd v (at args i)) (dl-lcm v (at args i)))))
      ((= n 0)
       (unless (or (= op "+") (= op "*")) (error "E_ARITY: missing number"))
       (node (if (= op "+") "0" "1")))
      ((= n 1)
       (let ((v (at args 0)))
         (unless (dl-numeric? v) (error "expected number"))
         (cond ((= op "-") (dl-qmath (node "0") v "-"))
               ((= op "/") (dl-qmath (node "1") v "/")) (else v))))
      (else (fold (i 1 n) (v (at args 0)) (dl-qmath v (at args i) op))))))
(defun dl-vlength ((v node)) node
  (if (or (= (tag v) "vector") (= (tag v) "bits")) (node (decimal (size v))) (dl-length v)))
(defun dl-list-copy ((xs node)) node
  (let ((p (dl-box xs)) (r (dl-box (node "nil"))))
    (while (= (tag (at p 0)) "pair")
      (dl-store r (dl-pair (at (at p 0) 0) (at r 0)))
      (dl-store p (at (at p 0) 1)))
    (dl-rev-onto (at r 0) (at p 0))))
(defun dl-vector-equal ((a node) (b node)) bool
  (and (= (size a) (size b)) (fold (i 0 (size a)) (ok true) (and ok (dl-equal (at a i) (at b i))))))
(defun dl-tail-list ((args node) (star bool)) node
  (if star
    (progn (dl-require-arity args 1 -1)
      (fold (i 1 (size args)) (tail (at args (- (size args) 1)))
        (dl-pair (at args (- (- (size args) i) 1)) tail)))
    (dl-suffix args 0)))
(defun dl-concat-lists ((args node)) node
  (let ((n (size args)))
    (if (= n 0) (node "nil")
      (fold (i 1 n) (tail (at args (- n 1)))
        (dl-rev-onto (dl-rev-onto (at args (- (- n 1) i)) (node "nil")) tail)))))
(defun dl-last ((xs node) (count node)) node
  (let ((n (node "0")) (p (dl-box xs)) (q (dl-box xs)))
    (when (dl-neg? (dl-number count)) (error "negative list count"))
    (unless (dl-kind xs "listp") (error "expected list"))
    (while (and (= (tag (at p 0)) "pair") (< (dl-cmp n count) 0))
      (dl-store p (at (at p 0) 1))
      (set-tag! n (decimal (+ 1 (integer (tag n))))))
    (while (= (tag (at p 0)) "pair")
      (dl-store p (at (at p 0) 1)) (dl-store q (at (at q 0) 1)))
    (at q 0)))
(defun dl-abs-exact ((v node)) node
  (dl-ratio (node (dl-mag (tag (dl-num v)))) (dl-den v)))
(defun dl-mutate ((pair node) (index i64) (v node) (return-cons bool)) node
  (dl-rplac pair index v) (if return-cons pair v))
(defun dl-apply-builtin ((op str) (args node)) node
  (cond
    ((= op "values") (set-tag! args "values") args)
    ((= op "list") (dl-suffix args 0))
    ((= op "list*") (dl-tail-list args true))
    ((= op "append") (dl-concat-lists args))
    ((or (= op "+") (= op "-") (= op "*") (= op "/") (= op "gcd") (= op "lcm")
         (= op "max") (= op "min")) (dl-math op args))
    (else (error (cat "unsupported function " op)) (node "nil"))))

; A dynamic binding stack belongs to the program, not to the closure
; capturing a lexical reference. Each entry contains the shared variable
; cell and a link to the previous environment.
(defun dl-special-push ((state-box node) (name str) (cell node)) unit
  (dl-store state-box (dl-append (dl-append (node name) cell) (dl-load state-box)))
  (assert true))
(defun dl-special ((state-box node) (name str)) node
  (let ((p (dl-box (dl-load state-box))))
    (while (and (> (size (at p 0)) 0) (/= name (tag (at p 0))))
      (dl-store p (at (at p 0) 1)))
    (when (= (size (at p 0)) 0) (error (cat "unbound special variable " name)))
    (at (at p 0) 0)))
(defun dl-symbol-name ((v node)) str
  (cond ((= (tag v) "sym") (tag (at v 0))) ((= (tag v) "t") "T") ((= (tag v) "nil") "NIL")
        (else (error "expected symbol") "")))
(defun dl-typep ((v node) (ty node)) bool
  (dl-check-type v (if (= (tag ty) "class") (at ty 0) ty)))
(defun dl-check-type ((v node) (ty node)) bool
  (if (= (tag ty) "pair")
    (let ((op (lower (dl-symbol-name (at ty 0)))) (rest (at ty 1)))
      (cond
        ((= op "eql") (dl-eq v (dl-part rest 0)))
        ((= op "not") (not (dl-typep v (dl-part rest 0))))
        ((or (= op "and") (= op "or"))
         (let ((args (dl-pack (node "args") rest)))
           (fold (i 0 (size args)) (b (= op "and"))
             (if (= op "and") (and b (dl-typep v (at args i))) (or b (dl-typep v (at args i)))))))
        ((= op "member") (dl-truth (dl-member v rest "eq" false)))
        ((or (= op "vector") (= op "simple-vector") (= op "string") (= op "simple-string"))
         (let* ((args (dl-pack (node "args") rest)) (item (dl-get args 0))
                (dim (if (= op "vector") 1 0))
                (limit (dl-get args dim)))
           (and (dl-typep v (at ty 0))
             (or (/= op "vector") (= (size args) 0)
                 (and (dl-kind item "symbolp")
                   (let ((s (lower (dl-symbol-name item))))
                     (or (= s "*") (and (= s "t") (= (tag v) "vector"))
                         (and (= s "bit") (= (tag v) "bits"))
                         (and (or (= s "character") (= s "base-char")) (= (tag v) "text"))))))
             (or (<= (size args) dim) (and (dl-kind limit "symbolp") (= (dl-symbol-name limit) "*"))
                 (= (tag (dl-vlength v)) (tag limit))))))
        ((= op "cons") (and (= (tag v) "pair")
          (or (not (dl-truth rest))
              (and (dl-typep (at v 0) (dl-part rest 0))
                   (or (not (dl-truth (dl-part rest 1))) (dl-typep (at v 1) (dl-part (dl-part rest 1) 0)))))))
        (else (error (cat "unsupported compound type " op)) false)))
    (let ((op (lower (dl-symbol-name ty))) (kind (tag v)))
      (cond ((or (= op "t") (= op "*")) true)
            ((= op "nil") false)
            ((= op "null") (= kind "nil"))
            ((= op "boolean") (or (= kind "t") (= kind "nil")))
            ((= op "cons") (= kind "pair"))
            ((= op "atom") (/= kind "pair"))
            ((or (= op "vector") (= op "array") (= op "simple-array"))
             (or (= kind "vector") (= kind "text") (= kind "bits") (and (/= op "vector") (= kind "array"))))
            ((or (= op "bit-vector") (= op "simple-bit-vector")) (= kind "bits"))
            ((= op "simple-vector") (= kind "vector"))
            ((= op "sequence") (or (= kind "vector") (= kind "text") (= kind "pair") (= kind "nil")))
            ((= op "list") (or (= kind "nil") (= kind "pair")))
            ((= op "symbol") (dl-kind v "symbolp"))
            ((= op "keyword") (and (= kind "sym") (= (byte-at (tag (at v 0)) 0) 58)))
            ((or (= op "string") (= op "simple-string") (= op "simple-base-string") (= op "base-string")) (= kind "text"))
            ((or (= op "character") (= op "base-char")) (= kind "char"))
            ((= op "function") (= kind "closure"))
            ((or (= op "integer") (= op "signed-byte")) (dl-number? v))
            ((= op "ratio") (= kind "ratio"))
            ((= op "fixnum") (integer? kind))
            ((= op "bignum") (and (dl-number? v) (not (integer? kind))))
            ((= op "number") (dl-numeric? v)) ((= op "real") (dl-real? v))
            ((= op "rational") (dl-rational? v)) ((= op "complex") (= kind "complex"))
            ((= op "float") (dl-float? v))
            ((or (= op "single-float") (= op "short-float")) (= kind "single"))
            ((or (= op "long-float") (= op "double-float")) (= kind "double"))
            ((= op "bit") (or (= kind "0") (= kind "1")))
            ((= op "unsigned-byte") (and (dl-number? v) (not (dl-neg? kind))))
            ((= kind "instance") (dl-truth (dl-member ty (at v 0) "eq" false)))
            (else (error (cat "unsupported type " op)) false)))))
(defun dl-reverse ((xs node)) node
  (if (= (tag xs) "vector")
    (fold (i 0 (size xs)) (dst (node "vector")) (dl-append dst (at xs (- (- (size xs) 1) i))))
    (dl-rev-onto xs (node "nil"))))
(defun dl-seq-copy ((xs node)) node
  (cond ((= (tag xs) "vector") (dl-vector xs))
        ((= (tag xs) "bits") (dl-bit-vector (join xs "")))
        ((= (tag xs) "text") (dl-text (dl-string xs)))
        (else (dl-list-copy xs))))

; Common object layout. A class carries a most-specific-first list of
; class names and an alist of shared slot cells.
(defun dl-slot ((object node) (name node)) node
  (unless (= (tag object) "instance") (error "expected instance"))
  (let ((slot (dl-member name (at object 1) "eq" true)))
    (unless (dl-truth slot) (error (cat "unknown slot " (dl-symbol-name name))))
    (at slot 1)))
(defun dl-slot-store ((object node) (name node) (v node)) node
  (dl-store (dl-slot object name) v))
(defun dl-class ((name node)) node (dl-append (node "class") name))
(defun dl-class-name ((object node)) node
  (unless (= (tag object) "class") (error "expected class")) (at object 0))
(defun dl-instance ((lineage node) (slots node)) node
  (dl-append (dl-append (node "instance") lineage) slots))
(defun dl-copy-array ((v node) (len node)) node
  (let ((a (if (or (= (tag v) "vector") (= (tag v) "bits")) (dl-vector v) (dl-vector (dl-pack (node "args") v)))))
    (unless (= (size a) (integer (dl-number len))) (error "inconsistent initial contents")) a))
(defun dl-cast ((v node) (ty node)) node
  (let ((name (lower (dl-symbol-name ty))))
    (cond ((and (= name "list") (= (tag v) "vector")) (dl-suffix v 0))
          ((and (or (= name "vector") (= name "simple-vector")) (dl-kind v "listp"))
           (dl-vector (dl-pack (node "args") v)))
          ((dl-typep v ty) v)
          (else (error (cat "unsupported coercion " name)) (node "nil")))))
(defun dl-instance-p ((obj node) (name node)) bool
  (and (= (tag obj) "instance") (dl-truth (dl-member name (at obj 0) "eq" false))))
(defun dl-class-of ((obj node)) node
  (if (= (tag obj) "instance") (dl-part (at obj 0) 0)
    (dl-append (node "sym") (node
      (cond ((= (tag obj) "nil") "NULL") ((= (tag obj) "pair") "CONS")
            ((dl-number? obj) "INTEGER") ((= (tag obj) "text") "STRING")
            ((= (tag obj) "vector") "VECTOR") ((= (tag obj) "ratio") "RATIO")
            ((dl-kind obj "symbolp") "SYMBOL") (else (error "unsupported class") ""))))))

; Explicit non-local exits. The compiler passes one cell through every
; call in a program that uses control transfers. No OS exceptions.
(defun dl-pending ((state-cell node)) bool (dl-truth (at state-cell 0)))
(defun dl-raise ((state-cell node) (key node) (v node) (kind str)) node
  (unless (dl-pending state-cell)
    (dl-store state-cell (dl-append (dl-append (node kind) key) v)))
  (node "nil"))
(defun dl-exit-p ((cell node) (kind str) (target node)) bool
  (let ((exit (at cell 0)))
    (and (= (tag exit) kind)
         (if (= kind "throw") (dl-eq target (at exit 0)) (same-node? target (at exit 0))))))
(defun dl-take-exit ((cell node)) node
  (let ((value (at (at cell 0) 1)))
    (dl-store cell (node "nil")) value))
(defun dl-land ((cell node) (key node) (kind str) (value node)) node
  (if (dl-exit-p cell kind key) (dl-take-exit cell) value))
(defun dl-restore-exit ((cell node) (saved node) (v node)) node
  (unless (dl-pending cell) (dl-store cell saved)) v)
(defun dl-match-condition ((cell node) (ty str)) bool
  (let ((exit (at cell 0)))
    (and (= (tag exit) "error")
         (or (= ty "condition") (= ty "error") (= ty "t") (= ty (tag (at exit 0)))))))
(defun dl-finish ((cell node)) unit
  (when (dl-pending cell)
    (let ((e (at cell 0)))
      (error (if (= (tag e) "error") (dl-show (at e 1) true false)
               (cat "uncaught control transfer: " (tag e)))))))

; Arrays store their own dimensions and a row-major vector. A rank-one
; array is a vector directly, as required by the sequence operations.
(defun dl-array ((dims node) (initial node) (contents node) (has-contents bool)) node
  (let* ((shape (if (dl-number? dims) (dl-append (node "vector") dims) (dl-pack (node "vector") dims)))
         (count (fold (i 0 (size shape)) (n (node "1"))
                  (when (dl-neg? (dl-number (at shape i))) (error "negative array dimension"))
                  (dl-mul n (at shape i)))))
    (let ((values (if has-contents (dl-copy-array contents count) (dl-make-vector count initial))))
      (if (= (size shape) 1) values (dl-append (dl-append (node "array") shape) values)))))
(defun dl-row-index ((a node) (indices node)) i64
  (let ((shape (at a 0)))
    (unless (= (size shape) (size indices)) (error "wrong number of subscripts"))
    (fold (i 0 (size shape)) (v 0)
      (let ((bound (integer (dl-number (at shape i)))) (index (integer (dl-number (at indices i)))))
        (unless (and (>= index 0) (< index bound)) (error "array subscript out of bounds"))
        (+ index (* v bound))))))
(defun dl-array-get ((a node) (indices node)) node
  (if (= (tag a) "array") (at (at a 1) (dl-row-index a indices))
    (progn (dl-require-arity indices 1 1) (dl-aref a (at indices 0)))))
(defun dl-array-set ((a node) (indices node) (v node)) node
  (if (= (tag a) "array")
    (progn (set-at! (at a 1) (dl-row-index a indices) (share v)) v)
    (progn (dl-require-arity indices 1 1) (dl-aset a (at indices 0) v))))
(defun dl-make-list ((count node) (v node)) node
  (let ((n (integer (dl-number count))))
    (when (< n 0) (error "negative list size"))
    (fold (i 0 n) (xs (node "nil")) (dl-pair v xs))))
(defun dl-bit-vector ((s str)) node
  (fold (i 0 (bytes s)) (v (node "bits"))
    (unless (or (= (byte-at s i) 48) (= (byte-at s i) 49)) (error "invalid bit literal"))
    (dl-append v (node (slice s i (+ 1 i))))))
(defun dl-bit-show ((v node)) str (cat "#*" (join v "")))
(defun dl-byte-pos ((s str) (n i64)) i64
  (let ((p (node "0")))
    (when (< n 0) (error "negative string index"))
    (fold (i 0 n) (k 0)
      (let ((index (integer (tag p))))
        (when (>= index (bytes s)) (error "string index out of bounds"))
        (let ((c (byte-at s index)))
          (set-tag! p (decimal (+ index (cond ((< c 128) 1) ((< c 224) 2) ((< c 240) 3) (else 4))))) 0)))
    (integer (tag p))))
(defun dl-char-at ((v node) (idx node) (cl bool)) node
  (let* ((s (dl-string v)) (n (integer (dl-number idx)))
         (i (dl-byte-pos s n)) (end (dl-byte-pos s (+ n 1))))
    (if cl (dl-append (node "char") (node (slice s i end)))
      (node (decimal (fold (j (+ i 1) end) (b (logand (byte-at s i)
                   (cond ((= (- end i) 1) 127) ((= (- end i) 2) 31) ((= (- end i) 3) 15) (else 7))))
                (+ (* 64 b) (logand 63 (byte-at s j)))))))))
(defun dl-subseq ((seq node) (from node) (end node)) node
  (let* ((length0 (integer (tag (dl-vlength seq)))) (a (integer (dl-number from)))
         (b (if (dl-truth end) (integer (dl-number end)) length0))
         (start (if (< a 0) (+ length0 a) a)) (stop (if (< b 0) (+ length0 b) b)))
    (unless (and (>= start 0) (>= stop start) (<= stop length0)) (error "invalid sequence bounds"))
    (cond ((= (tag seq) "text")
           (let ((s (dl-string seq))) (dl-text (slice s (dl-byte-pos s start) (dl-byte-pos s stop)))))
          ((dl-kind seq "listp")
           (let ((items (dl-pack (node "args") seq)))
             (fold (i start stop) (xs (node "nil")) (dl-pair (at items (- (- stop 1) (- i start))) xs))))
          (else (fold (i start stop) (v (node (tag seq))) (dl-append v (at seq i)))))))
(defun dl-typed-array ((dims node) (initial node) (contents node) (supplied bool) (ty str)) node
  (let* ((len (if (and (= (tag dims) "pair") (not (dl-truth (at dims 1)))) (at dims 0) (share dims)))
         (chars (or (= ty "character") (= ty "base-char") (= ty "standard-char")))
         (bits (= ty "bit")))
    (cond
      ((and (= ty "nil") (= (tag len) "0")) (dl-text ""))
      ((and chars supplied (= (tag contents) "text"))
       (unless (dl-equal len (dl-length contents)) (error "inconsistent initial contents"))
       (dl-seq-copy contents))
      ((and (or chars bits) (dl-number? len))
       (let* ((default (if (dl-truth initial) initial
                         (if bits (node "0") (dl-append (node "char") (node " ")))))
              (v (dl-array len default contents supplied)))
         (if bits (dl-bit-vector (join v ""))
           (let ((buf (node "")))
             (fold (i 0 (size v)) (n 0)
               (unless (= (tag (at v i)) "char") (error "expected character"))
               (push! buf (at (at v i) 0)) 0)
             (dl-text (join buf ""))))))
      (else (dl-array dims initial contents supplied)))))
(defun dl-el-equal ((x node) (y node)) bool
  (and (= (tag x) (tag y))
       (cond ((= (tag x) "pair") (and (dl-el-equal (at x 0) (at y 0)) (dl-el-equal (at x 1) (at y 1))))
             ((= (tag x) "vector") (and (= (size x) (size y))
               (fold (i 0 (size x)) (ok true) (and ok (dl-el-equal (at x i) (at y i))))))
             (else (dl-equal x y)))))

; Two multiplicative generators with separate moduli. Draw a bounded
; decimal prefix and then full limbs, rejecting the excess at each bound.
(defun dl-random-state () node
  (let ((seed 734029))
    (dl-pair (node (decimal (+ 1 (rem seed 2147483562))))
             (node (decimal (+ 1 (rem seed 2147483398)))))))
(defun dl-random-limb ((state node) (n i64)) i64
  (let ((out (node "-1")) (cap (* (/ 2147483562 n) n)))
    (while (= (tag out) "-1")
      (let* ((a (rem (* 40014 (integer (tag (at state 0)))) 2147483563))
             (b (rem (* 40692 (integer (tag (at state 1)))) 2147483399))
             (v (- (if (> a b) (- a b) (+ 2147483562 (- a b))) 1)))
        (set-tag! (at state 0) (decimal a))
        (set-tag! (at state 1) (decimal b))
        (when (< v cap) (set-tag! out (decimal (rem v n))))))
    (integer (tag out))))
(defun dl-random ((state node) (bound node)) node
  (let ((s (dl-number bound)))
    (when (or (= s "0") (dl-neg? s)) (error "expected positive random limit"))
    (let* ((limbs (/ (- (bytes s) 1) 9)) (prefix (integer (slice s 0 (- (bytes s) (* limbs 9)))))
           (limit (if (= limbs 0) prefix (+ 1 prefix))) (r (dl-box bound)))
      (while (>= (dl-cmp (at r 0) bound) 0)
        (dl-store r (fold (i 0 limbs) (v (node (decimal (dl-random-limb state limit))))
                      (dl-add (dl-mul v (node "1000000000")) (node (decimal (dl-random-limb state 1000000000)))))))
      (at r 0))))
(defun dl-shift ((x node) (count node)) node
  (let ((k (integer (dl-number count))))
    (dl-number x)
    (if (< k 0)
      (if (< k (* -4 (bytes (tag x)))) (node (if (dl-neg? (tag x)) "-1" "0"))
        (at (dl-quotient x (dl-pow 2 (- 0 k)) "floor") 0))
      (dl-mul x (dl-pow 2 k)))))
(defun dl-char-code ((v node)) node
  (unless (= (tag v) "char") (error "expected character"))
  (dl-char-at (dl-text (tag (at v 0))) (node "0") false))
