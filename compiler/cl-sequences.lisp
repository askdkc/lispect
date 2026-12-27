; Sequence operations share subrange checks, key application and predicate
; dispatch. Search and mismatch operate on the source indices, even backwards.
(defun cq-limit ((s node) (options node) (key str) (default i64) (max i64)) i64
  (let ((v (ci-opt options 0 key (ci-nil))))
    (cond ((ci-null v) default)
          ((and (integer? (tag v)) (>= (pos v) 0) (<= (pos v) max)) (pos v))
          (else (ci-type-error s (cat "bad sequence " key)) 0))))
(defun cq-key ((s node) (e node) (key node) (v node)) node
  (if (ci-null key) v (dl-primary (ce-call s e key (one "args" v)))))
; SBCL src/code/seq.lisp REDUCE: key applies once to each sequence
; element, never to the initial value or accumulator. Right reduction
; visits the selected range backwards and reverses the operand order.
(defun cq-reduce-index ((lo i64) (hi i64) (back bool) (offset i64)) i64
  (if back (- (- hi 1) offset) (+ lo offset)))
(defun cq-reduce-step ((s node) (e node) (fn node) (key node)
                      (acc node) (item node) (back bool)) node
  (let ((v (cq-key s e key item)))
    (if (ci-ok s)
      (dl-primary (ce-call s e fn (if back (two "args" v acc) (two "args" acc v))))
      (ci-nil))))
(defun cq-reduce-range ((s node) (e node) (fn node) (seq node) (opts node)) node
  (let* ((start (ci-opt opts 0 "start" (iv-num 0)))
         (lo (cq-limit s opts "start" 0 (size seq)))
         (hi (cq-limit s opts "end" (size seq) (size seq)))
         (init (ci-opt opts 0 "initial-value" (missing)))
         (key (ci-opt opts 0 "key" (ci-nil)))
         (back (dl-truth (ci-opt opts 0 "from-end" (ci-nil))))
         (n (- hi lo)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (ci-null start) (< n 0)) (ci-bad s "reduce bounds"))
          ((= n 0) (if (found init) init (dl-primary (ce-call s e fn (node "args")))))
          (else
            (let ((seed (if (found init) init
                          (cq-key s e key (at seq (cq-reduce-index lo hi back 0))))))
              (fold (i (if (found init) 0 1) n) (acc seed)
                (if (and (ci-ok s) (ci-budget s))
                  (cq-reduce-step s e fn key acc (at seq (cq-reduce-index lo hi back i)) back)
                  (ci-nil))))))))
(defun cq-reduce ((s node) (e node) (args node)) node
  (if (sp-valid s args "reduce" 2 -1 "key from-end start end initial-value")
    (let ((seq (ci-arg args 1)))
      (if (cf-type s seq (node "sequence"))
        (cq-reduce-range s e (ci-arg args 0) (cf-sequence s seq) (dx-tail args 2))
        (ci-wrong s "reduce" seq "sequence")))
    (ci-nil)))
; The cold package loader searches lists of names with #'STRING=.
; Only a resolved builtin can bypass dispatch. Symbol designators may
; still refer to a local function, and key functions still run first.
(defun cq-match ((s node) (e node) (test node) (a node) (b node) (inverse bool)) bool
  (/= inverse
      (cond ((ci-null test) (ci-eql a b))
            ((and (= (tag test) "builtin") (= (get test 0) "string=")
                  (= (tag a) "text") (= (tag b) "text"))
             (and (ci-ok s) (= (get a 0) (get b 0))))
            (else (dl-truth (dl-primary (ce-call s e test (two "args" a b))))))))
(defun cq-output ((s node) (original node) (items node) (destructive bool)) node
  (cond
    ((ca-vector-view? original)
     (if destructive
       (progn (fold (i 0 (dt-min (pos (ca-view-length original)) (size items))) (n 0) (ca-linear-write s original (iv-num i) (at items i)) 0) original)
       (ca-convert s (cq-element original) items)))
    ((= (tag original) "text")
     (let ((v (ca-text s items)))
       (if (and destructive (ci-ok s))
         (progn (sh-sync-string original items) (set-at! original 0 (at v 0)) original) v)))
    ((= (tag original) "fill-vector")
     (if destructive
       (progn (fold (i 0 (dt-min (pos (at original 0)) (size items))) (k 0)
                (set-at! (at original 1) i (at items i)) 0) original)
       (ca-convert s (get original 3) items)))
    ((or (= (tag original) "bits") (= (tag original) "vector"))
     (if destructive
       (progn (fold (i 0 (dt-min (size original) (size items))) (n 0) (set-at! original i (at items i)) 0) original)
       (progn (set-tag! items (tag original)) items)))
    (destructive
      (let ((cur (dl-box original)))
        (each items (lambda ((x node)) unit (when (ci-more cur) (set-at! (at cur 0) 0 x) (ci-next cur)))) original))
    (else (dl-suffix items 0))))
