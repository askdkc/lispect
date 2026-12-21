; Range-checked specializations of pure integer reductions. A missing
; value means keep the converted, boxed implementation. "word" represents
; the low 64 bits only: it is consumable solely by another field operation.
(defun sr-int ((v node)) bool (= (tag v) "i64"))
(defun sr-word ((v node)) bool (or (sr-int v) (= (tag v) "word")))
(defun sr-constant ((v node)) bool (and (sr-int v) (= (dt-lo v) (dt-hi v))))
(defun sr-byte ((w node) (p node)) node
  (if (and (sr-constant w) (>= (dt-lo w) 0) (<= (dt-lo w) 62)
           (sr-int p) (>= (dt-lo p) 0) (<= (dt-hi p) (- 64 (dt-lo w))) (<= (dt-hi p) 63))
    (two "field" (iv-num (- (shl 1 (dt-lo w)) 1)) (at p 0)) (missing)))
(defun sr-field ((op str) (spec node) (input node) (val node)) node
  (if (and (= (tag spec) "field") (sr-word input))
    (let* ((mask (at spec 0)) (shift (at spec 1)) (word (at input 0))
           (region (iv-bin "shl" mask shift)))
      (cond
        ((= op "ldb") (dt-int (iv-bin "logand" (iv-bin "shr" word shift) mask) 0 (pos mask)))
        ((= op "ldb-test") (one "bool" (iv-bin "/=" (iv-bin "logand" word region) (iv-num 0))))
        ((= op "mask-field") (one "word" (iv-bin "logand" word region)))
        ((sr-word val)
         (one "word" (iv-bin "logior" (iv-bin "logand" word (iv-bin "logxor" region (iv-num -1)))
                      (if (= op "dpb") (iv-bin "shl" (iv-bin "logand" (at val 0) mask) shift)
                          (iv-bin "logand" (at val 0) region)))))
        (else (missing))))
    (missing)))
(defun sr-gcd-constant ((a i64) (b i64)) i64
  (if (= b 0) a (sr-gcd-constant b (rem a b))))
(defun sr-gcd ((args node)) node
  ; Reassociate only proven pure, nonnegative arguments. The common
  ; divisor of constant operands is invariant across every iteration.
  (if (fold (i 0 (size args)) (ok true)
        (and ok (sr-int (at args i)) (>= (dt-lo (at args i)) 0)))
    (let* ((k (fold (i 0 (size args)) (v 0)
                (let ((x (at args i))) (if (sr-constant x) (sr-gcd-constant v (dt-lo x)) v)))))
      (fold (i 0 (size args)) (v (dt-constant k))
        (let ((x (at args i)))
          (cond ((sr-constant x) v)
                ((= (dt-hi v) 0) x) ((and (sr-constant v) (= (dt-lo v) 1)) v)
                (else (dt-int (iv-bin "dl-gcd-int" (at x 0) (at v 0)) 0 (dt-max (dt-hi v) (dt-hi x))))))))
    (missing)))
; UTF-8 literals are finite immutable inputs in this subset. Track all
; possible scalar values without evaluating the user's index expression.
(defun sr-characters ((text str)) node
  (let ((out (node "literal")) (p (iv-num 0)))
    (while (< (pos p) (bytes text))
      (let* ((j (pos p)) (c (byte-at text j)) (n (cond ((< c 128) 1) ((< c 224) 2) ((< c 240) 3) (else 4))))
        (require (and (or (< c 128) (and (>= c 194) (<= c 244))) (<= (+ j n) (bytes text))) "invalid character")
        (let ((value (fold (k 1 n) (v (logand c (cond ((= n 1) 127) ((= n 2) 31) ((= n 3) 15) (else 7))))
                       (let ((b (byte-at text (+ j k))))
                         (require (= (logand 192 b) 128) "invalid continuation")
                         (+ (* 64 v) (logand 63 b))))))
          (push! out (iv-num value)) (move p (+ j n)))))
    out))
