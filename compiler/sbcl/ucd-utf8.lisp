; Direct Lispect port of the byte rewrite loop in SBCL's
; tools-for-build/ucd.lisp WITH-INPUT-UTF8-FILE. Preserve its five
; replacement counters and its exact octet acceptance rules. This is
; an explicit bootstrap utility, not a special case in the CL evaluator.
(defun su-read-octet ((s node) (data node) (cursor node)) i64
  (if (>= (pos cursor) (size data)) -1
    (let ((v (at data (pos cursor))))
      (move cursor (+ 1 (pos cursor)))
      (if (and (integer? (tag v)) (<= 0 (pos v)) (<= (pos v) 255))
        (pos v) (progn (ci-type-error s "UCD expected octet") -1)))))
(defun su-marker ((kind i64)) str
  (cond ((= kind 0) "<eszet>") ((= kind 1) "<registered>") ((= kind 2) "<copyright>")
        ((= kind 3) "<ldquo>") (else "<rdquo>")))
(defun su-replacement ((out node) (counts node) (kind i64)) unit
  (let ((marker (su-marker kind)))
    (move (at counts kind) (+ 1 (pos (at counts kind))))
    (fold (i 0 (bytes marker)) (dummy 0) (push! out (iv-num (byte-at marker i))) 0)
    (progn0)))
(defun su-rewrite-octet ((s node) (data node) (cursor node) (out node) (counts node) (b i64)) unit
  (cond
    ((= b 226)
     (let ((second (su-read-octet s data cursor)) (third (su-read-octet s data cursor)))
       (cond ((and (= second 128) (= third 156)) (su-replacement out counts 3))
             ((and (= second 128) (= third 157)) (su-replacement out counts 4))
             (else (ci-error s "error" "UCD unexpected continuation after #xe2") (progn0)))))
    ((= b 195)
     (if (= (su-read-octet s data cursor) 159) (su-replacement out counts 0)
       (progn (ci-error s "error" "UCD unexpected continuation after #xc3") (progn0))))
    ((= b 194)
     (let ((second (su-read-octet s data cursor)))
       (cond ((< second 0) (ci-error s "error" "UCD missing continuation after #xc2") (progn0))
             ((= second 169) (su-replacement out counts 2))
             ((= second 174) (su-replacement out counts 1))
             ; The upstream loop has no default branch for #xc2.
             (else (progn0)))))
    ((>= b 127) (ci-error s "error" "UCD unexpected non-ASCII octet") (progn0))
    (else (push! out (iv-num b)))))
(defun su-ucd-normalize-stream ((s node) (args node)) node
  (let ((in (ci-arg args 0)) (out (ci-arg args 1)))
    (if (or (/= (size args) 7) (not (sf-open? in)) (not (sf-open? out))
            (/= (tag in) "binary-input") (/= (tag out) "binary-output")
            (not (sf-octet-type? (at in 3))) (not (sf-octet-type? (at out 3)))
            (not (fold (i 2 7) (ok true)
                    (let ((x (at args i))) (and ok (integer? (tag x)) (>= (pos x) 0))))))
      (ci-type-error s "UCD normalization streams/counts")
      (let ((data (at in 0)) (cursor (at in 1)) (next (node "binary"))
            (counts (fold (i 0 5) (v (node "counts")) (add v (iv-num 0)))))
        (while (and (ci-ok s) (< (pos cursor) (size data)))
          (let ((b (su-read-octet s data cursor)))
            (when (ci-ok s) (su-rewrite-octet s data cursor next counts b))))
        (fold (i 0 5) (dummy 0)
          (when (and (ci-ok s) (/= (pos (at counts i)) (pos (at args (+ i 2)))))
            (ci-error s "error" (cat "UCD unexpected count for " (su-marker i))) (progn0)) 0)
        (when (ci-ok s) (each next (lambda ((b node)) unit (push! (at out 0) b))))
        (ci-nil)))))

; Direct port of WITH-INPUT-ARBITRARY-UTF8-FILE. Unlike the counted
; normalizer, this deliberately discards every octet >= #x7f.
(defun su-ucd-filter-ascii-stream ((s node) (args node)) node
  (let ((in (ci-arg args 0)) (out (ci-arg args 1)))
    (if (or (/= (size args) 2) (not (sf-open? in)) (not (sf-open? out))
            (/= (tag in) "binary-input") (/= (tag out) "binary-output")
            (not (sf-octet-type? (at in 3))) (not (sf-octet-type? (at out 3))))
      (ci-type-error s "UCD ASCII filter streams")
      (let ((data (at in 0)) (cursor (at in 1)) (next (node "binary")))
        (while (and (ci-ok s) (< (pos cursor) (size data)))
          (let ((b (su-read-octet s data cursor)))
            (when (and (ci-ok s) (< b 127)) (push! next (iv-num b)))))
        (when (ci-ok s) (each next (lambda ((b node)) unit (push! (at out 0) b))))
        (ci-nil)))))