(defun cq-compare ((s node) (e node) (op str) (args node)) node
  (let* ((a (cf-sequence s (ci-arg args 0))) (b (cf-sequence s (ci-arg args 1))) (opts (dx-tail args 2))
         (a1 (cq-limit s opts "start1" 0 (size a))) (a2 (cq-limit s opts "end1" (size a) (size a)))
         (b1 (cq-limit s opts "start2" 0 (size b))) (b2 (cq-limit s opts "end2" (size b) (size b)))
         (na (- a2 a1)) (nb (- b2 b1)) (key (ci-opt opts 0 "key" (ci-nil)))
         (neg (ci-opt opts 0 "test-not" (ci-nil))) (test (ci-opt opts 0 "test" neg))
         (back (dl-truth (ci-opt opts 0 "from-end" (ci-nil)))) (found-at (dl-box (ci-nil))) (i (iv-num 0)))
    (when (or (< na 0) (< nb 0) (/= (rem (size opts) 2) 0)) (ci-bad s op) (progn0))
    (if (= op "mismatch")
      (progn
        (while (and (< (pos i) (dt-min na nb)) (ci-budget s)
                    (cq-match s e test (cq-key s e key (at a (if back (- (- a2 1) (pos i)) (+ a1 (pos i)))))
                      (cq-key s e key (at b (if back (- (- b2 1) (pos i)) (+ b1 (pos i))))) (dl-truth neg)))
          (move i (+ 1 (pos i))))
        (if (and (= na nb) (= (pos i) na)) (ci-nil) (iv-num (if back (- a2 (pos i)) (+ a1 (pos i))))))
      (progn
        (while (and (<= (pos i) (- nb na)) (ci-null (at found-at 0)) (ci-budget s))
          (let ((start (if back (- (- b2 na) (pos i)) (+ b1 (pos i)))))
            (when (fold (j 0 na) (ok true)
                    (and ok (ci-budget s)
                      (cq-match s e test (cq-key s e key (at a (+ a1 j))) (cq-key s e key (at b (+ start j))) (dl-truth neg))))
              (dl-store found-at (iv-num start)) (progn0)))
          (move i (+ 1 (pos i))))
        (at found-at 0)))))
(defun cq-edit ((s node) (e node) (op str) (args node)) node
  (let* ((sub (repl-contains op "substitute")) (fill (= op "fill")) (offset (if sub 3 2))
         (orig (ci-arg args (cond (fill 0) (sub 2) (else 1)))) (seq (cf-sequence s orig))
         (opts (dx-tail args offset)) (lo (cq-limit s opts "start" 0 (size seq)))
         (hi (cq-limit s opts "end" (size seq) (size seq))) (new (ci-arg args (if fill 1 0)))
         (test-key (ci-opt opts 0 "key" (ci-nil))) (neg (ci-opt opts 0 "test-not" (ci-nil)))
         (test (ci-opt opts 0 "test" neg)) (f (ci-arg args (if sub 1 0)))
         (pred (repl-contains op "-if")) (invert (repl-contains op "-if-not"))
         (back (dl-truth (ci-opt opts 0 "from-end" (ci-nil))))
         (count (ci-opt opts 0 "count" (ci-nil))) (max (if (integer? (tag count)) (pos count) (size seq)))
         (out (copy seq)) (n (iv-num 0)) (i (iv-num 0)) (answer (dl-box (ci-nil))))
    (when (or (> lo hi) (< (size args) offset) (/= (rem (size opts) 2) 0)) (ci-bad s op) (progn0))
    (while (and (< (pos i) (- hi lo)) (< (pos n) max) (ci-budget s))
      (let* ((j (if back (- (- hi 1) (pos i)) (+ lo (pos i)))) (v (cq-key s e test-key (at seq j)))
             (yes (or fill (if pred (/= invert (dl-truth (dl-primary (ce-call s e f (one "args" v)))))
                                     (cq-match s e test f v (dl-truth neg))))))
        (when yes
          (move n (+ 1 (pos n)))
          (cond ((or sub fill) (set-at! out j new))
                ((begins op "count") (progn0))
                (else (dl-store answer (if (begins op "find") (at seq j) (iv-num j))) (move i (size seq)))))
        (move i (+ 1 (pos i)))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or sub fill) (cq-output s orig out (or fill (begins op "n"))))
          ((begins op "count") n) (else (at answer 0)))))