(defun sr-ucd ((table str) (cp i64) (lo i64) (hi i64)) i64
  (if (>= lo hi) -1
    (let* ((mid (/ (+ lo hi) 2)) (i (* mid 42)))
      (cond ((< cp (- (integer (slice table i (+ i 7))) 1114112)) (sr-ucd table cp lo mid))
            ((> cp (- (integer (slice table (+ i 7) (+ i 14))) 1114112)) (sr-ucd table cp (+ mid 1) hi))
            (else i)))))
(defun sr-attr ((table str) (cp i64) (field i64)) i64
  (let* ((i (sr-ucd table cp 0 (/ (bytes table) 42))) (k (+ i (* 7 field))))
    (if (< i 0) (if (= field 2) 99 0) (- (integer (slice table k (+ k 7))) 1114112))))
(defun sr-letter ((table str) (op str) (c i64)) i64
  (cond ((= op "alpha-char-p") (if (< (sr-attr table c 2) 5) 1 0))
        ((= op "alphanumericp") (let ((class (sr-attr table c 2))) (if (or (< class 5) (= class 13)) 1 0)))
        ((or (= op "char-upcase") (= op "char-downcase"))
         (let* ((up (= op "char-upcase")) (new (+ c (sr-attr table c (if up 3 4)))))
           (if (= c (+ new (sr-attr table new (if up 4 3)))) new c)))
        (else c)))
(defun sr-select ((xs node) (idx node) (lo i64) (hi i64)) node
  (let ((mid (/ (+ lo hi) 2)))
    (if (fold (i (+ lo 1) hi) (same true) (and same (= (get xs lo) (get xs i)))) (at xs lo)
      (iv-if (iv-bin "<" idx (iv-num mid)) (sr-select xs idx lo mid) (sr-select xs idx mid hi)))))
; A finite scalar lookup can be stored as 8-, 16- or 32-bit lanes.
; Mask after the arithmetic shift to reconstruct the unsigned code point.
(defun sr-project ((xs node) (idx node)) node
  (let* ((largest (fold (i 0 (size xs)) (v 0) (dt-max v (pos (at xs i)))))
         (smallest (fold (i 0 (size xs)) (v largest) (dt-min v (pos (at xs i)))))
         (width (cond ((<= largest 255) 8) ((<= largest 65535) 16) (else 32)))
         (lanes (/ 64 width)))
    (if (or (< smallest 0) (> largest 4294967295) (< (size xs) lanes))
      (sr-select xs idx 0 (size xs))
      (let* ((n (/ (+ (size xs) (- lanes 1)) lanes))
             (words (fold (i 0 n) (out (node "packed"))
                      (add out (iv-num
                        (fold (j 0 lanes) (word 0)
                          (let ((k (+ (* lanes i) j)))
                            (if (>= k (size xs)) word
                              (logior word (shl (pos (at xs k)) (* width j))))))))))
             (high (iv-bin "shr" idx (iv-num (cond ((= width 8) 3) ((= width 16) 2) (else 1)))))
             (shift (iv-bin "*" (iv-bin "logand" idx (iv-num (- lanes 1))) (iv-num width)))
             (word (sr-select words high 0 n)))
        (iv-bin "logand" (iv-bin "shr" word shift) (iv-num (- (shl 1 width) 1)))))))
(defun sr-combine-table ((predicate node) (yes node) (no node)) node
  (let ((idx (at predicate 1)) (flags (at predicate 2)))
    (if (and (= (size yes) 5) (= (size (at yes 4)) (size flags))
             (= (repl-text idx) (repl-text (at yes 3))) (sr-constant no))
      (let ((xs (fold (i 0 (size flags)) (v (node "literal"))
                  (add v (if (= (get flags i) "true") (at (at yes 4) i) (iv-num (dt-lo no)))))))
        (dt-merge yes no (sr-project xs idx)))
      (dt-merge yes no (iv-if (at predicate 0) (at yes 0) (at no 0))))))