; Direct implementation of the pinned UCD SPLIT-STRING loop. Byte offsets
; are safe because the separator is a complete UTF-8 character; preserve
; empty fields (including leading, adjacent and trailing separators).
(defun su-split-fields ((text str) (delimiter str)) node
  (let ((parts (node "fields")) (start (iv-num 0)) (width (bytes delimiter)))
    (fold (i 0 (bytes text)) (dummy 0)
      (when (and (>= i (pos start)) (= (byte-at text i) (peek delimiter 0))
                 (<= (+ i width) (bytes text))
                 (= (slice text i (+ i width)) delimiter))
        (push! parts (dl-text (slice text (pos start) i)))
        (move start (+ i width))) 0)
    (push! parts (dl-text (slice text (pos start) (bytes text))))
    (dl-suffix parts 0)))
(defun su-ucd-split-string ((s node) (args node)) node
  (let ((text (ci-arg args 0)) (delimiter (ci-arg args 1)))
    (if (and (= (size args) 2) (= (tag text) "text") (= (tag delimiter) "char")
             (> (bytes (get delimiter 0)) 0))
      (su-split-fields (get text 0) (get delimiter 0))
      (ci-type-error s "UCD split string/character"))))

; Parse one property section from the pinned UCD input syntax. The second
; equals sign ends the section, even when it occurs inside a comment.
(defun su-property-separator? ((line str)) bool
  (>= (fold (i 0 (bytes line)) (n 0) (+ n (if (= (byte-at line i) 61) 1 0))) 2))
(defun su-property-field-end ((line str) (octet i64)) i64
  (fold (i 0 (bytes line)) (n (bytes line))
    (if (and (= n (bytes line)) (= (byte-at line i) octet)) i n)))
(defun su-property-range ((s node) (entry str)) node
  (let* ((text (slice entry 0 (su-property-field-end entry 59)))
         (parts (ci-pack s (su-split-fields text "."))))
    (if (or (< (size parts) 1) (> (size parts) 3)) (ci-bad s "UCD property range")
      (let* ((head (get (at parts 0) 0))
             (lo (dl-primary (sh-int-scan s head 0 (bytes head) 16 false true)))
             (hi (if (= (size parts) 3)
                   (let ((tail (get (at parts 2) 0)))
                     (dl-primary (sh-int-scan s tail 0 (su-property-field-end tail 32) 16 false true)))
                   lo)))
        (two "range" lo hi)))))
(defun su-ucd-property-values ((s node) (args node)) node
  (let ((in (ci-arg args 0)))
    (if (or (/= (size args) 1) (/= (tag in) "input-stream")
            (/= (get in 0) "text") (and (sf-file? in) (not (sf-open? in))))
      (ci-type-error s "UCD property input stream")
      (let* ((text (cp-text (at in 0))) (cursor (at in 1))
             (v (sh-vector s (one "vector" (ci-nil)) (iv-num 0) (ci-yes) "t"))
             (done (node "no")))
        (while (and (ci-ok s) (< (pos cursor) (bytes text)) (= (tag done) "no"))
          (let* ((line (get (dl-primary (ct-buffered-line s text cursor false (ci-nil))) 0))
                 (entry (slice line 0 (su-property-field-end line 35))))
            (cond ((su-property-separator? line) (set-tag! done "yes"))
                  ((/= entry "")
                   (let ((range (su-property-range s entry)))
                     (when (ci-ok s) (sh-vector-op s "vector-push-extend" (at range 0) v)
                                     (sh-vector-op s "vector-push-extend" (at range 1) v) (progn0))))
                  (else (progn0)))))
        (if (ci-ok s) v (ci-nil))))))