; DELETE on a proper list relinks only retained cons cells, after predicate
; evaluation has completed. Vector deletion may return a fresh subsequence.
(defun cq-delete-list ((original node) (flags node)) node
  (let ((head (dl-box (ci-nil))) (tail (dl-box (ci-nil))) (cursor (dl-box original)))
    (fold (i 0 (size flags)) (unused 0)
      (let ((cell (at cursor 0)))
        (ci-next cursor)
        (when (ci-null (at flags i))
          (if (ci-null (at head 0)) (progn (dl-store head cell) (progn0))
            (progn (set-at! (at tail 0) 1 cell) (progn0)))
          (dl-store tail cell) (progn0))) 0)
    (unless (ci-null (at tail 0)) (set-at! (at tail 0) 1 (ci-nil)))
    (at head 0)))
; REMOVE / DELETE share selection of removed positions in traversal order.
; The result keeps the surviving elements in source order and sequence type.
(defun cq-remove ((s node) (e node) (op str) (args node)) node
  (let* ((orig (ci-arg args 1)) (seq (cf-sequence s orig)) (opts (dx-tail args 2))
         (lo (cq-limit s opts "start" 0 (size seq))) (hi (cq-limit s opts "end" (size seq) (size seq)))
         (key (ci-opt opts 0 "key" (ci-nil))) (neg (ci-opt opts 0 "test-not" (ci-nil)))
         (test (ci-opt opts 0 "test" neg)) (needle (ci-arg args 0))
         (pred (repl-contains op "-if")) (inverse (repl-contains op "-if-not"))
         (back (dl-truth (ci-opt opts 0 "from-end" (ci-nil))))
         (count (ci-opt opts 0 "count" (ci-nil)))
         (limit (cond ((ci-null count) (size seq))
                      ((not (dl-number? count)) (ci-type-error s "remove count") 0)
                      ((dl-neg? (tag count)) 0)
                      ((>= (dl-qcmp count (iv-num (size seq))) 0) (size seq))
                      (else (pos count))))
         (flags (fold (i 0 (size seq)) (v (node "flags")) (add v (ci-nil))))
         (n (iv-num 0)) (i (iv-num 0)) (out (node "args")))
    (when (or (> lo hi) (/= (rem (size opts) 2) 0)) (ci-bad s op) (progn0))
    (while (and (< (pos i) (- hi lo)) (< (pos n) limit) (ci-ok s) (ci-budget s))
      (let* ((j (if back (- (- hi 1) (pos i)) (+ lo (pos i))))
             (v (cq-key s e key (at seq j)))
             (yes (if pred (/= inverse (dl-truth (dl-primary (ce-call s e needle (one "args" v)))))
                          (cq-match s e test needle v (dl-truth neg)))))
        (when yes (set-at! flags j (ci-yes)) (move n (+ 1 (pos n))))
        (move i (+ 1 (pos i)))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (begins op "delete") (ci-pair orig))
           (if (= (pos n) 0) orig (cq-delete-list orig flags)))
          (else (fold (i 0 (size seq)) (k 0)
                  (when (ci-null (at flags i)) (push! out (at seq i))) 0)
                (cq-output s orig out false)))))
 ; SBCL seq.lisp: default discards an earlier equal item, FROM-END
; discards a later item. FROM-END compares only retained preceding items.
; No mutation occurs until selection succeeds.
(defun cq-duplicate-position? ((s node) (e node) (seq node) (flags node) (i i64)
                              (lo i64) (hi i64) (back bool) (key node)
                              (test node) (inverse bool)) bool
  (let ((value (cq-key s e key (at seq i))) (j (iv-num (if back lo (+ i 1)))) (found-dup (iv-num 0)))
    (while (and (< (pos j) (if back i hi)) (= (pos found-dup) 0) (ci-ok s) (ci-budget s))
      (when (and (or (not back) (ci-null (at flags (pos j))))
                 (cq-match s e test value (cq-key s e key (at seq (pos j))) inverse))
        (move found-dup 1))
      (move j (+ 1 (pos j))))
    (= (pos found-dup) 1)))