(defun sr-char-op ((data str) (op str) (v node)) node
  (let* ((idx (at v 0)) (xs (at v 1)) (predicate (or (= op "alpha-char-p") (= op "alphanumericp")))
         (mapped (fold (i 0 (size xs)) (out (node "literal"))
                   (let ((k (sr-letter data op (pos (at xs i)))))
                     (add out (if predicate (node (if (= k 1) "true" "false")) (iv-num k)))))))
    (cond ((or (= op "char-upcase") (= op "char-downcase")) (two "char-set" idx mapped))
          (predicate (add (two "bool" (sr-select mapped idx 0 (size mapped)) idx) mapped))
          (else (add (add (dt-int (sr-project mapped idx) 0 1114111) idx) mapped)))))
(defun sr-ordinal ((op str)) i64
  (if (= op "car") 0
    (let ((keys (read-all "first second third fourth fifth sixth seventh eighth ninth tenth")))
      (fold (i 0 (size keys)) (k -1) (if (= (get keys i) op) i k)))))
; Proper lists constructed entirely from inferred integers can use
; Lispect's list ABI. Keep concrete cells for nonuniform sequences.
(defun sr-revappend ((a node) (b node)) node
  (if (and (= (tag a) "list") (= (tag b) "list") (dt-add-ok (dt-length a) (dt-length b)))
    (dt-list (iv-bin "sb-native-revappend" (at a 0) (at b 0)) (dt-merge
               (dt-int (missing) (dt-lo a) (dt-hi a))
               (dt-int (missing) (dt-lo b) (dt-hi b)) (missing))
             (+ (dt-length a) (dt-length b)))
    (missing)))
(defun sr-occurrences ((x node) (name str)) i64
  (if (group? x)
    (fold (i 0 (size x)) (n 0) (+ n (sr-occurrences (at x i) name)))
    (if (= (tag x) name) 1 0)))
(defun sr-unique-list? ((form node) (pair node)) bool
  (let ((src (at pair 1)))
    (and (= (sr-occurrences form (head pair)) 2)
         (or (= (head src) "list")
             (and (iv-arity src "revappend" 2) (= (head (at src 2)) "list"))))))
(defun sr-op ((ctx node) (op str) (args node)) node
  (let* ((n (size args)) (x (if (> n 0) (at args 0) (missing))) (y (if (> n 1) (at args 1) (missing))))
    (cond
      ((or (found (lookup (at (at ctx 2) 0) op)) (fold (i 0 n) (bad false) (or bad (not (found (at args i)))))) (missing))
      ((= op "gcd") (sr-gcd args))
      ((and (= n 2) (= op "revappend")) (sr-revappend x y))
      ((and (= n 1) (= (tag x) "list"))
       (let ((i (sr-ordinal op)))
         (cond ((or (= op "reverse") (and (= op "nreverse") (= (size x) 5) (= (get x 4) "unique")))
                (sr-revappend x (dt-list (node "nil") (dt-constant 0) 0)))
               ((= op "length") (dt-primitive op args))
               ((and (>= i 0) (< i (dt-length x)))
                (dt-int (iv-binding "car" (fold (j 0 i) (v (at x 0)) (iv-binding "cdr" v))) (dt-lo x) (dt-hi x)))
               (else (missing)))))
      ((and (= n 2) (= op "mod") (sr-int x) (>= (dt-lo x) 0) (sr-constant y) (> (dt-lo y) 0))
       (dt-int (iv-bin "rem" (at x 0) (at y 0)) 0 (- (dt-hi y) 1)))
      ((and (= n 2) (= op "byte")) (sr-byte x y))
      ((and (= n 2) (or (= op "ldb") (= op "ldb-test") (= op "mask-field"))) (sr-field op x y (missing)))
      ((and (= n 3) (or (= op "dpb") (= op "deposit-field"))) (sr-field op y (at args 2) x))
      ((and (= n 2) (or (= op "char") (= op "schar")) (= (tag x) "literal") (sr-int y)
            (>= (dt-lo y) 0) (< (dt-hi y) (size x))) (two "char-set" (at y 0) x))
      ((and (= n 1) (= (tag x) "char-set")
            (or (= op "char-code") (= op "char-int") (= op "char-upcase") (= op "char-downcase")
                (= op "alpha-char-p") (= op "alphanumericp")))
       (sr-char-op (get ctx 3) op x))
      ; Uniform, nonescaping lists can be represented by count and element.
      ; Reversal preserves every observable element. No mutation, equality
      ; or unknown call on a virtual list is eligible for this path.
      ((and (= op "make-list") (= n 3) (= (tag y) ":initial-element")
            (sr-int x) (>= (dt-lo x) 0) (<= (dt-hi x) 1000000) (sr-int (at args 2)))
       (two "uniform" x (at args 2)))
      ((and (= n 1) (= (tag x) "uniform"))
       (let ((len (at x 0)) (index (sr-ordinal op)))
         (cond ((or (= op "reverse") (= op "nreverse")) x)
               ((or (= op "length") (= op "list-length")) len)
               ((and (>= index 0) (< index (dt-lo len))) (at x 1))
               (else (missing)))))
      ((and (= op "if") (= n 3) (= (tag x) "bool") (sr-int y) (sr-int (at args 2)))
       (if (= (size x) 3) (sr-combine-table x y (at args 2))
         (dt-merge y (at args 2) (iv-if (at x 0) (at y 0) (at (at args 2) 0)))))
      ((fold (i 0 n) (ok true) (and ok (sr-int (at args i)))) (dt-primitive op args))
      (else (missing)))))