; Intern the pinned UCD nine-field misc record, preserving zero and order.
(defun su-ucd-hash-misc ((s node) (args node)) node
  (let ((table (ci-arg args 0)) (vector (ci-arg args 1)))
    (if (or (/= (size args) 11) (/= (tag table) "hash") (/= (tag vector) "fill-vector"))
      (ci-type-error s "UCD misc table arguments")
      (let* ((key (dl-suffix args 2)) (old (cf-hash-value s table key)))
        (if (found old) old
          (let ((index (iv-num (pos (at vector 0)))))
            (cf-hash-set s table key index)
            (if (ci-null (sh-vector-op s "vector-push" key vector))
              (ci-error s "error" "Misc table too small.") index)))))))
(defun su-ucd-range-member ((s node) (args node)) node
  (let ((item (ci-arg args 0)) (ranges (ci-arg args 1)))
    (if (or (/= (size args) 2) (not (integer? (tag item))) (/= (tag ranges) "vector")
            (/= (rem (size ranges) 2) 0))
      (ci-type-error s "UCD ordered ranges arguments")
      (let ((lo (iv-num 0)) (hi (iv-num (/ (size ranges) 2))) (hit (dl-box (ci-nil))))
        (while (and (< (pos lo) (pos hi)) (ci-null (at hit 0)) (ci-ok s))
          (let* ((mid (+ (pos lo) (/ (- (pos hi) (pos lo)) 2)))
                 (left (at ranges (* 2 mid))) (right (at ranges (+ 1 (* 2 mid)))))
            (cond ((or (not (integer? (tag left))) (not (integer? (tag right))))
                   (ci-type-error s "UCD ordered range endpoint") (progn0))
                  ((< (pos item) (pos left)) (move hi mid))
                  ((> (pos item) (pos right)) (move lo (+ 1 mid)))
                  (else (dl-store hit item) (progn0)))))
        (at hit 0)))))
(defun su-ucd-bidi-class ((cp i64)) i64
  (cond
    ((or (and (<= 1536 cp) (<= cp 1983)) (and (<= 2144 cp) (<= cp 2303)) (and (<= 64336 cp) (<= cp 64975)) (and (<= 65008 cp) (<= cp 65023)) (and (<= 65136 cp) (<= cp 65279)) (and (<= 68864 cp) (<= cp 68927)) (and (<= 69312 cp) (<= cp 69375)) (and (<= 69424 cp) (<= cp 69487)) (and (<= 126064 cp) (<= cp 126143)) (and (<= 126208 cp) (<= cp 126287)) (and (<= 126464 cp) (<= cp 126719))) 0)
    ((or (and (<= 1424 cp) (<= cp 1535)) (and (<= 1984 cp) (<= cp 2143)) (and (<= 64285 cp) (<= cp 64335)) (and (<= 67584 cp) (<= cp 68863)) (and (<= 68928 cp) (<= cp 69311)) (and (<= 69376 cp) (<= cp 69423)) (and (<= 69488 cp) (<= cp 69631)) (and (<= 124928 cp) (<= cp 126063)) (and (<= 126144 cp) (<= cp 126207)) (and (<= 126288 cp) (<= cp 126463)) (and (<= 126720 cp) (<= cp 126975))) 1)
    ((or (and (<= 8352 cp) (<= cp 8399))) 2)
    ((or (and (<= 64976 cp) (<= cp 65007)) (and (<= 65534 cp) (<= cp 65535)) (and (<= 131070 cp) (<= cp 131071)) (and (<= 196606 cp) (<= cp 196607)) (and (<= 262142 cp) (<= cp 262143)) (and (<= 327678 cp) (<= cp 327679)) (and (<= 393214 cp) (<= cp 393215)) (and (<= 458750 cp) (<= cp 458751)) (and (<= 524286 cp) (<= cp 524287)) (and (<= 589822 cp) (<= cp 589823)) (and (<= 655358 cp) (<= cp 655359)) (and (<= 720894 cp) (<= cp 720895)) (and (<= 786430 cp) (<= cp 786431)) (and (<= 851966 cp) (<= cp 851967)) (and (<= 917502 cp) (<= cp 917503)) (and (<= 983038 cp) (<= cp 983039)) (and (<= 1048574 cp) (<= cp 1048575)) (and (<= 1114110 cp) (<= cp 1114111))) 3)
    (else 4)))
(defun su-ucd-bidi-name ((idx i64)) str
  (cond ((= idx 0) "AL") ((= idx 1) "R") ((= idx 2) "ET") ((= idx 3) "BN") (else "L")))
(defun su-ucd-bidi-probe ((s node) (args node)) node
  (let ((x (ci-arg args 0)))
    (if (and (= (size args) 1) (integer? (tag x)) (<= 0 (pos x)) (<= (pos x) 1114111))
      (dl-text (su-ucd-bidi-name (su-ucd-bidi-class (pos x))))
      (ci-type-error s "UCD bidi codepoint"))))
