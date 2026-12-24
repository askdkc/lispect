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