(defun sr-value ((ctx node) (env node) (x node)) node
  (cond
    ((integer? (tag x)) (dt-constant (pos x)))
    ((= (tag x) ":initial-element") x)
    ((= (tag x) "\"") (if (<= (bytes (get x 0)) 128) (sr-characters (get x 0)) (missing)))
    ((not (group? x)) (dt-var env (tag x)))
    ((and (or (= (head x) "let") (= (head x) "let*")) (= (size x) 3))
     (let ((scope (copy env)) (ok (node "ok")))
       (each (at x 1) (lambda ((pair node)) unit
         (let ((v (sr-value ctx (if (= (head x) "let") env scope) (at pair 1))))
           (unless (found v) (set-tag! ok "")) (push! scope (one (head pair) v)))))
       (if (found ok) (sr-value ctx scope (at x 2)) (missing))))
    (else
      (let ((args (fold (i 1 (size x)) (out (node "")) (add out (sr-value ctx env (at x i))))))
        (sr-op ctx (head x) args)))))
(defun sr-delta ((ctx node) (env node) (carry str) (x node)) node
  (let ((rhs (if (iv-arity x "setq" 2) (at x 2) (missing))))
    (cond
      ((and (or (= (head x) "let") (= (head x) "let*")) (= (size x) 3))
       (let ((scope (copy env)) (ok (node "ok")) (bindings (node "(")))
         (each (at x 1) (lambda ((pair node)) unit
           (let ((v (sr-value ctx (if (= (head x) "let") env scope) (at pair 1))))
             (unless (and (found v) (/= (head pair) carry)) (set-tag! ok ""))
             (if (= (tag v) "list")
               (let* ((id (dt-id (at ctx 2))) (bound (dt-code v id)))
                 (push! bindings (two "(" id (at v 0)))
                 (when (sr-unique-list? x pair) (put bound "unique"))
                 (push! scope (one (head pair) bound)))
               (push! scope (one (head pair) v))))))
         (let ((delta (if (found ok) (sr-delta ctx scope carry (at x 2)) (missing))))
           (if (and (found delta) (> (size bindings) 0))
             (dt-code delta (iv-bin (head x) bindings (at delta 0))) delta))))
      ((and (found rhs) (= (get x 1) carry) (= (head rhs) "+") (> (size rhs) 2) (= (get rhs 1) carry))
       (let ((delta (fold (i 2 (size rhs)) (sum (dt-constant 0))
                      (let ((v (sr-value ctx env (at rhs i))))
                        (if (and (sr-int sum) (sr-int v) (>= (dt-lo v) 0)) (dt-arith "+" sum v) (missing))))))
         delta))
      (else (missing)))))