(defun su-ucd-get ((s node) (table node) (key node) (fallback node)) node
  (let ((v (cf-hash-value s table key))) (if (found v) v fallback)))
(defun su-ucd-bidi-indexes ((s node) (table node)) node
  (fold (i 0 5) (v (node "bidi-indexes"))
    (add v (su-ucd-get s table (dl-text (su-ucd-bidi-name i)) (ci-nil)))))
(defun su-ucd-fill-point ((s node) (args node) (indexes node) (cp node)) unit
  (let ((entries (at args 1)))
    (unless (found (cf-hash-value s entries cp))
      (let* ((misc-args (two "args" (at args 2) (at args 3)))
             (bidi (at indexes (su-ucd-bidi-class (pos cp)))))
        (each (add (add (add (add (add (add (add (two "fields" (at args 4) bidi) (iv-num 0))
                       (iv-num 128)) (iv-num 0)) (su-ucd-get s (at args 5) cp (iv-num 0)))
                       (iv-num 0)) (su-ucd-get s (at args 6) cp (iv-num 0)))
                       (su-ucd-get s (at args 7) cp (iv-num 0)))
          (lambda ((x node)) unit (push! misc-args x)))
        (when (ci-ok s)
          (let* ((index (su-ucd-hash-misc s misc-args))
                 (value (ce-call s (missing) (at args 9) (two "args" (ci-keyword s "misc") index))))
            (when (ci-ok s) (cf-hash-set s entries cp value) (progn0))))))))
(defun su-ucd-fill-unallocated ((s node) (args node)) node
  (let ((limit (ci-arg args 0)))
    (if (or (/= (size args) 10) (not (integer? (tag limit))) (< (pos limit) 0) (> (pos limit) 1114111) (/= (tag (ci-arg args 8)) "hash")
            (not (fold (i 1 8) (ok true)
                    (and ok (cond ((= i 3) (= (tag (at args i)) "fill-vector"))
                                  ((= i 4) (integer? (get args i)))
                                  (else (= (tag (at args i)) "hash")))))))
      (ci-type-error s "UCD flood-fill arguments")
      (let ((indexes (su-ucd-bidi-indexes s (at args 8))))
        (fold (i 0 (+ (pos limit) 1)) (dummy 0)
          (when (and (ci-ok s) (ci-budget s)) (su-ucd-fill-point s args indexes (iv-num i))) 0)
        (ci-nil)))))
(defun su-ucd-entry? ((v node)) bool (and (= (tag v) "struct") (= (size v) 3)))
(defun su-ucd-misc-entry ((s node) (v node) (table node)) node
  (if (and (su-ucd-entry? v) (integer? (get v 1))
           (<= 0 (pos (at v 1))) (< (pos (at v 1)) (pos (at table 0))))
    (at (at table 1) (pos (at v 1))) (ci-error s "error" "UCD invalid misc index")))
(defun su-ucd-decomp-flag ((s node) (v node) (table node)) i64
  (let ((misc (su-ucd-misc-entry s v table)))
    (if (and (ci-ok s) (integer? (tag (ci-first misc 4))))
      (pos (ci-first misc 4)) (progn (ci-error s "error" "UCD invalid decomposition flag") 0))))
(defun su-ucd-expand-decomp ((s node) (decomp node) (entries node) (misc node) (out node) (depth i64)) unit
  (if (> depth 64) (progn (ci-error s "error" "UCD decomposition cycle/depth") (progn0))
    (let ((p (dl-box decomp)))
      (while (and (ci-more p) (ci-ok s) (ci-budget s))
        (let* ((cp (ci-pop p)) (ucd (su-ucd-get s entries cp (ci-nil)))
               (flag (su-ucd-decomp-flag s ucd misc)))
          (when (ci-ok s)
            (if (and (= (logand flag 128) 0) (> flag 0))
              (su-ucd-expand-decomp s (at ucd 2) entries misc out (+ depth 1))
              (push! out cp)))))
      (unless (ci-null (at p 0)) (ci-error s "error" "UCD invalid decomposition list") (progn0)))))