(defun cq-duplicate-flags ((s node) (e node) (seq node) (opts node)
                           (lo i64) (hi i64)) node
  (let* ((flags (fold (i 0 (size seq)) (v (node "flags")) (add v (ci-nil))))
         (key (ci-opt opts 0 "key" (ci-nil))) (neg (ci-opt opts 0 "test-not" (ci-nil)))
         (test (ci-opt opts 0 "test" neg)) (back (dl-truth (ci-opt opts 0 "from-end" (ci-nil)))))
    (fold (i lo hi) (unused 0)
      (when (and (ci-ok s) (ci-budget s)
                 (cq-duplicate-position? s e seq flags i lo hi back key test (dl-truth neg)))
        (set-at! flags i (ci-yes))) 0)
    flags))
(defun cq-duplicates ((s node) (e node) (op str) (args node)) node
  (let* ((orig (ci-arg args 0)) (seq (cf-sequence s orig)) (opts (dx-tail args 1))
         (lo (cq-limit s opts "start" 0 (size seq))) (hi (cq-limit s opts "end" (size seq) (size seq)))
         (start (ci-opt opts 0 "start" (iv-num 0)))
         (out (node "args")))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (> lo hi) (ci-null start)) (ci-bad s op))
          (else
            (let ((flags (cq-duplicate-flags s e seq opts lo hi)))
              (cond ((not (ci-ok s)) (ci-nil))
                    ((and (= op "delete-duplicates") (ci-pair orig)) (cq-delete-list orig flags))
                    (else
                      (fold (i 0 (size seq)) (unused 0)
                        (when (ci-null (at flags i)) (push! out (at seq i))) 0)
                      (cq-output s orig out false))))))))
 ; SBCL src/code/seq.lisp MAP-INTO uses the destination's physical
; capacity, but the active length of every source. Bind source lengths
; before changing a fill pointer, including when the destination is a source.
(defun cq-map-capacity ((s node) (target node)) i64
  (cond ((ca-vector-view? target) (ca-total target))
        ((sh-pointer? target) (size (at target 1)))
        (else (size (cf-sequence s target)))))
(defun cq-map ((s node) (env node) (op str) (args node)) node
  (let* ((target (ci-arg args 0)) (into (= op "map-into")) (fn (ci-arg args 1)))
    (cond ((< (size args) (if into 2 3)) (ci-bad s op))
          ((and into (not (cf-type s target (node "sequence")))) (ci-wrong s op target "sequence"))
          (else
           (let* ((seqs (fold (i 2 (size args)) (v (node "inputs")) (add v (cf-sequence s (at args i)))))
                  (limit (if into (cq-map-capacity s target) (size (at seqs 0))))
                  (n (fold (i 0 (size seqs)) (len limit) (dt-min len (size (at seqs i)))))
                  (discard (and (not into) (ci-null target)))
                  (dest (if (or into discard) target (cq-make s target (iv-num n) (missing))))
                  (listp (dl-kind dest "listp")) (tail (dl-box dest)) (index (iv-num 0)))
             (while (and (< (pos index) n) (ci-budget s))
               (let* ((i (pos index))
                      (vs (fold (j 0 (size seqs)) (items (node "args")) (add items (at (at seqs j) i))))
                      (v (dl-primary (ce-call s env fn vs))))
                 (when (and (ci-ok s) (not discard))
                   (if listp (progn (set-at! (at tail 0) 0 v) (ci-next tail))
                     (progn (ca-linear-write s dest (iv-num i) v) (progn0))))
                 (move index (+ 1 i))))
             (when (and into (ci-ok s))
               (cond ((ca-view-fill? dest) (ca-view-set-fill s dest (iv-num n)) (progn0))
                     ((sh-pointer? dest) (sh-fill s dest (iv-num n)) (progn0))
                     (else (progn0))))
             dest)))))
(defun cq-package ((s node) (op str) (x node) (y node)) node
  (let* ((pkg (if (= (tag x) "pkg") x (ci-package s (ci-name x)))) (out (node "args")) (target (if (ci-null y) (ci-var s "*package*") (ci-package s (ci-name y)))))
    (cond
      ((not (found pkg)) (ci-error s "package-error" (ci-name x)))
      ((= op "unuse-package")
       (if (not (found target)) (ci-error s "package-error" (ci-name y))
         (progn
           (each (at target 2) (lambda ((other node)) unit (unless (same-node? pkg other) (push! out other))))
           (set-at! target 2 out) (ci-yes))))
      ((= op "package-use-list") (dl-suffix (at pkg 2) 0))
      ((= op "delete-package")
       (each (at s 3) (lambda ((bucket node)) unit
         (each bucket (lambda ((b node)) unit
           (when (same-node? pkg (at b 0)) (set-at! b 0 (missing))))))) (ci-yes))
      (else
       (each (at s 3) (lambda ((bucket node)) unit
         (each bucket (lambda ((b node)) unit
           (let ((other (at b 0)))
             (when (and (found other) (= (tag b) (get other 0)))
               (each (at other 2) (lambda ((p node)) unit (when (same-node? pkg p) (push! out other))))))))))
       (dl-suffix out 0)))))