; Share modulo projections inside the reduction, even when the register
; allocator falls back to the ordinary ARM64 emitter.
(defun sr-share ((x node) (bindings node)) node
  (cond ((iv-arity x "rem" 2)
         (let* ((key (repl-text x)) (old (lookup bindings key)))
           (if (found old) (at old 0)
             (let ((id (node (cat "sb-index-" (decimal (size bindings))))))
               (push! bindings (two key id x)) id))))
        ((group? x) (fold (i 0 (size x)) (out (node "(")) (add out (sr-share (at x i) bindings))))
        (else x)))
(defun sr-step ((x node)) node
  (let* ((common (node "")) (body (sr-share x common)))
    (if (= (size common) 0) body
      (iv-bin "let" (fold (i 0 (size common)) (vars (node "("))
                      (let ((b (at common i))) (add vars (two "(" (at b 0) (at b 1))))) body))))
(defun sr-specialize ((ctx node) (form node)) node
  (let* ((types (at ctx 2)) (entry (lookup (at types 0) (head form))) (fn (at entry 2))
         (params (at fn 2)) (body (if (= (size fn) 4) (at fn 3) (missing))))
    (if (and (= (size params) (- (size form) 1)) (iv-arity body "let" 2) (> (size (at body 1)) 0)
             (iv-arity (at body 2) "dotimes" 2) (= (size (at (at body 2) 1)) 3))
      (let* ((locals (at body 1)) (loop-form (at body 2)) (spec (at loop-form 1))
             (carry (get spec 2)) (env (node "")) (outer (node "(")) (id (dt-id types)) (acc (dt-id types))
             (parameters (node "(")) (call (one "(" (dt-id types))))
        (fold (i 0 (size params)) (n 0)
          (let ((p (dt-id types)) (arg (at form (+ i 1))))
            (push! parameters (two "(" p (node "i64"))) (push! call arg)
            (push! env (one (get params i) (dt-int p (pos arg) (pos arg)))) 0))
        (let* ((base (copy env)) (initial (one "" (missing)))
               (ok (fold (i 0 (size locals)) (ok true)
                     (let* ((b (at locals i)) (name (head b)) (v (sr-value ctx env (at b 1))))
                       (if (or (not (found v)) (found (lookup base name))) false
                         (progn
                           (when (= name carry) (set-at! initial 0 v))
                           (if (= (tag v) "list")
                             (let ((local (dt-id types)))
                               (push! outer (two "(" local (at v 0)))
                               (push! base (one name (dt-code v local))))
                             (push! base (one name v))) ok)))))
               (seed (at initial 0)) (count (sr-value ctx base (at spec 1))))
          (if (and ok (sr-int seed) (sr-int count) (>= (dt-lo count) 0)
                   (/= carry (head spec)) (not (found (lookup env carry))))
            (let* ((scope (add (add (copy base) (one carry (missing))) (one (head spec) (dt-int id 0 (dt-max 0 (- (dt-hi count) 1))))))
                   (delta (sr-delta ctx scope carry (at loop-form 2)))
                   (bounds (dt-reduce-range "+" seed delta (dt-hi count))))
              (if (found bounds)
                (let* ((range (add (two "(" id (iv-num 0)) (at count 0)))
                       (update (sr-step (iv-bin "+" acc (at delta 0))))
                       (loop-code (add (iv-bin "fold" range (two "(" acc (at seed 0))) update)))
                  (push! (at types 1) (dt-def (at call 0) parameters
                    (dt-code bounds (if (= (size outer) 0) loop-code (iv-bin "let" outer loop-code)))))
                  (dt-code bounds call))
                (missing))) (missing))))
      (missing))))