(defun su-ucd-expand-entry ((s node) (ucd node) (entries node) (misc node) (changed node)) unit
  (when (and (ci-ok s) (su-ucd-entry? ucd) (not (ci-null (at ucd 2)))
             (= (logand (su-ucd-decomp-flag s ucd misc) 128) 0))
    (let ((out (node "args")))
      (su-ucd-expand-decomp s (at ucd 2) entries misc out 0)
      (let ((v (dl-suffix out 0)))
        (when (and (ci-ok s) (not (ci-equal s v (at ucd 2))))
          (set-at! ucd 2 v) (move changed 1))))))
(defun su-ucd-expand-canonical ((s node) (entries node) (misc node)) unit
  (let ((changed (iv-num 1)))
    (while (and (ci-ok s) (= (pos changed) 1))
      (move changed 0)
      (each (at entries 0) (lambda ((bucket node)) unit
        (each bucket (lambda ((entry node)) unit
          (when (and (ci-ok s) (found (at entry 0)) (ci-budget s))
            (su-ucd-expand-entry s (at entry 0) entries misc changed)))))))))
(defun su-ucd-index-decomp ((s node) (ucd node) (hash node) (misc node) (decomps node)) unit
  (if (not (su-ucd-entry? ucd)) (progn (ci-error s "error" "UCD missing entry") (progn0))
    (let ((d (at ucd 2)))
      (if (not (ci-pair d)) (set-at! ucd 2 (iv-num 0))
        (let* ((items (ci-pack s d)) (flag (su-ucd-decomp-flag s ucd misc))
               (offset (iv-num (pos (if (ca-view-fill? decomps) (ca-view-length decomps) (sh-count decomps))))))
          (when (and (ci-ok s) (= (logand flag 128) 0))
            (let ((fields (ci-pack s (su-ucd-misc-entry s ucd misc)))
                  (args (two "args" hash misc)))
              (when (ci-ok s)
                (set-at! fields 4 (iv-num (size items)))
                (each fields (lambda ((x node)) unit (push! args x)))
                (set-at! ucd 1 (su-ucd-hash-misc s args)))))
          (when (ci-ok s)
            (each items (lambda ((cp node)) unit
              (when (ci-ok s)
                (if (ca-view-fill? decomps)
                  (ca-view-vector-op s "vector-push-extend" cp decomps (two "args" cp decomps))
                  (sh-vector-op s "vector-push-extend" cp decomps)) (progn0))))
            (set-at! ucd 2 offset)))))))
(defun su-ucd-fixup-decompositions ((s node) (args node)) node
  (let ((entries (ci-arg args 0)) (hash (ci-arg args 1)) (misc (ci-arg args 2))
        (decomps (ci-arg args 3)))
    (if (or (/= (size args) 4) (/= (tag entries) "hash") (/= (tag hash) "hash")
            (/= (tag misc) "fill-vector") (not (or (= (tag decomps) "fill-vector") (ca-view-fill? decomps))))
      (ci-type-error s "UCD decomposition tables")
      (progn
        (su-ucd-expand-canonical s entries misc)
        (fold (i 0 (pos (at entries 1))) (dummy 0)
          (when (and (ci-ok s) (ci-budget s))
            (su-ucd-index-decomp s (su-ucd-get s entries (iv-num i) (ci-nil)) hash misc decomps)) 0)
        (ci-nil)))))
(defun su-ucd-fix-age-point ((s node) (args node) (cp node) (true-age node)) unit
  (let* ((entries (at args 0)) (hash (at args 1)) (table (at args 2))
         (old (su-ucd-get s entries cp (ci-nil))) (misc (su-ucd-misc-entry s old table)))
    (when (and (ci-ok s) (not (ci-eql (ci-first misc 8) true-age)))
      (let ((fields (ci-pack s misc)) (call-args (two "args" hash table)))
        (set-at! fields 8 true-age)
        (each fields (lambda ((x node)) unit (push! call-args x)))
        (let ((index (su-ucd-hash-misc s call-args)))
          (when (ci-ok s)
            (cf-hash-set s entries cp (add (two "struct" (at old 0) index) (at old 2))) (progn0)))))))
(defun su-ucd-age-pairs ((s node) (ages node)) node
  (let ((pairs (node "args")))
    (each (at ages 0) (lambda ((bucket node)) unit
      (each bucket (lambda ((entry node)) unit
        (when (and (ci-ok s) (found (at entry 0)) (ci-budget s))
          (let ((cp (at entry 1)))
            (if (and (integer? (tag cp)) (<= 0 (pos cp)) (<= (pos cp) 1114111)
                     (= (tag cp) (decimal (pos cp))))
              (push! pairs (dl-pair cp (at entry 0)))
              (progn (ci-type-error s "UCD age codepoint") (progn0)))))))))
    (if (ci-ok s) (cq-radix-sort s pairs) pairs)))