(defun cq-shape ((x node)) node
  (if (= (tag x) "array") (at x 0)
    (one "vector" (cond ((sh-pointer? x) (iv-num (size (at x 1)))) ((= (tag x) "text") (dl-length x)) (else (iv-num (size x)))))))
(defun cq-element ((x node)) str
  (cond ((and (= (tag x) "array") (sa-numeric-kind? (tag (at x 1)))) (tag (at x 1)))
        ((and (= (tag x) "array") (= (tag (at x 1)) "nil-data")) "nil") ((= (tag x) "fill-vector") (get x 3)) ((or (= (tag x) "text") (and (= (tag x) "array") (= (tag (at x 1)) "char-data"))) "character") ((or (= (tag x) "bits") (and (= (tag x) "array") (= (tag (at x 1)) "bits"))) "bit") (else "t")))
(defun cq-typed ((s node) (x node) (name str) (args node)) bool
  (and (cf-array? x)
    (let* ((shape (cq-shape x)) (array (or (= name "array") (= name "simple-array")))
           (data (or array (= name "vector"))) (dims (if data (ci-cdr args) args))
           (elem (if (and data (ci-pair args) (/= (ci-name (ci-car args)) "*")) (ca-element-kind s (ci-car args)) "*"))
           (length0 (ci-car dims)))
      (and (or (and array (or (/= name "simple-array") (not (ca-view? x)))) (and (not array) (cf-type s x (node name))))
           (or (= elem "*") (= elem (cq-element x))
               (and (= elem "base-char") (= (tag x) "text")))
           (cond ((or (ci-null dims) (= (ci-name length0) "*")) true)
                 ((dl-number? length0)
                  (if array (= (decimal (size shape)) (tag length0))
                    (and (= (size shape) 1) (= (get shape 0) (tag length0)))))
                 (array
                   (let ((pattern (ci-pack s length0)))
                     (and (= (size pattern) (size shape))
                       (fold (i 0 (size shape)) (ok true)
                         (and ok (or (= (ci-name (at pattern i)) "*") (= (get pattern i) (get shape i))))))))
                 (else false))))))
 ; COPY-SEQ returns a fresh simple sequence of the active length and
; original element representation, including uninhabited NIL storage.
(defun cq-copy-seq ((s node) (args node)) node
  (let ((x (ci-arg args 0)))
    (cond ((/= (size args) 1) (ci-bad s "copy-seq"))
          ((not (cf-type s x (node "sequence"))) (ci-wrong s "copy-seq" x "sequence"))
          ((and (ca-vector-view? x) (= (cq-element x) "nil"))
           (two "array" (one "vector" (ca-view-length x)) (node "nil-data")))
          ((or (ca-vector-view? x) (sh-pointer? x)) (ca-convert s (cq-element x) (cf-sequence s x)))
          ((cf-array? x) (copy x))
          (else (dl-suffix (ci-pack s x) 0)))))
(defun cq-make-type-error ((s node) (datum node) (expected node)) node
  (ci-exit s "error" (node "type-error")
    (add (add (two "condition" (node "type-error") (node "make-sequence")) datum) expected)))
(defun cq-fixed-length ((type node) (name str)) node
  (if (not (ci-pair type)) (missing)
    (let ((dim (ci-first type (if (ci-has " vector array simple-array " name) 2 1))))
      (cond ((ci-has " array simple-array " name)
             (if (and (ci-pair dim) (ci-null (ci-cdr dim))) (ci-car dim) (missing)))
            ((ci-has " vector simple-vector string simple-string base-string simple-base-string bit-vector simple-bit-vector " name) dim)
            (else (missing))))))
(defun cq-length-condition ((s node) (n node) (required node)) node
  (cq-make-type-error s n (ci-two (ci-cl-symbol s "eql") required)))
(defun cq-result-type-name ((type node)) str
  (if (and (= (tag type) "class") (= (size type) 1)) (get type 0)
    (ci-name (if (ci-pair type) (ci-car type) type))))
