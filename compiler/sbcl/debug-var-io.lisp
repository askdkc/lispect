; SBCL 2.6.11 src/code/debug-var-io.lisp. CMUCL public domain.
; See COPYING and CREDITS.
; Read the low octets first and preserve the position after each field.
(defun dv-integer-from-octets ((s node) (octets node)) node
  (let ((n (size octets)))
    (fold (j 0 n) (acc (iv-num 0))
      (let ((b (at octets (- (- n j) 1))))
        (cond ((not (ci-ok s)) acc)
              ((not (and (integer? (tag b)) (>= (pos b) 0) (<= (pos b) 255)))
               (ci-type-error s "expected octet"))
              (else (node (dl-combine (tag b) (tag acc) 256))))))))
(defun dv-octets ((value node)) node
  (let ((out (node "octets")) (v (dl-box value)) (radix (iv-num 16777216)))
    (while (/= (get v 0) "0")
      (let* ((qr (dl-divmod (dl-load v) radix)) (b (pos (at qr 1)))
             (n (if (/= (get qr 0) "0") 3 (cond ((< b 256) 1) ((< b 65536) 2) (else 3)))))
        (nf-put out b n) (dl-store v (at qr 0))))
    out))
(defun dv-write ((out node) (n i64)) i64
  (let ((octets (fp-varint-write n)))
    (each octets (lambda ((b node)) unit (push! out b)))
    (- (size octets) 1)))
(defun dv-read ((s node) (bytes0 node) (index node)) node
  (let ((v (fp-varint-read bytes0 (pos index))))
    (if (= (tag v) "varint")
      (progn (move index (pos (at v 1))) (at v 0))
      (ci-error s "error" "improperly terminated variable-length integer"))))
; PACK-CODE-FIXUP-LOCS encodes increasing offsets as positive deltas.
; Each section restarts at 0. An empty middle section still has a delimiter.
(defun dv-pack-section ((s node) (out node) (locations node)) unit
  (fold (i 0 (size locations)) (prev 0)
    (let ((loc (at locations i)))
      (cond ((not (ci-ok s)) prev)
            ((and (integer? (tag loc)) (> (pos loc) prev) (< (pos loc) 536870912))
             (dv-write out (- (pos loc) prev)) (pos loc))
            (else (ci-error s "error" "invalid or duplicate code fixup location") prev))))
  (progn0))
(defun dv-pack-locs ((s node) (a node) (b node) (c node)) node
  (let ((out (node "octets")))
    (dv-pack-section s out a)
    (when (or (> (size b) 0) (> (size c) 0)) (dv-write out 0) (dv-pack-section s out b))
    (when (> (size c) 0) (dv-write out 0) (dv-pack-section s out c))
    (if (ci-ok s) (dv-integer-from-octets s out) (ci-nil))))
(defun dv-join ((first node) (second node)) node
  (let ((bits (if (= (tag first) "0") 0 (+ 1 (dl-log-floor first 2)))))
    (dl-add first (dl-scale second 2 (* 8 (+ 1 (/ (+ bits 7) 8)))))))
; DO-PACKED-VARINTS reads a zero beyond the most significant byte.
; The macro's BYTEPOS is a bit offset. This cursor counts octets.
(defun dv-next ((s node) (octets node) (index node) (prev i64)) i64
  (if (>= (pos index) (size octets)) (progn (move index (+ (pos index) 1)) 0)
    (let ((delta (dv-read s octets index)))
      (cond ((not (ci-ok s)) 0) ((= (tag delta) "0") 0)
            ((>= (+ prev (pos delta)) 536870912) (ci-error s "error" "fixup location out of range") 0)
            (else (+ prev (pos delta)))))))
(defun dv-unpack-section ((s node) (octets node) (idx node)) node
  (let ((items (node "args")) (loc (iv-num (dv-next s octets idx 0))))
    (while (and (ci-ok s) (> (pos loc) 0))
      (push! items (iv-num (pos loc)))
      (move loc (dv-next s octets idx (pos loc))))
    (dl-suffix items 0)))
