; Unicode ranges are sorted by scalar. Rows contain inclusive endpoints,
; general category class, case deltas and the origin of a decimal run.
(defun sp-field-at ((data str) (mid i64) (field i64)) i64
  (let ((offset (+ (* 42 mid) (* 7 field))))
    (- (integer (slice data offset (+ offset 7))) 1114112)))
(defun sp-range ((s node) (code i64) (lo i64) (hi i64)) node
  (if (>= lo hi) (missing)
    (let* ((mid (/ (+ lo hi) 2)) (index (at s 29)) (key (decimal mid))
           (cached (ci-get (at index 1) key))
           (row (if (found cached) cached
                  (ci-put (at index 1) key
                    (fold (j 0 6) (v (node "range")) (add v (iv-num (sp-field-at (get index 0) mid j))))))))
      (cond ((< code (pos (at row 0))) (sp-range s code lo mid))
            ((> code (pos (at row 1))) (sp-range s code (+ mid 1) hi))
            (else row)))))
(defun sp-char-range ((s node) (code i64)) node
  (let* ((slot (logand code 255)) (cache (at s 33)) (old (at cache slot)))
    (if (and (found old) (<= (pos (at old 0)) code) (>= (pos (at old 1)) code)) old
      (let ((v (sp-range s code 0 (pos (at s 29)))))
        (when (found v) (set-at! cache slot (share v))) v))))
(defun sp-ucd ((s node) (v node)) node
  (let ((n (sp-char-code s v)))
    (if (ci-ok s) (sp-char-range s (pos n)) (missing))))
(defun sp-category ((s node) (v node)) node
  (let ((r (sp-ucd s v))) (if (found r) (at r 2) (iv-num 99))))
(defun sp-ucd-digit ((s node) (v node)) node
  (let ((r (sp-ucd s v)))
    (if (and (found r) (= (get r 2) "13"))
      (iv-num (- (pos (dl-char-code v)) (pos (at r 5)))) (ci-nil))))
(defun sp-code-case ((s node) (n i64)) node
  (let ((r (sp-char-range s n)))
    (if (or (not (found r)) (and (= (get r 3) "0") (= (get r 4) "0"))) (ci-nil)
      (let* ((upper (+ n (pos (at r 3)))) (lower (+ n (pos (at r 4))))
             (up (sp-char-range s upper)) (down (sp-char-range s lower)))
        ; Common Lisp pairs reversible, single-character case mappings.
        (if (and (or (= n upper) (= n lower)) (found up) (found down)
                 (= lower (+ upper (pos (at up 4)))) (= upper (+ lower (pos (at down 3)))))
          (two "vector" (iv-num lower) (iv-num upper)) (ci-nil))))))
(defun sp-case-info ((s node) (v node)) node
  (let ((code (sp-char-code s v))) (if (ci-ok s) (sp-code-case s (pos code)) (ci-nil))))
; SBCL src/code/target-char.lisp EQUAL-CHAR-CODE uses the lower member
; of a case pair for ordering, including when comparing with punctuation.
(defun sp-equal-char-code ((s node) (n i64)) i64
  (if (< n 128) (if (and (>= n 65) (<= n 90)) (+ n 32) n)
    (let ((info (sp-code-case s n)))
      (if (not (ci-null info)) (pos (at info 0))
        ; Titlecase letters map to both members without being either one.
        (let ((r (sp-char-range s n)))
          (if (and (found r) (/= (get r 3) "0") (/= (get r 4) "0"))
            (+ n (pos (at r 4))) n))))))
(defun sp-order-code ((s node) (v node) (fold-case bool)) i64
  (let ((n (pos (dl-char-code v)))) (if fold-case (sp-equal-char-code s n) n)))
; TWO-ARG-CHAR-EQUAL-INLINE uses the base-char XOR test before looking
; up Unicode. A titlecase letter may differ from both members of its pair.
(defun sp-two-char-equal ((s node) (a i64) (b i64)) bool
  (cond ((= a b) true)
        ((< a 128) (and (< b 128) (= (logxor a b) 32) (> (+ a b) 161) (< (+ a b) 213)))
        ((< b 128) false)
        (else (= (sp-equal-char-code s a) (sp-equal-char-code s b)))))
(defun sp-char ((s node) (v node) (idx node)) node
  (cond ((sh-buffer? v) (cf-index s (at v 1) idx))
        ((/= (tag v) "text") (ci-wrong s "char" v "string"))
        ((or (not (integer? (tag idx))) (< (pos idx) 0)) (ci-type-error s "character index"))
        (else (let ((j (iv-num 0)) (p (iv-num 0)) (text (get v 0)))
                (while (and (< (pos p) (bytes text)) (< (pos j) (pos idx)))
                  (move p (sp-next-char text (pos p))) (move j (+ (pos j) 1)))
                (if (>= (pos p) (bytes text)) (ci-type-error s "character index")
                  (one "char" (node (slice text (pos p) (sp-next-char text (pos p))))))))))