(defun su-ucd-fixup-ages ((s node) (args node)) node
  (let ((entries (ci-arg args 0)) (hash (ci-arg args 1)) (table (ci-arg args 2)) (ages (ci-arg args 3)))
    (if (or (/= (size args) 4) (/= (tag entries) "hash") (/= (tag hash) "hash")
            (/= (tag table) "fill-vector") (/= (tag ages) "hash"))
      (ci-type-error s "UCD fixup ages tables")
      (progn
        (each (su-ucd-age-pairs s ages) (lambda ((pair node)) unit
          (when (and (ci-ok s) (ci-budget s))
            (su-ucd-fix-age-point s args (ci-car pair) (ci-cdr pair)))))
        (ci-nil)))))

; Port OUTPUT-UCD-DATA: the upstream unique-entry set is used only to
; distinguish one uniform page from a nonuniform page. Compare its two
; slots directly and stream the identical big-endian words.
(defun su-ucd-word ((s node) (out node) (n i64)) unit
  (if (and (>= n 0) (<= n 65535))
    (progn (push! out (iv-num (/ n 256))) (push! out (iv-num (rem n 256))))
    (progn (ci-error s "error" "UCD output word out of range") (progn0))))
(defun su-ucd-page-entry ((s node) (table node) (cp i64)) node
  (let ((v (cf-hash-value s table (iv-num cp))))
    (if (and (and (= (tag v) "struct") (= (size v) 3)) (integer? (get v 1)) (integer? (get v 2))) v
      (ci-error s "error" "UCD missing or invalid page entry"))))
(defun su-ucd-uniform-page? ((s node) (table node) (base i64) (first node)) bool
  (let ((i (iv-num 1)) (same (node "yes")))
    (while (and (ci-ok s) (= (tag same) "yes") (< (pos i) 256))
      (let ((v (su-ucd-page-entry s table (+ base (pos i)))))
        (unless (and (= (get v 1) (get first 1)) (= (get v 2) (get first 2)))
          (set-tag! same "no")))
      (move i (+ (pos i) 1)))
    (and (ci-ok s) (= (tag same) "yes"))))
(defun su-ucd-page-output ((s node) (table node) (base i64) (high node) (low node) (index node)) unit
  (let ((first (su-ucd-page-entry s table base)))
    (when (ci-ok s)
      (if (su-ucd-uniform-page? s table base first)
        (progn (when (/= (pos (at first 2)) 0) (ci-error s "error" "UCD uniform decomposing page") (progn0))
               (when (ci-ok s) (su-ucd-word s high (+ 32768 (pos (at first 1))))))
        (progn
          (fold (i 0 256) (unused 0)
            (when (ci-ok s)
              (let ((v (su-ucd-page-entry s table (+ base i))))
                (su-ucd-word s low (pos (at v 1)))
                (su-ucd-word s low (pos (at v 2))))) 0)
          (when (ci-ok s) (su-ucd-word s high (pos index)) (move index (+ (pos index) 1))))))))
(defun su-ucd-output-pages ((s node) (args node)) node
  (let ((last (ci-arg args 0)) (table (ci-arg args 1)) (hi (ci-arg args 2)) (lo (ci-arg args 3)))
    (if (or (/= (size args) 4) (not (and (integer? (tag last)) (<= 0 (pos last)) (<= (pos last) 1114111))) (/= (rem (pos last) 256) 255)
            (/= (tag table) "hash") (not (sf-open? hi)) (not (sf-open? lo))
            (/= (tag hi) "binary-output") (/= (tag lo) "binary-output")
            (not (sf-octet-type? (at hi 3))) (not (sf-octet-type? (at lo 3))))
      (ci-type-error s "UCD page output inputs")
      (let ((high (node "bytes")) (low (node "bytes")) (index (iv-num 0)))
        (fold (i 0 (+ 1 (/ (pos last) 256))) (unused 0)
          (when (and (ci-ok s) (ci-budget s))
            (su-ucd-page-output s table (* i 256) high low index)) 0)
        (when (>= (pos index) 32768) (ci-error s "error" "UCD low-page index overflow") (progn0))
        (when (ci-ok s)
          (each high (lambda ((b node)) unit (push! (at hi 0) b)))
          (each low (lambda ((b node)) unit (push! (at lo 0) b))))
        (iv-num (pos index))))))