(defun dv-unpack-locs ((s node) (value node)) node
  (if (not (and (dl-number? value) (not (dl-neg? (tag value))))) (ci-type-error s "packed code fixups")
    (let* ((octets (dv-octets value)) (index (iv-num 0))
           (a (dv-unpack-section s octets index)) (b (dv-unpack-section s octets index))
           (c (dv-unpack-section s octets index)))
      (if (ci-ok s) (add (two "values" a b) c) (ci-nil)))))

; WRITE-VAR-STRING counts characters, then encodes each scalar as its
; own variable-length integer. Positions in the source buffer are bytes.
(defun dv-string-octets ((text str)) node
  (let ((i (iv-num 0)) (out (fp-varint-write (pos (dl-vlength (dl-text text))))))
    (while (< (pos i) (bytes text))
      (let ((end (sp-next-char text (pos i))))
        (dv-write out (shx-code text (pos i) end)) (move i end)))
    out))
(defun dv-read-codes ((s node) (src node) (idx node)) node
  (let ((n (dv-read s src idx)) (out (node "codes")))
    (cond ((not (ci-ok s)) (ci-nil))
          ((> (pos n) (- (size src) (pos idx))) (ci-error s "error" "truncated variable-length string"))
          (else
           (fold (i 0 (pos n)) (k 0)
             (when (ci-ok s)
               (let ((v (dv-read s src idx)))
                 (when (ci-ok s)
                   (if (or (>= (pos v) 1114112) (and (>= (pos v) 55296) (<= (pos v) 57343)))
                     (progn (ci-error s "error" "invalid character code") (progn0))
                     (push! out v))))) 0)
           out))))
(defun dv-read-bits ((s node) (src node) (idx node) (count i64)) node
  (if (or (< count 0) (< (pos idx) 0) (> count (- (size src) (pos idx))))
    (ci-error s "error" "truncated bit vector")
    (let ((out (node "bits")))
      (fold (i 0 count) (k 0)
        (let ((b (pos (at src (+ i (pos idx))))))
          (fold (j 0 8) (unused 0)
            (push! out (iv-num (logand (shr b j) 1))) 0)) 0)
      (move idx (+ (pos idx) count)) out)))

; Macro bodies lower to native LET, MULTIPLE-VALUE-BIND and TAGBODY.
; A supplied position is a caller binding, not a new lexical variable.
(defun dv-read-form ((cl (fn (str) node)) (call node) (index node) (value node) (next node)) node
  (let ((assign (dl-pair (funcall cl "setf") (ci-two index next))))
    (dl-pair (funcall cl "multiple-value-bind")
      (dl-pair (ci-two value next) (dl-pair call (ci-two assign value))))))
(defun dv-loop-form ((cl (fn (str) node)) (init node) (advance node) (loc node) (index node)
                     (prev node) (next node) (label node) (body node)) node
  (let* ((bind (funcall cl "multiple-value-bind")) (assign (funcall cl "setq"))
         (set-index (dl-pair assign (ci-two index next)))
         (done (ci-two (funcall cl "zerop") loc))
         (leave (dl-pair (funcall cl "when") (ci-two done (ci-one (funcall cl "return")))))
         (work (dl-pair (funcall cl "progn") body))
         (set-prev (dl-pair assign (ci-two prev loc)))
         (action (dl-pair bind (dl-pair (ci-two loc next)
                   (dl-pair advance (dl-pair set-index (dl-pair leave (ci-two work set-prev)))))))
         (jump (ci-two (funcall cl "go") label))
         (loop-body (dl-pair (funcall cl "tagbody") (dl-pair label (ci-two action jump))))
         (block (dl-pair (funcall cl "block") (ci-two (ci-nil) loop-body))))
    (dl-pair (funcall cl "let") (ci-two init block))))