(defun sp-next-char ((text str) (start i64)) i64
  (let ((p (iv-num (+ 1 start))))
    (while (and (< (pos p) (bytes text)) (= (logand (byte-at text (pos p)) 192) 128))
      (move p (+ 1 (pos p)))) (pos p)))
(defun sp-text ((s node) (v node)) node
  (cond ((and (cf-nil-vector? v) (= (pos (ca-view-length v)) 0)) (dl-text ""))
        ((cf-string-object? v) (cf-string-text s v)) ((= (tag v) "char") (dl-text (get v 0)))
        ((dl-kind v "symbolp") (dl-text (cs-spelling v)))
        (else (ci-wrong s "string designator" v "string-designator") (dl-text ""))))
 ; Transform one character using the same reversible case pairs as
; character comparison. Uncased Unicode characters remain unchanged.
(defun sp-case-character ((s node) (c node) (upper bool)) node
  (let ((info (sp-case-info s c)))
    (if (ci-null info) c (ca-char s (at info (if upper 1 0))))))
; Each word starts at the first alphanumeric character in the selected
; range; a leading digit belongs to that word.
(defun sp-case-range ((s node) (items node) (lo i64) (hi i64) (op str)) node
  (let ((out (copy items)) (capitalize (or (= op "string-capitalize") (= op "nstring-capitalize"))) (new-word (iv-num 1)))
    (fold (i lo hi) (dummy 0)
      (let* ((c (at items i)) (category (pos (sp-category s c)))
             (alpha (or (< category 5) (= category 13))))
        (set-at! out i (sp-case-character s c (if capitalize (= (pos new-word) 1) (or (= op "string-upcase") (= op "nstring-upcase")))))
        (move new-word (if alpha 0 1))) 0)
    out))
(defun sp-string-case-bounds ((s node) (args node) (n i64)) node
  (let* ((a (ci-opt args 1 "start" (iv-num 0))) (end (ci-opt args 1 "end" (ci-nil)))
         (b (if (ci-null end) (iv-num n) end)))
    (if (and (integer? (tag a)) (integer? (tag b)) (>= (dl-cmp a (iv-num 0)) 0)
             (<= (dl-cmp a b) 0) (<= (dl-cmp b (iv-num n)) 0))
      (two "bounds" a b) (ci-type-error s "string bounds"))))
(defun sp-string-case ((s node) (op str) (args node)) node
  (if (= (size args) 0) (ci-bad s op)
    (let* ((x (ci-arg args 0)) (destructive (begins op "nstring-"))
           (allowed (two "keys" (ci-keyword s "start") (ci-keyword s "end")))
           (empty-nil (and (ca-vector-view? x) (= (cq-element x) "nil") (= (pos (ca-view-length x)) 0))))
      (ce-validate-key-tail s allowed false args 1)
      (cond ((not (ci-ok s)) (ci-nil))
            ((and destructive (not (or (cf-string-object? x) empty-nil))) (ci-wrong s op x "string"))
            (else
              (let* ((v (if empty-nil (dl-text "") (sp-text s x)))
                     (items (cf-sequence s v)) (bounds (sp-string-case-bounds s args (size items))))
                (if (not (ci-ok s)) (ci-nil)
                  (let ((out (sp-case-range s items (pos (at bounds 0)) (pos (at bounds 1)) op)))
                    (if (not (ci-ok s)) (ci-nil)
                      (if destructive (cq-output s x out true) (ca-text s out)))))))))))
(defun sp-relation ((op str) (cmp i64)) bool
  (cond ((or (= op "=") (= op "-equal")) (= cmp 0))
        ((or (= op "/=") (= op "-not-equal")) (/= cmp 0))
        ((or (= op "<") (= op "-lessp")) (< cmp 0))
        ((or (= op ">") (= op "-greaterp")) (> cmp 0))
        ((or (= op "<=") (= op "-not-greaterp")) (<= cmp 0))
        ((or (= op ">=") (= op "-not-lessp")) (>= cmp 0))
        (else false)))
(defun sp-compare-codes ((op str) (codes node) (distinct bool)) bool
  (fold (i 1 (size codes)) (ok true)
    (and ok (fold (j (if distinct 0 (- i 1)) i) (match true)
      (and match (sp-relation op (- (pos (at codes j)) (pos (at codes i)))))))))