; This describes the sequence constructors implemented by this image.
; ARRAY and SIMPLE-ARRAY alone do not constrain the rank to one.
(defun cq-result-type? ((type node)) bool
  (let ((name (cq-result-type-name type)))
    (cond ((not (or (dl-kind type "symbolp") (ci-pair type) (and (= (tag type) "class") (= (size type) 1)))) false)
          ((ci-has " array simple-array " name)
           (let ((dim (if (ci-pair type) (ci-first type 2) (ci-nil))))
             (or (= (tag dim) "1") (and (ci-pair dim) (ci-null (ci-cdr dim))))))
          (else (ci-has " list cons null string base-string simple-string simple-base-string vector bit-vector simple-vector simple-bit-vector " name)))))
(defun cq-invalid-result-type ((s node) (type node)) node
  (cq-make-type-error s (if (and (= (tag type) "class") (= (size type) 1)) (ci-cl-symbol s (get type 0)) type)
    (ci-two (ci-cl-symbol s "satisfies") (ci-intern (ci-package s "lispect-sb") "sequence-result-type-p"))))
(defun cq-make ((s node) (type node) (n node) (initial node)) node
  (let ((resolved (cf-resolve-defined-type s type "recursive type expansion limit")))
    (if (ci-ok s) (cq-make-expanded s resolved n initial) (ci-nil))))
(defun cq-make-expanded ((s node) (type node) (n node) (initial node)) node
  (cq-build-sequence s type n initial (missing)))
; MERGE and CONCATENATE have already collected the elements. Share
; MAKE-SEQUENCE's type expansion, length checks and storage selection.
(defun cq-from-items ((s node) (type node) (items node)) node
  (let ((resolved (cf-resolve-defined-type s type "recursive type expansion limit")))
    (if (ci-ok s) (cq-build-sequence s resolved (iv-num (size items)) (missing) items)
      (ci-nil))))
(defun cq-build-sequence ((s node) (type node) (n node) (initial node) (items node)) node
  (let* ((name (cq-result-type-name type))
         (required (cq-fixed-length type name))
         (elem (if (and (ci-pair type) (ci-pair (ci-cdr type))) (ca-element-kind s (ci-first type 1)) "t"))
         (kind (cond ((ci-has " string base-string simple-string simple-base-string " name) "character")
                     ((ci-has " bit-vector simple-bit-vector " name) "bit")
                     ((ci-has " vector array simple-array " name) elem)
                     (else "t")))
         (init (if (found initial) initial (cond ((sa-numeric-kind? kind) (sa-numeric-zero kind)) ((= kind "bit") (iv-num 0))
                  ((or (= kind "character") (= kind "base-char")) (one "char" (node " "))) (else (ci-nil))))))
    (cond ((not (cq-result-type? type)) (cq-invalid-result-type s type))
          ((or (not (integer? (tag n))) (< (pos n) 0) (>= (pos n) (ca-size-limit)))
           (cq-make-type-error s n (dl-pair (ci-cl-symbol s "integer") (ci-two (iv-num 0) (iv-num (- (ca-size-limit) 1))))))
          ((and (found required) (dl-number? required) (not (ci-eql required n))) (cq-length-condition s n required))
          ((and (= name "cons") (= (pos n) 0))
           (cq-make-type-error s n (ci-two (ci-cl-symbol s "integer") (iv-num 1))))
          ((and (= name "null") (/= (pos n) 0)) (cq-length-condition s n (iv-num 0)))
          ((or (= name "list") (= name "cons") (= name "null"))
           (if (found items) (dl-suffix items 0) (dl-make-list n init)))
          ((ci-has " array simple-array string base-string simple-string simple-base-string vector bit-vector simple-vector simple-bit-vector " name)
           (let ((v (ca-convert s kind (if (found items) items (dl-make-vector n init)))))
             (if (and (ci-ok s) (ci-pair type) (not (cf-type s v type))) (cq-make-type-error s v type) v)))
          (else (cq-invalid-result-type s type)))))
(defun cq-merge ((s node) (env node) (args node)) node
  (let* ((type (ci-arg args 0)) (left (cf-sequence s (ci-arg args 1))) (right (cf-sequence s (ci-arg args 2)))
         (pred (ci-arg args 3)) (key (ci-opt args 4 "key" (ci-nil))) (out (node "vector"))
         (i (iv-num 0)) (j (iv-num 0)))
    (when (< (size args) 4) (ci-bad s "merge") (progn0))
    (while (and (or (< (pos i) (size left)) (< (pos j) (size right))) (ci-budget s))
      (if (or (= (pos i) (size left))
              (and (< (pos j) (size right))
                (dl-truth (dl-primary (ce-call s env pred
                  (two "args" (cq-key s env key (at right (pos j))) (cq-key s env key (at left (pos i)))))))))
        (progn (push! out (at right (pos j))) (move j (+ 1 (pos j))))
        (progn (push! out (at left (pos i))) (move i (+ 1 (pos i))))))
    (cq-from-items s type out)))