(defun sp-char-order ((s node) (name str) (args node)) node
  (let* ((op (slice name 4 (bytes name))) (n (size args)) (codes (node ""))
         (distinct (or (= op "/=") (= op "-not-equal")))
         (pair (and (= n 2) (or (= op "-equal") (= op "-not-equal"))))
         (fold-case (and (not pair) (begins op "-"))))
    (when (= n 0) (ci-bad s name) (progn0))
    (each args (lambda ((v node)) unit
      (if (= (tag v) "char") (push! codes (iv-num (sp-order-code s v fold-case)))
        (progn (ci-wrong s name v "character") (progn0)))))
    (dl-bool (and (ci-ok s)
      (if pair (/= distinct (sp-two-char-equal s (pos (at codes 0)) (pos (at codes 1))))
        (sp-compare-codes op codes distinct))))))
(defun sp-string-order ((s node) (name str) (a node) (b node) (start1 node) (end1 node) (start2 node) (end2 node)) node
  (let* ((x (sp-text s a)) (y (sp-text s b)) (op (slice name 6 (bytes name)))
         (equal (or (= op "=") (= op "-equal"))) (ignore (begins op "-")))
    (if (and equal (ci-null end1) (ci-null end2) (= (tag start1) "0") (= (tag start2) "0")
             (or (not ignore) (= (get x 0) (get y 0)))) (dl-bool (= (get x 0) (get y 0)))
      (let* ((left (cf-sequence s x)) (right (cf-sequence s y))
             (z1 (if (ci-null end1) (iv-num (size left)) end1)) (z2 (if (ci-null end2) (iv-num (size right)) end2)))
        (if (not (and (integer? (tag start1)) (integer? (tag start2)) (integer? (tag z1)) (integer? (tag z2))
                      (<= 0 (pos start1)) (<= 0 (pos start2)) (<= (pos start1) (pos z1)) (<= (pos start2) (pos z2))
                      (<= (pos z1) (size left)) (<= (pos z2) (size right))))
          (ci-type-error s "string bounds")
          (let* ((n (- (pos z1) (pos start1))) (m (- (pos z2) (pos start2))) (i (iv-num 0)) (diff (iv-num 0)))
            (while (and (< (pos i) n) (< (pos i) m) (= (pos diff) 0))
              (move diff (- (sp-order-code s (at left (+ (pos start1) (pos i))) ignore)
                            (sp-order-code s (at right (+ (pos start2) (pos i))) ignore)))
              (when (= (pos diff) 0) (move i (+ 1 (pos i)))))
            (if (sp-relation op (if (= (pos diff) 0) (- n m) (pos diff)))
              (if equal (ci-yes) (iv-num (+ (pos start1) (pos i)))) (ci-nil))))))))
(defun sp-trim ((s node) (bag node) (string node) (left node) (right node)) node
  (let* ((chars (cf-sequence s bag)) (v (sp-text s string)) (items (cf-sequence s v))
         (lo (iv-num 0)) (hi (iv-num (size items))))
    (when (dl-truth left)
      (while (and (< (pos lo) (pos hi)) (fold (j 0 (size chars)) (yes false)
                    (or yes (ci-eql (at chars j) (at items (pos lo))))))
        (move lo (+ 1 (pos lo)))))
    (when (dl-truth right)
      (while (and (< (pos lo) (pos hi)) (fold (j 0 (size chars)) (yes false)
                    (or yes (ci-eql (at chars j) (at items (- (pos hi) 1))))))
        (move hi (- (pos hi) 1))))
    (cf-seq-op s "subseq" v lo hi)))

; SB-INT exports in src/cold/exports.lisp. SB-XC uses its own character
; functions so host ASCII checks do not change the target Unicode API.
(defun sp-install-character-ops ((s node)) unit
  (let ((pkg (ci-package s "sb-int")) (xc (ci-new-pkg s "sb-xc")))
    (each (read-all "char-code code-char")
      (lambda ((name node)) unit
        (let ((key (ci-key (ci-export-name xc (tag name)))))
          (ci-put (at s 18) key (one "cross-character" name)) (progn0))))
    (each (read-all "char-equal char-not-equal char-lessp char-greaterp char-not-lessp char-not-greaterp")
      (lambda ((name node)) unit
        (let ((key (ci-key (ci-export-name pkg (cat "two-arg-" (tag name))))))
          (ci-put (at s 18) key (one "two-characters" name)) (progn0))))))
(defun sp-cross-character ((s node) (op str) (args node) (x node)) node
  (cond ((/= (size args) 1) (ci-bad s op))
        ((= op "code-char") (sc-code-char s x)) (else (sc-char-code s x))))