(defun cq-adjust-fill ((s node) (a node) (opts node)) node
  (let ((fill (ci-opt opts 0 "fill-pointer" (ci-nil))))
    (if (ci-null fill)
      (cond ((ca-view-fill? a) (ca-view-length a)) ((sh-pointer? a) (sh-count a)) (else (ci-nil)))
      fill)))
(defun cq-adjust-setup ((s node) (a node) (dims node) (opts node)) node
  (let* ((kind (ci-opt opts 0 "element-type" (ca-element-form s (cq-element a))))
         (setup (add (add (one "args" dims) (ci-keyword s "element-type")) kind))
         (fill (cq-adjust-fill s a opts)))
    (when (ca-adjustable? a) (push! setup (ci-keyword s "adjustable")) (push! setup (ci-yes)))
    (push! setup (ci-keyword s "fill-pointer")) (push! setup fill)
    (each opts (lambda ((v node)) unit (push! setup v)))
    setup))
; Translate one new row-major coordinate back to the old dimensions.
(defun cq-overlap-index ((old node) (shape node) (i i64)) i64
  (let ((remains (iv-num i)) (stride (iv-num 1)))
    (fold (j 0 (size shape)) (index 0)
      (let* ((dim (- (- (size shape) 1) j)) (limit (pos (at shape dim)))
             (bound (pos (at old dim))) (coord (rem (pos remains) limit))
             (offset (* coord (pos stride))))
        (move remains (/ (pos remains) limit)) (move stride (* (pos stride) bound))
        (if (or (< index 0) (>= coord bound)) -1 (+ index offset))))))
(defun cq-copy-overlap ((s node) (a node) (fresh node)) node
  (let ((old (cq-shape a)) (shape (cq-shape fresh)) (from (ca-array-values s a)))
    (fold (i 0 (ca-total fresh)) (k 0)
      (let ((index (cq-overlap-index old shape i)))
        (when (and (ci-ok s) (>= index 0) (< index (size from)))
          (ca-linear-write s fresh (iv-num i) (at from index)) (progn0)) 0))
    fresh))
(defun cq-adjust-commit ((s node) (a node) (fresh node)) node
  (if (not (ci-ok s)) (ci-nil)
    (if (ca-adjustable? a)
      (progn (fold (i 0 6) (n 0) (set-at! a i (at fresh i)) 0) a)
      fresh)))
(defun cq-adjust-cycle? ((s node) (a node) (target node)) bool
  (let ((base (dl-box target)))
    (while (and (ca-displaced? (at base 0)) (not (same-node? a (at base 0))) (ci-budget s))
      (dl-store base (at (at base 0) 2)))
    (same-node? a (at base 0))))
(defun cq-adjust-options? ((args node)) bool
  (and (>= (size args) 2) (= (rem (- (size args) 2) 2) 0)
    (let ((allow (not (ci-null (ci-opt args 2 "allow-other-keys" (ci-nil))))))
      (fold (i 0 (/ (- (size args) 2) 2)) (ok true)
        (let ((k (at args (+ 2 (* i 2)))))
          (and ok (dl-kind k "symbolp")
               (or allow (ci-has " element-type initial-element initial-contents fill-pointer displaced-to displaced-index-offset allow-other-keys " (ci-kw k)))))))))
(defun cq-adjust ((s node) (a node) (dims node) (args node)) node
  (if (not (cf-array? a)) (ci-wrong s "adjust-array" a "array")
    (let* ((old (cq-shape a)) (shape (if (dl-number? dims) (one "vector" dims) (ci-pack s dims)))
           (opts (dx-tail args 2)) (contents (ci-opt opts 0 "initial-contents" (missing)))
           (displaced (ci-opt opts 0 "displaced-to" (ci-nil)))
           (kind (ca-element-kind s (ci-opt opts 0 "element-type" (ca-element-form s (cq-element a))))))
      (cond ((/= (size old) (size shape)) (ci-error s "error" "array rank change"))
            ((/= kind (cq-element a)) (ci-error s "error" "adjust-array element type"))
            ((and (ca-adjustable? a) (cq-adjust-cycle? s a displaced)) (ci-error s "error" "circular displacement"))
            (else (let ((fresh (ca-make s "make-array" (cq-adjust-setup s a dims opts))))
                    (when (and (ci-ok s) (not (found contents)) (ci-null displaced))
                      (cq-copy-overlap s a fresh) (progn0))
                    (cq-adjust-commit s a fresh)))))))

; Exact built-in comparator/key pairs have no user callbacks. Resolve
; symbolic designators exactly as ce-call does, preserving shadowing.
(defun cq-builtin-designator? ((s node) (env node) (fn node) (name str)) bool
  (let ((f (if (= (tag fn) "sym") (ce-function s env fn false) fn)))
    (or (and (= (tag f) "builtin") (= (get f 0) name))
        (and (= (tag fn) "sym") (not (found f)) (= (ci-key fn) name)))))
(defun cq-radix-key? ((item node)) bool
  (let ((k (ci-car item)))
    (and (ci-pair item) (integer? (tag k))
         (>= (pos k) 0) (< (pos k) 4194304)
         (= (tag k) (decimal (pos k))))))
(defun cq-radix-eligible? ((s node) (xs node)) bool
  (let ((i (iv-num 0)))
    (while (and (< (pos i) (size xs)) (ci-budget s)
                (cq-radix-key? (at xs (pos i))))
      (move i (+ 1 (pos i))))
    (and (ci-ok s) (= (pos i) (size xs)))))
; Stable counting pass over eleven bits. Each inspection and placement
; retains a real evaluation-budget charge; no callbacks are skipped except
; the exact built-in CAR and < proven by the caller.
(defun cq-radix-digit ((item node) (scale i64)) i64
  (rem (/ (pos (ci-car item)) scale) 2048))
(defun cq-radix-pass ((s node) (src node) (dst node) (scale i64)) unit
  (let ((counts (node "")) (n (size src)) (i (iv-num 0)) (total (iv-num 0)))
    (fold (j 0 2048) (unused 0) (push! counts (iv-num 0)) 0)
    (while (and (< (pos i) n) (ci-budget s))
      (let ((cell (at counts (cq-radix-digit (at src (pos i)) scale))))
        (move cell (+ (pos cell) 1)))
      (move i (+ 1 (pos i))))
    (fold (j 0 2048) (unused 0)
      (let* ((cell (at counts j)) (v (pos cell)))
        (move cell (pos total)) (move total (+ (pos total) v))) 0)
    (move i 0)
    (while (and (< (pos i) n) (ci-budget s))
      (let* ((v (at src (pos i))) (cell (at counts (cq-radix-digit v scale))))
        (set-at! dst (pos cell) v) (move cell (+ (pos cell) 1)))
      (move i (+ 1 (pos i))))))
(defun cq-radix-sort ((s node) (xs node)) node
  (let ((a (copy xs)) (b (copy xs)))
    (cq-radix-pass s a b 1)
    (cq-radix-pass s b a 2048)
    a))

; Stable bottom-up merge. Alternate two buffers so sorting never needs a
; recursive call per element and the key functions see the original values.
(defun cq-sort ((s node) (env node) (args node)) node
  (let* ((orig (ci-arg args 0)) (fn (ci-arg args 1)) (key (ci-opt args 2 "key" (ci-nil)))
         (xs (cf-sequence s orig)) (n (size xs)) (width (iv-num 1)) (buf (two "" (copy xs) (copy xs))))
    (when (< (size args) 2) (ci-bad s "sort") (progn0))
    (if (and (>= n 256) (cq-builtin-designator? s env fn "<")
             (cq-builtin-designator? s env key "car") (cq-radix-eligible? s xs))
        (let ((sorted (cq-radix-sort s xs)))
          (if (ci-ok s) (cq-output s orig sorted true) (ci-nil)))
        (progn
    (while (and (ci-ok s) (< (pos width) n))
      (let ((src (at buf 0)) (dst (at buf 1)) (w (pos width)))
        (fold (block 0 (/ (+ n (- (* 2 w) 1)) (* 2 w))) (k 0)
          (let* ((start (* (* block 2) w)) (mid (dt-min n (+ start w))) (end (dt-min n (+ mid w)))
                 (i (iv-num start)) (j (iv-num mid)))
            (fold (at0 start end) (u 0)
              (when (ci-budget s)
                (let ((next (if (or (= (pos i) mid)
                          (and (< (pos j) end)
                            (dl-truth (dl-primary (ce-call s env fn
                              (two "args" (cq-key s env key (at src (pos j))) (cq-key s env key (at src (pos i)))))))))
                         j i)))
                  (set-at! dst at0 (at src (pos next))) (move next (+ 1 (pos next))))) 0)) 0)
        (set-at! buf 1 src) (set-at! buf 0 dst) (move width (* 2 w))))
    (if (ci-ok s) (cq-output s orig (at buf 0) true) (ci-nil))))))
