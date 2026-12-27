; Pure decision functions translated from pinned SBCL src/code/pprint.lisp:
; FITS-ON-LINE-P, MAYBE-OUTPUT, SET-INDENTATION, and MISERING-P.
; Result -1 = :DONT-KNOW, 0 = NIL, 1 = T.
(defun pp-fits-on-line ((available i64) (until-known bool) (until-column i64)
                         (force-newlines bool) (buffer-end-column i64)) i64
  (cond (until-known (if (<= until-column available) 1 0))
        (force-newlines 0)
        ((> buffer-end-column available) 0)
        (else -1)))
(defun pp-misering ((line-length i64) (block-start i64)
                    (has-miser-width bool) (miser-width i64)) bool
  (and has-miser-width (<= (- line-length block-start) miser-width)))
; Called for an already-active (non-flat) block, as MAYBE-OUTPUT does.
(defun pp-newline-decision ((kind str) (misering bool) (line i64)
                             (section-start-line i64) (next-fit i64)) i64
  (cond ((or (= kind "literal") (= kind "mandatory") (= kind "linear")) 1)
        ((= kind "miser") (if misering 1 0))
        ((= kind "fill") (cond ((or misering (> line section-start-line)) 1)
                               ((= next-fit 1) 0)
                               ((= next-fit 0) 1)
                               (else -1)))
        (else -2)))
(defun pp-indent-column ((minimum i64) (reference-column i64) (amount i64)) i64
  (let ((requested (+ reference-column amount)))
    (if (> minimum requested) minimum requested)))

; Characters and whitespace shared by nested logical-block rendering.
(defun pp-column-width ((s str)) i64
  (fold (i 0 (bytes s)) (n 0)
    (let ((c (byte-at s i)))
      (if (or (< c 128) (>= c 192)) (+ n 1) n))))
(defun pp-space ((n i64)) str
  (let ((out (node "")))
    (fold (i 0 n) (k 0) (push! out (node " ")) 0)
    (join out "")))
(defun pp-trim-right ((s str)) str
  (let ((end (node (decimal (bytes s)))))
    (while (and (> (integer (tag end)) 0) (= (byte-at s (- (integer (tag end)) 1)) 32))
      (set-tag! end (decimal (- (integer (tag end)) 1))))
    (slice s 0 (integer (tag end)))))
(defun pp-set-line ((state node) (text str)) unit
  (set-tag! (at state 0) text))
(defun pp-state-number ((state node) (slot i64)) i64
  (integer (tag (at state slot))))
(defun pp-set-number ((state node) (slot i64) (n i64)) unit
  (set-tag! (at state slot) (decimal n)))
(defun pp-emit-break ((state node) (out node) (prefix str) (kind str)) unit
  (let ((line (tag (at state 0))) (literal (= kind "literal")))
    (push! out (node (if literal line (pp-trim-right line))))
    (push! out (node "\n"))
    (pp-set-line state (if literal prefix
                        (cat prefix (pp-space (- (pp-state-number state 1) (pp-column-width prefix))))))
    (pp-set-number state 2 (+ 1 (pp-state-number state 2)))))
(defun pp-text ((s str)) node (let ((o (node "text"))) (push! o (node s)) o))
(defun pp-break ((kind str)) node (let ((o (node "break"))) (push! o (node kind)) o))
(defun pp-indent ((kind str) (amount i64)) node (let ((o (node "indent"))) (push! o (node kind)) (push! o (node (decimal amount))) o))


; Consume one UTF-8 character after a FORMAT parameter quote.
(defun ct-skip-character ((text str) (p node)) unit
  (when (< (pos p) (bytes text))
    (move p (+ 1 (pos p)))
    (while (and (< (pos p) (bytes text)) (>= (byte-at text (pos p)) 128)
                (< (byte-at text (pos p)) 192))
      (move p (+ 1 (pos p))))) (progn0))
; Parse nested format directives once per control string. A clause is
; a sequence of literals/directives. Delimiters remain outside the clause.
(defun ct-parse ((s node) (fmt str) (p node) (depth i64)) node
  (let ((out (node "format")) (done (node "")))
    (when (> depth 50) (ci-unsupported s "format nesting") (progn0))
    (while (and (ci-ok s) (not (found done)) (< (pos p) (bytes fmt)))
      (let ((start (pos p)))
        (move p (+ 1 start))
        (if (/= (byte-at fmt start) 126)
          (progn (while (and (< (pos p) (bytes fmt)) (/= (peek fmt (pos p)) 126)) (move p (+ 1 (pos p))))
                 (push! out (one "literal" (node (slice fmt start (pos p))))))
          (progn
            (while (and (< (pos p) (bytes fmt)) (repl-contains "0123456789,vV#+-'" (slice fmt (pos p) (+ 1 (pos p)))))
              (if (= (byte-at fmt (pos p)) 39)
                (progn (move p (+ 1 (pos p))) (ct-skip-character fmt p))
                (move p (+ 1 (pos p)))))
            (let ((param-end (pos p)))
              (while (and (< (pos p) (bytes fmt)) (repl-contains ":@" (slice fmt (pos p) (+ 1 (pos p)))))
                (move p (+ 1 (pos p))))
            (if (= (pos p) (bytes fmt)) (progn (ci-error s "error" "incomplete format") (progn0))
              (let* ((op (lower (slice fmt (pos p) (+ 1 (pos p)))))
                     (params (slice fmt (+ 1 start) (pos p))) (mods (slice fmt param-end (pos p)))
                     (colon (repl-contains mods ":")) (at-sign (repl-contains mods "@"))
                     (num (slice fmt (+ 1 start) param-end))
                     (d (add (two op (dl-bool colon) (dl-bool at-sign)) (node num))))
                (move p (+ (pos p) 1))
                (cond
                  ((= op "/")
                   (let ((name-start (pos p)))
                     (while (and (< (pos p) (bytes fmt)) (/= (peek fmt (pos p)) 47))
                       (move p (+ (pos p) 1)))
                     (if (>= (pos p) (bytes fmt))
                       (progn (ci-error s "error" "unterminated FORMAT function") (progn0))
                       (progn (put d (slice fmt name-start (pos p)))
                              (push! out d) (move p (+ (pos p) 1))))))
                  ((repl-contains ";]})>" op)
                   (set-tag! out (cat op params)) (set-tag! done "t"))
                  ((repl-contains "[{(<" op)
                   (let ((more (node "t")))
                     (while (and (ci-ok s) (dl-truth more))
                       (let ((part (ct-parse s fmt p (+ 1 depth))))
                         (push! d part)
                         (unless (begins (tag part) ";") (set-tag! more "nil")))))
                   (push! out d))
                  ((= op "\n")
                   (unless colon (while (or (= (peek fmt (pos p)) 32) (= (peek fmt (pos p)) 9)) (move p (+ 1 (pos p)))))
                   (push! out (one (if colon "line-literal-colon" "line-literal") (node (if at-sign "\n" "")))))
                  (else (push! out d))))))))))
    out))
(defun ct-take ((s node) (args node) (p node)) node
  (if (< (pos p) (size args))
    (let ((v (at args (pos p))) (context (ci-var s "%format-popper")))
      (when (and (found context) (same-node? args (at context 0)))
        (ct-format-flush-logical context)
        (ce-call s (missing) (at context 1) (node "args")) (progn0))
      (if (ci-ok s) (progn (move p (+ (pos p) 1)) v) (ci-nil)))
    (ci-error s "error" "missing format argument")))
; Resolve the single numeric prefix at the current argument cursor.
; V consumes an argument; # observes the remaining count without consuming.
(defun ct-number-parameter ((s node) (param node) (args node) (p node)) node
  (cond ((= (lower (tag param)) "v") (ct-take s args p))
        ((= (tag param) "#") (iv-num (dt-max 0 (- (size args) (pos p)))))
        (else param)))
; Resolve a comma-separated escape parameter at its own cursor position.
(defun ct-escape-parameter ((s node) (part str) (args node) (p node)) node
  (cond ((= part "") (ci-nil))
        ((begins part "'") (one "char" (node (slice part 1 (bytes part)))))
        ((or (= (lower part) "v") (= part "#")) (ct-number-parameter s (node part) args p))
        (else
         (let* ((sign (byte-at part 0)) (start (iv-num (if (or (= sign 43) (= sign 45)) 1 0))))
           (while (and (< (pos start) (- (bytes part) 1)) (= (byte-at part (pos start)) 48))
             (move start (+ 1 (pos start))))
           (let ((mag (slice part (pos start) (bytes part))))
             (if (= mag "") (ci-error s "error" "empty format escape number")
               (node (dl-sign mag (= sign 45)))))))))
(defun ct-escape-parameters ((s node) (param node) (args node) (p node)) node
  (let* ((raw (tag param)) (values (node "args")) (start (iv-num 0)) (i (iv-num 0)))
    (when (> (bytes raw) 0)
      (while (< (pos i) (bytes raw))
        (cond ((= (byte-at raw (pos i)) 39)
               (move i (+ 1 (pos i))) (ct-skip-character raw i))
              ((= (byte-at raw (pos i)) 44)
               (push! values (ct-escape-parameter s (slice raw (pos start) (pos i)) args p))
               (move i (+ 1 (pos i))) (move start (pos i)))
              (else (move i (+ 1 (pos i))))))
      (push! values (ct-escape-parameter s (slice raw (pos start) (bytes raw)) args p))) values))
(defun ct-escape-test ((s node) (values node) (args node) (p node)) bool
  (let* ((n (iv-num (size values))) (a (ci-arg values 0)) (b (ci-arg values 1)) (c (ci-arg values 2)))
    (while (and (> (pos n) 0) (ci-null (at values (- (pos n) 1))))
      (move n (- (pos n) 1)))
    (cond ((= (pos n) 0) (>= (pos p) (size args)))
          ((= (pos n) 1) (ci-eql a (iv-num 0)))
          ((= (pos n) 2) (ci-eql a b))
          ((= (pos n) 3) (and (dl-real? a) (dl-real? b) (dl-real? c)
                               (cn-real-test s "<=" a b) (cn-real-test s "<=" b c)))
          (else (progn (ci-error s "error" "too many format escape parameters") false)))))
; Up-up-and-out is scoped to the nearest colon iteration body.
(defun ct-format-outer-escaped? ((s node)) bool
  (let ((outer (ci-var s "%format-outer")))
    (and (= (tag outer) "format-iteration-outer") (dl-truth (at outer 2)))))
(defun ct-format-escape ((s node) (param node) (args node) (p node)
                         (stop node) (colon bool) (at-sign bool)) unit
  (let ((outer (ci-var s "%format-outer")))
    (cond (at-sign (ci-bad s "at-sign not allowed for format ~^") (progn0))
          ((and colon (/= (tag outer) "format-iteration-outer"))
           (ci-bad s "format ~:^ outside colon iteration") (progn0))
          (else
           (let ((values (ct-escape-parameters s param args p)))
             (when (and (ci-ok s)
                        (ct-escape-test s values (if colon (at outer 0) args)
                                              (if colon (at outer 1) p)))
               (if colon
                 (progn (set-tag! (at outer 2) "t") (set-tag! stop "outer"))
                 (set-tag! stop "yes")))))))
  (progn0))
; Keep a beginning-of-line flag from the most recent nonempty text chunk.
(defun ct-format-op? ((v node)) bool (and (= (tag v) "format-pretty-op") (= (size v) 1)))
(defun ct-line-update ((line node) (pieces node) (start i64)) unit
  (fold (i start (size pieces)) (k 0)
    (unless (ct-format-op? (at pieces i))
      (let ((text (get pieces i)))
        (when (> (bytes text) 0)
          (set-tag! line (if (= (byte-at text (- (bytes text) 1)) 10) "t" "nil"))
          (when (> (size line) 0)
            (move (at line 0) (ct-column-after text (pos (at line 0)))))))) 0)
  (progn0))
(defun ct-output-destination ((s node) (stream node)) node
  (sf-direction s (cond ((ci-null stream) (ci-var s "*standard-output*"))
                      ((= (tag stream) "t") (ci-var s "*terminal-io*")) (else stream)) true))
(defun ct-console-output? ((dest node)) bool
  (or (= (tag dest) "stdout") (= (tag dest) "stderr")))
 ; SBCL pretty-stream BUFFER-START-COLUMN records already committed output.
; Count only Unicode characters after the last newline; previously written
; text is never copied into the pending queue or trimmed by a later break.
(defun ct-column-after ((text str) (start i64)) i64
  (fold (i 0 (bytes text)) (column start)
    (let ((c (byte-at text i)))
      (cond ((= c 10) 0) ((or (< c 128) (>= c 192)) (+ column 1)) (else column)))))
(defun ct-console-column ((dest node)) i64
  (if (> (size dest) 1) (pos (at dest 1)) 0))
(defun ct-console-note-line ((dest node) (text str)) unit
  (when (> (bytes text) 0)
    (let ((column (iv-num (ct-column-after text (ct-console-column dest)))))
      (if (> (size dest) 1) (set-at! dest 1 column) (push! dest column)))
    (set-at! dest 0 (dl-bool (= (byte-at text (- (bytes text) 1)) 10)))) (progn0))
(defun ct-output-column ((dest node)) i64
  (cond ((ct-console-output? dest) (ct-console-column dest))
        ((= (tag dest) "output-stream")
         (let* ((pieces (at dest 0)) (done (node "no")))
           (fold (i 0 (size pieces)) (column 0)
             (if (= (tag done) "yes") column
               (let* ((piece (get pieces (- (- (size pieces) 1) i)))
                      (tail (ct-column-after piece 0)))
                 (if (repl-contains piece "\n")
                   (progn (set-tag! done "yes") (+ column tail))
                   (+ column tail)))))))
        (else 0)))
(defun ct-output-line ((s node) (stream node)) node
  (let* ((dest (sf-last-output s (ct-output-destination s stream)))
         (line (dl-bool (= (tag dest) "output-stream"))))
    (when (= (tag dest) "output-stream") (ct-line-update line (at dest 0) 0))
    (when (ct-console-output? dest) (set-tag! line (tag (dl-bool (dl-truth (at dest 0))))))
    (when (or (ct-console-output? dest) (= (tag dest) "output-stream"))
      (push! line (iv-num (ct-output-column dest)))) line))
; Character directives differ from generic object printing. Colon uses
; a name for space/non-graphic characters; at-sign alone is readable.
(defun ct-character ((s node) (v node) (colon bool) (at-sign bool)) str
  (if (/= (tag v) "char") (progn (ci-type-error s "format ~C requires character") "")
    (cond (colon
           (let* ((graphic (cf-call s (ci-nil) "graphic-char-p" (one "args" v)))
                  (name (if (or (= (get v 0) " ") (ci-null graphic)) (cn-character s "char-name" v) (ci-nil))))
             (if (ci-null name) (get v 0) (cp-text name))))
          (at-sign (ci-show v true 0))
          (else (get v 0)))))
; Resolve a bounded clause index without narrowing arbitrary-size integers.
(defun ct-clause-index ((s node) (v node) (count i64)) i64
  (let* ((digits (tag v)) (sign (byte-at digits 0))
         (start (if (or (= sign 43) (= sign 45)) 1 0)) (n (iv-num 0)) (valid (node "t")))
    (when (= start (bytes digits)) (set-tag! valid "nil"))
    (fold (i start (bytes digits)) (k 0)
      (let ((digit (- (byte-at digits i) 48)))
        (if (or (< digit 0) (> digit 9)) (set-tag! valid "nil")
          (when (< (pos n) count) (move n (+ (* 10 (pos n)) digit)))) 0))
    (cond ((not (dl-truth valid)) (ci-type-error s "format conditional index") -1)
          ((or (>= (pos n) count) (and (= sign 45) (> (pos n) 0))) -1)
          (else (pos n)))))
; SBCL PARSE-CONDITIONAL-DIRECTIVE and its modifier-specific section limits.
(defun ct-conditional-shape? ((d node) (param node) (colon bool) (at-sign bool)) bool
  (let ((count (- (size d) 3)))
    (and (> count 0) (begins (tag (at d (- (size d) 1))) "]")
         (not (and colon at-sign))
         (or (not (or colon at-sign)) (= (tag param) ""))
         (or (not colon) (= count 2))
         (or (not at-sign) (= count 1)))))
; Select the actual clause index and advance the public FORMAT argument cursor
; exactly as the modifier requires. A non-nil ~@[ argument remains available.
(defun ct-conditional-index ((s node) (d node) (param node) (args node)
                             (p node) (colon bool) (at-sign bool)) i64
  (if (or colon at-sign)
    (let ((v (ct-take s args p)))
      (if (not (ci-ok s)) -1
        (if at-sign (if (ci-null v) -1 (progn (move p (- (pos p) 1)) 0))
          (if (ci-null v) 0 1))))
    (let ((parameters (ct-escape-parameters s param args p)))
      (if (> (size parameters) 1)
        (progn (ci-bad s "format ~[ accepts at most one parameter") -1)
        (let* ((v (ci-arg parameters 0)) (index (if (ci-null v) (ct-take s args p) v)))
          (if (not (ci-ok s)) -1
            (ct-clause-index s index (- (size d) 3))))))))
(defun ct-conditional ((s node) (out node) (d node) (args node) (p node)
                       (stop node) (line node) (param node)) unit
  (let ((colon (dl-truth (at d 0))) (at-sign (dl-truth (at d 1))))
    (if (not (ct-conditional-shape? d param colon at-sign))
      (progn (ci-bad s "invalid format conditional sections or modifiers") (progn0))
      (let* ((count (- (size d) 3))
             (index (ct-conditional-index s d param args p colon at-sign))
             (default (and (not (or colon at-sign)) (> count 1)
                           (= (get d (- (size d) 2)) ";:")))
             (choice (cond ((and (>= index 0) (< index count)) (+ 3 index))
                           (default (- (size d) 1))
                           (else -1))))
        (when (and (ci-ok s) (>= choice 0))
          (when (found (ct-run-stop s out (at d choice) args p line))
            (set-tag! stop "yes"))))))
  (progn0))
 ; FORMAT iteration count defaults to NIL. Do not narrow arbitrary integers
; or reject a real count: SBCL's loop continues while decrement is nonnegative.
(defun ct-iteration-limit ((s node) (param node) (args node) (p node)) node
  (let ((parameters (ct-escape-parameters s param args p)))
    (if (> (size parameters) 1)
      (ci-bad s "format ~{ accepts at most one parameter")
      (ci-arg parameters 0))))
(defun ct-iteration-permitted? ((s node) (limit node) (count node)) bool
  (cond ((ci-null limit) true)
        ((not (dl-real? limit)) (progn (ci-type-error s "format iteration count") false))
        (else (cn-real-test s "<=" (iv-num (+ 1 (pos count))) limit))))
(defun ct-iteration-code ((s node) (d node) (args node) (p node)) node
  (let ((body (at d 3)))
    (if (> (size body) 0) body
      (let ((control (ct-take s args p)))
        (cond ((= (tag control) "formatter") (at control 0))
              ((= (tag control) "text") (ct-parse s (cp-text control) (iv-num 0) 0))
              (else (ci-type-error s "format iteration control")))))))
(defun ct-iteration-body ((s node) (out node) (code node) (args node)
                          (p node) (line node) (outer node)) node
  (let ((saved (at s 4)))
    (set-at! s 4 (ci-env saved "%format-outer" outer))
    (let ((stopped (ct-run-stop s out code args p line)))
      (set-at! s 4 saved)
      stopped)))
(defun ct-iterate ((s node) (out node) (d node) (args node) (p node) (line node) (param node)) unit
  (if (or (/= (size d) 4) (not (begins (tag (at d 3)) "}")))
    (progn (ci-bad s "invalid format iteration sections or close brace") (progn0))
    (let* ((limit (ct-iteration-limit s param args p))
           (code (ct-iteration-code s d args p))
           (colon (dl-truth (at d 0))) (at-sign (dl-truth (at d 1)))
           (force-once (= (tag (at d 3)) "}:"))
           (vs (if at-sign args (ci-pack s (ct-take s args p))))
           (idx (if at-sign p (iv-num 0))) (count (iv-num 0)) (escaped (node "")))
      (while (and (ci-ok s) (not (found escaped))
                  (or (< (pos idx) (size vs)) (and force-once (= (pos count) 0)))
                  (ct-iteration-permitted? s limit count) (ci-budget s))
        (let ((before (pos idx)))
          (if colon
            (let* ((inner (ci-pack s (ct-take s vs idx)))
                   (outer (add (two "format-iteration-outer" vs idx) (node "nil")))
                   (stopped (ct-iteration-body s out code inner (iv-num 0) line outer)))
              (when (= (tag stopped) "outer") (set-tag! escaped "outer")))
            (set-tag! escaped (tag (ct-iteration-body s out code vs idx line
                                                    (node "format-iteration-disabled")))))
          (move count (+ 1 (pos count)))
          (when (and (not (found escaped)) (ci-null limit) (= before (pos idx)) (< (pos idx) (size vs)))
            (ci-error s "error" "non-consuming format iteration") (progn0))))))
  (progn0))
 ; Build exact base-16 digits without narrowing a Common Lisp integer.
(defun ct-base-digits ((value node) (radix i64) (group bool) (separator str) (interval i64)) str
  (let ((q (dl-box (if (dl-neg? (tag value)) (dl-neg value) value)))
        (digits (node "digits")) (hex "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
    (when (= (tag (at q 0)) "0") (push! digits (node "0")))
    (while (/= (tag (at q 0)) "0")
      (let* ((parts (dl-divmod (at q 0) (iv-num radix))) (d (pos (ci-cdr parts))))
        (push! digits (node (slice hex d (+ 1 d))))
        (dl-store q (ci-car parts))))
    (fold (i 0 (size digits)) (text "")
      (let ((remaining (- (size digits) i)))
        (cat3 text (if (and group (> i 0) (= (rem remaining interval) 0)) separator "")
                    (get digits (- remaining 1)))))))
(defun ct-integer-parameter ((s node) (v node) (default i64) (minimum i64)) i64
  (cond ((ci-null v) default)
        ((and (= minimum 0) (dl-number? v) (dl-neg? (tag v))) 0)
        ((and (integer? (tag v)) (>= (pos v) minimum) (<= (pos v) 10000)) (pos v))
        (else (ci-type-error s "format integer parameter") default)))
(defun ct-char-parameter ((s node) (v node) (default str)) str
  (cond ((ci-null v) default) ((= (tag v) "char") (get v 0))
        (else (ci-type-error s "format character parameter") default)))

; SBCL src/code/target-format.lisp, FORMAT-WRITE-FIELD and
; FORMAT-PRINT-INTEGER. The stream here accumulates UTF-8 spans. Width
; counts characters, and extra padding is a multiple of COLINC.
(defun ct-field ((text str) (width i64) (step i64) (minimum i64) (pad str) (left bool)) str
  (if (and (= width 0) (= minimum 0)) text
    (let* ((len (fold (i 0 (bytes text)) (n 0)
                  (if (= (logand (byte-at text i) 192) 128) n (+ 1 n))))
           (short (dt-max 0 (- width (+ len minimum))))
           (count (+ minimum (* step (/ (+ short (- step 1)) step))))
           (padding (fold (i 0 count) (v (node "")) (add v (node pad))))
           (margin (join padding "")))
      (if left (cat margin text) (cat text margin)))))
(defun ct-object-field ((s node) (v node) (params node) (escape bool) (colon bool) (at-sign bool)) str
  (let* ((width (ct-integer-parameter s (ci-arg params 0) 0 0))
         (step (ct-integer-parameter s (ci-arg params 1) 1 1))
         (minimum (ct-integer-parameter s (ci-arg params 2) 0 0))
         (pad (ct-char-parameter s (ci-arg params 3) " "))
         (text (if (and colon (ci-null v)) "()" (ci-print-value s v escape 0))))
    (when (> (size params) 4) (ci-error s "error" "too many format parameters"))
    (ct-field text width step minimum pad at-sign)))
(defun ct-princ-base ((s node) (v node) (radix i64)) str
  (let ((saved (at s 4)))
    (ci-special-bind s (missing) "*print-base*" (iv-num radix))
    (let ((text (ci-print-value s v false 0)))
      (set-at! s 4 saved) text)))
(defun ct-radix-text ((s node) (value node) (params node) (radix i64) (colon bool) (at-sign bool)) str
  (let* ((width (ct-integer-parameter s (ci-arg params 0) 0 0))
         (pad (ct-char-parameter s (ci-arg params 1) " "))
         (separator (ct-char-parameter s (ci-arg params 2) ","))
         (group-size (ci-arg params 3))
         (interval (if (and (dl-number? group-size) (> (dl-cmp group-size (iv-num 10000)) 0))
                       (if (> (bytes (tag group-size)) 18) 1000000000000000000 (pos group-size))
                       (ct-integer-parameter s group-size 3 1))))
    (when (> (size params) 4) (ci-error s "error" "too many format integer parameters"))
    (cond ((or (< radix 2) (> radix 36)) (ci-type-error s "format radix") "")
          ((not (dl-number? value)) (ct-field (ct-princ-base s value radix) width 1 0 pad true))
          (else
           (let ((text (cat (cond ((dl-neg? (tag value)) "-") (at-sign "+") (else ""))
                        (if (and (= radix 10) (not colon)) (dl-mag (tag value))
                          (ct-base-digits value radix colon separator interval)))))
             (ct-field text width 1 0 pad true))))))
; ~R uses the spelling tables imported by sc-format-tables. Process
; decimal groups directly, so the operand can exceed a machine word.
(defun ct-under-hundred ((n i64) (ordinal bool)) str
  (let ((tens (/ n 10)) (ones (rem n 10)))
    (cond ((= n 0) "")
          ((and ordinal (= n 12)) "twelfth")
          ((= tens 1) (cat (sp-cardinal-teens ones) (if ordinal "th" "")))
          ((= ones 0) (if ordinal (sp-ordinal-tens tens) (sp-cardinal-tens tens)))
          (else (cat (if (= tens 0) "" (cat (sp-cardinal-tens tens) "-"))
                     (if ordinal (sp-ordinal-ones ones) (sp-cardinal-ones ones)))))))
(defun ct-english ((s node) (v node) (ordinal bool)) str
  (let* ((digits (dl-mag (tag v))) (n (bytes digits)) (chunks (/ (+ n 2) 3)) (out (node "")))
    (cond ((> chunks 22) (ci-error s "error" "number too large for English") "")
          ((= digits "0") (if ordinal "zeroth" "zero"))
          (else
            (when (dl-neg? (tag v)) (put out "negative"))
            (fold (i 0 chunks) (unused 0)
              (let* ((index (- (- chunks i) 1)) (end (- n (* 3 index)))
                     (num (pos (node (slice digits (dt-max 0 (- end 3)) end))))
                     (hundreds (/ num 100)) (rest (rem num 100)))
                (when (> num 0)
                  (let ((prefix (if (= hundreds 0) "" (cat (sp-cardinal-ones hundreds) " hundred"))))
                    (put out (cat4 prefix (if (and (> hundreds 0) (> rest 0)) " " "")
                      (ct-under-hundred rest (and ordinal (= index 0))) (sp-cardinal-periods index))))) 0))
            (cat (join out " ") (if (and ordinal (>= n 2) (= (slice digits (- n 2) n) "00")) "th" ""))))))
(defun ct-roman ((s node) (v node) (old bool)) str
  (if (not (and (integer? (tag v)) (> (pos v) 0) (< (pos v) (if old 5000 4000))))
    (progn (ci-error s "error" "number outside Roman numeral range") "")
    (let ((out (node "")) (parts (read-all "(1000 M) (900 CM) (500 D) (400 CD) (100 C) (90 XC) (50 L) (40 XL) (10 X) (9 IX) (5 V) (4 IV) (1 I)")))
      (fold (i 0 (size parts)) (left (pos v))
        (let* ((part (at parts i)) (value (pos (at part 0))) (letters (dialect-upper (get part 1))))
          (if (and old (> (bytes letters) 1)) left
            (progn (fold (j 0 (/ left value)) (k 0) (put out letters) 0) (rem left value)))))
      (join out ""))))
; SBCL target-format.lisp FORMAT-FIXED / FORMAT-FIXED-AUX, and
; print.lisp FLONUM-TO-STRING. Preserve the rational->single conversion,
; sign (including -0), fixed digit rounding and optional zero characters.
(defun ct-fixed-round ((positive node) (places i64)) str
  (let* ((scaled (dl-scale positive 10 places))
         (den (dl-den scaled)) (pair (dl-divmod (dl-num scaled) den))
         (q (at pair 0)) (r (at pair 1)))
    (tag (if (>= (dl-cmp (dl-add r r) den) 0) (dl-add q (iv-num 1)) q))))
(defun ct-fixed-point ((digits str) (point i64)) str
  (cond ((<= point 0) (cat "." (cat (dl-zeros (- point)) digits)))
        ((>= point (bytes digits)) (cat digits (cat (dl-zeros (- point (bytes digits))) ".")))
        (else (cat (slice digits 0 point) (cat "." (slice digits point (bytes digits)))))))
 ; SBCL 2.6.11 src/code/print.lisp %FLONUM-TO-DIGITS, GENERATE.
; Keep the two half-ULP boundaries as integers. Trying to round a
; candidate decimal back to binary can overflow at the largest float.
(defun ct-decimal-generate ((r node) (den node) (high node) (low node) (even bool) (point i64)) node
  (let ((rem-box (dl-box r)) (upper (dl-box high)) (lower-bound (dl-box low))
        (digits (node "")) (ten (iv-num 10)) (done (missing)))
    (while (not (found done))
      (let* ((qr (dl-divmod (dl-mul (at rem-box 0) ten) den))
             (rest (at qr 1)) (digit (pos (at qr 0)))
             (hi (dl-mul (at upper 0) ten)) (lo (dl-mul (at lower-bound 0) ten))
             (down (< (dl-cmp rest lo) (if even 1 0)))
             (up (> (dl-cmp (dl-add rest hi) den) (if even -1 0))))
        (dl-store rem-box rest) (dl-store upper hi) (dl-store lower-bound lo)
        (when (or down up) (set-tag! done "yes"))
        (put digits (decimal (if (and up (or (not down) (>= (dl-cmp (dl-add rest rest) den) 0)))
                                 (+ digit 1) digit)))))
    (one (join digits "") (iv-num point))))
(defun ct-decimal-parts ((v node)) node
  (let ((a (dl-abs-exact (dl-exact v))))
    (if (= (tag a) "0") (one "0" (iv-num 1))
      (let* ((parts (cn-decompose v true)) (f (at parts 0)) (e (pos (at parts 1)))
             (even (= (logand (pos f) 1) 0))
             (boundary (and (> e (cn-subnormal-exponent (tag v)))
                            (= (pos f) (shl 1 (- (cn-float-digits v) 1)))))
             (shift (if boundary 2 1))
             (power (+ 1 (dl-log-floor a 10)))
             (factor (dl-mul (dl-pow 2 (dt-max 0 e)) (dl-pow 10 (dt-max 0 (- power)))))
             (den (dl-mul (dl-pow 2 (- shift (dt-min 0 e))) (dl-pow 10 (dt-max 0 power))))
             (r (dl-mul (iv-num (shl (pos f) shift)) factor))
             (hi (if boundary (dl-add factor factor) factor))
             (carry (> (dl-cmp (dl-add r hi) den) (if even -1 0))))
        (ct-decimal-generate r (if carry (dl-mul den (iv-num 10)) den)
                             hi factor even (if carry (+ power 1) power))))))
(defun ct-fixed-shortest ((v node) (scale i64)) str
  (if (= (tag (dl-exact v)) "0") ".0"
    (let ((parts (ct-decimal-parts v)))
      (ct-fixed-point (tag parts) (+ (pos (at parts 0)) scale)))))
(defun ct-fixed-explicit ((magnitude node) (places i64)) str
  (let ((digits (ct-fixed-round magnitude places)))
    (ct-fixed-point digits (- (bytes digits) places))))
(defun ct-fixed-unsigned ((v node) (width i64) (places i64) (scale i64)) str
  (let* ((a (dl-scale (dl-abs-exact (dl-exact v)) 10 scale))
         (natural (if (< places 0) (ct-fixed-shortest v scale) "")))
    (cond ((>= places 0) (ct-fixed-explicit a places))
          ((or (< width 0) (<= (bytes natural) width)) natural)
          (else
            (let* ((e (if (= (tag a) "0") 0 (dl-log-floor a 10)))
                   (before (dt-max 0 (+ e 1)))
                   (n (dt-max (if (< e 0) 1 0) (- width (+ before 1)))))
              (let ((rounded (ct-fixed-explicit a n)))
                (if (= rounded (cat "." (dl-zeros n))) ".0" rounded)))))))
(defun ct-fixed-render ((s node) (v node) (params node) (colon bool) (at-sign bool)) str
  (let* ((width (ct-integer-parameter s (ci-arg params 0) -1 0))
         (places (ct-integer-parameter s (ci-arg params 1) -1 0))
         (k (ci-arg params 2)) (scale (if (ci-null k) 0 (pos k)))
         (ovf (ct-char-parameter s (ci-arg params 3) ""))
         (pad (ct-char-parameter s (ci-arg params 4) " ")))
    (cond ((or colon (> (size params) 5)
               (and (not (ci-null k)) (or (not (dl-number? k)) (< scale -10000) (> scale 10000))))
           (ci-bad s "invalid format ~F parameters") "")
          ((not (dl-real? v))
           (ct-field (ci-print-value s v false 0) (dt-max 0 width) 1 0 pad (= (tag v) "complex")))
          (else
           (let ((f (if (dl-float? v) v (cn-round-float s v "single"))))
             (if (cn-special? f) (ci-print-value s f true 0)
               (let* ((sign (cond ((cn-sign-bit-set f) "-") (at-sign "+") (else "")))
                      (available (if (< width 0) -1 (- width (bytes sign))))
                      (raw (ct-fixed-unsigned f available places scale))
                      (lead (begins raw "."))
                      (trail (and (/= places 0) (= (byte-at raw (- (bytes raw) 1)) 46)))
                      (with-lead (if (and lead (or (< width 0) (> available (bytes raw)) trail (= raw "."))) (cat "0" raw) raw))
                      (body (if (and trail (or (< width 0) (> available (bytes with-lead))
                                   (and (= ovf "") (= available (bytes with-lead))))) (cat with-lead "0") with-lead))
                      (text (cat sign body)))
                 (if (and (>= width 0) (> (bytes text) width) (/= ovf ""))
                   (fold (i 0 width) (r "") (cat r ovf))
                   (ct-field text (dt-max 0 width) 1 0 pad true)))))))))
 ; SBCL src/code/target-format.lisp FORMAT-EXP-AUX and FORMAT-EXPONENT-MARKER.
(defun ct-exp-marker ((s node) (f node)) str
  (let ((wide (ci-has " double-float long-float " (ci-name (ci-var s "*read-default-float-format*")))))
    (if (= (tag f) "double") (if wide "e" "d") (if wide "f" "e"))))
(defun ct-exp-significand ((f node) (exponent i64) (places i64) (room i64) (natural str)) str
  (let* ((raw (if (and (< places 0) (or (< room 0) (<= (bytes natural) room)))
                  natural (ct-fixed-unsigned f room places (- exponent))))
         (trim (node (decimal (bytes raw)))))
    (when (< places 0)
      (while (and (> (pos trim) 1) (= (byte-at raw (- (pos trim) 1)) 48))
        (move trim (- (pos trim) 1))))
    (let* ((digits (slice raw 0 (pos trim)))
           (lead (and (begins digits ".") (or (= digits ".") (< room 0) (> room (bytes digits)))))
           (body (if lead (cat "0" digits) digits)))
      (if (and (/= places 0) (= (byte-at body (- (bytes body) 1)) 46)
               (or (< room 0) (> room (bytes body))))
          (cat body "0") body))))
 ; SBCL print.lisp uses the same significant digits in free and
; exponential output. PRIN1 omits the plus sign on a positive exponent.
(defun ct-print-finite ((s node) (f node)) str
  (let* ((parts (ct-decimal-parts f)) (point (pos (at parts 0)))
         (scientific (or (< point -2) (> point 7)))
         (mark (ct-exp-marker s f))
         (body (ct-fixed-point (tag parts) (if scientific 1 point)))
         (fraction (if (= (byte-at body (- (bytes body) 1)) 46) (cat body "0") body)))
    (cat4 (if (cn-sign-bit-set f) "-" "") (if (begins body ".") "0" "") fraction
          (if scientific (cat mark (decimal (- point 1))) (if (= mark "e") "" (cat mark "0"))))))
(defun ct-exp-render ((s node) (v node) (params node) (colon bool) (at-sign bool)) str
  (let* ((w (ct-integer-parameter s (ci-arg params 0) -1 0))
         (d (ct-integer-parameter s (ci-arg params 1) -1 0))
         (e (ct-integer-parameter s (ci-arg params 2) -1 0))
         (scale (ci-arg params 3)) (k (if (ci-null scale) 1 (pos scale)))
         (ovf (ct-char-parameter s (ci-arg params 4) ""))
         (pad (ct-char-parameter s (ci-arg params 5) " "))
         (marker (ct-char-parameter s (ci-arg params 6) "")))
    (cond ((or colon (> (size params) 7)
               (and (not (ci-null scale)) (or (not (dl-number? scale)) (< k -10000) (> k 10000))))
           (ci-bad s "invalid format ~E parameters") "")
          ((not (dl-real? v)) (ct-field (ct-princ-base s v 10) (dt-max 0 w) 1 0 pad false))
          (else
           (let ((f (if (dl-float? v) v (cn-round-float s v "single"))))
             (if (cn-special? f) (ci-print-value s f true 0)
               (let* ((a (dl-abs-exact (dl-exact f)))
                      (parts (if (< d 0) (ct-decimal-parts f) (missing)))
                      (point (cond ((= (tag a) "0") 1) ((< d 0) (pos (at parts 0)))
                                   (else (+ 1 (dl-log-floor a 10)))))
                      (exponent (- point k))
                      (estr (dl-mag (decimal exponent))) (elen (dt-max e (bytes estr)))
                      (sign (cond ((cn-sign-bit-set f) "-") (at-sign "+") (else "")))
                      (room (if (< w 0) -1 (dt-max 0 (- (- w (bytes sign)) (+ 2 elen)))))
                      (places (if (< d 0) -1 (if (> k 0) (dt-max 0 (- (+ d 1) k)) d)))
                      (body (ct-exp-significand f exponent places room
                               (if (< d 0) (ct-fixed-point (tag parts) k) "")))
                      (len (+ (+ (bytes sign) (bytes body)) (+ 2 elen))))
                 (if (and (>= w 0) (/= ovf "") (or (> len w) (and (>= e 0) (> elen e))))
                   (fold (i 0 w) (r "") (cat r ovf))
                   (ct-field (cat4 sign body (if (= marker "") (ct-exp-marker s f) marker)
                             (cat3 (if (< exponent 0) "-" "+") (dl-zeros (- elen (bytes estr))) estr))
                             (dt-max 0 w) 1 0 pad true)))))))))
(defun ct-format-field ((s node) (op str) (v node) (params node) (colon bool) (at-sign bool)) str
  (let ((base (ci-arg params 0)))
    (cond ((or (= op "a") (= op "s")) (ct-object-field s v params (= op "s") colon at-sign))
          ((and (= op "r") (ci-null base))
           (cond ((not (dl-number? v)) (ci-type-error s "expected integer") "")
                 (at-sign (ct-roman s v colon))
                 (else (ct-english s v colon))))
          ((= op "r") (ct-radix-text s v (ct-formatter-arguments params)
                       (ct-integer-parameter s base 10 2) colon at-sign))
          (else (ct-radix-text s v params
                 (cond ((= op "b") 2) ((= op "o") 8) ((= op "x") 16) (else 10)) colon at-sign)))))
 ; Pinned SBCL FORMAT.LISP #\_ and #\I dispatch to the pretty stream.
; On a non-pretty stream these operations intentionally emit nothing.
(defun ct-format-pretty-op ((s node) (out node) (c str) (colon bool)
                            (at-sign bool) (param node) (num node)) unit
  (cond ((= c "_")
         (if (and (found param) (/= (tag param) ""))
           (progn (ci-bad s "format ~_ accepts no parameters") (progn0))
           (when (and (= (tag out) "pretty-format") (dl-truth (ci-var s "*print-pretty*")))
             (push! out (one "format-pretty-op" (pp-break
                (if colon (if at-sign "mandatory" "fill") (if at-sign "miser" "linear")))))
             (progn0))))
        ((or at-sign (and (found num) (/= (tag num) "") (not (ci-null num)) (not (integer? (tag num)))))
         (ci-bad s "format ~I requires integer indentation and no at-sign") (progn0))
        ((and (= (tag out) "pretty-format") (dl-truth (ci-var s "*print-pretty*")))
         (push! out (one "format-pretty-op" (pp-indent (if colon "current" "block")
            (if (integer? (tag num)) (pos num) 0)))) (progn0))
        (else (progn0))) (progn0))
(defun ct-format-buffer ((s node) (dest node)) node
  (node (if (= (tag (ct-output-destination s dest)) "pretty-stream") "pretty-format" "")))
(defun ct-format-emit ((s node) (dest node) (out node)) unit
  (if (/= (tag out) "pretty-format") (ct-emit s dest (join out ""))
    (let ((stream (ct-output-destination s dest)))
      (each out (lambda ((piece node)) unit
        (if (ct-format-op? piece) (progn (push! (at stream 0) (at piece 0)) (progn0))
          (ct-pretty-text stream (tag piece))))))) (progn0))
 ; Pinned FORMAT.LISP directive T and TARGET-FORMAT.LISP tab routines.
; Parameters are resolved exactly once, including comma-separated V and #.
(defun ct-tab-parameter? ((v node)) bool
  (or (ci-null v) (and (integer? (tag v))
       (>= (dl-cmp v (iv-num 0)) 0) (<= (dl-cmp v (iv-num 1000000)) 0))))
(defun ct-format-tab ((s node) (out node) (params node) (colon bool)
                      (at-sign bool) (line node)) unit
  (let* ((a (ci-arg params 0)) (b (ci-arg params 1)))
    (if (or (> (size params) 2) (not (ct-tab-parameter? a)) (not (ct-tab-parameter? b)))
      (progn (ci-bad s "format ~T requires at most two bounded nonnegative integers") (progn0))
      (let* ((n (if (ci-null a) 1 (pos a))) (m (if (ci-null b) 1 (pos b)))
             (kind (if colon (if at-sign "section-relative" "section")
                            (if at-sign "line-relative" "line")))
             (op (pp-tab-op kind n m)))
        (cond ((and colon (ci-null (ci-var s "*print-pretty*"))) (progn0))
              ((= (tag out) "pretty-format")
               (push! out (one "format-pretty-op" op)) (progn0))
              (colon (progn0))
              ((> (size line) 0) (put out (pp-space (pp-tab-size op 0 (pos (at line 0))))) (progn0))
              (else (put out (pp-space (if at-sign n 2))) (progn0)))))) (progn0))
 ; FORMAT.LISP #\W invokes OUTPUT-OBJECT in the current printer
; environment; colon forces pretty and at-sign removes level/length.
(defun ct-format-write-object ((s node) (out node) (obj node) (colon bool)
                                (at-sign bool) (line node)) unit
  (let ((saved (at s 4)))
    (when colon (set-at! s 4 (ci-env (at s 4) "*print-pretty*" (ci-yes))))
    (when at-sign
      (set-at! s 4 (ci-env (ci-env (at s 4) "*print-level*" (ci-nil)) "*print-length*" (ci-nil))))
    (if (= (tag out) "pretty-format")
      (let ((stream (one "pretty-stream" (node "ops"))))
        (ct-pretty-object s (missing) stream obj)
        (each (at stream 0) (lambda ((op node)) unit (push! out (one "format-pretty-op" op)) (progn0))))
      (let* ((column (if (> (size line) 0) (pos (at line 0)) 0))
             (stream (one "output-stream" (one "" (node (pp-space column))))))
        ; Prior text is represented only by its column. The leading
        ; placeholder is stripped from the completed output, never emitted.
        (ct-pretty-object s (missing) stream obj)
        (let ((rendered (join (at stream 0) "")))
          (put out (slice rendered column (bytes rendered))))))
    (set-at! s 4 saved)) (progn0))
 ; FORMAT.LISP PARSE-FORMAT-LOGICAL-BLOCK and TARGET-FORMAT.LISP
; INTERPRET-FORMAT-LOGICAL-BLOCK. Literal prefix/suffix, per-line prefix,
; the actual lexical PPRINT-POP callback and the same argument cursor.
(defun ct-format-flush-logical ((context node)) unit
  (let ((out (at context 2)) (stream (at context 3)) (cursor (at context 4)))
    (fold (i (pos cursor) (size out)) (k 0)
      (let ((piece (at out i)))
        (if (ct-format-op? piece) (progn (push! (at stream 0) (at piece 0)) (progn0))
          (ct-pretty-text stream (tag piece)))) 0)
    (move cursor (size out))) (progn0))
(defun ct-format-logical-body ((s node) (args node)) node
  (let* ((stream (ci-arg args 0)) (code (ci-arg args 1))
         (values (ci-arg args 2)) (popper (ci-arg args 3))
         (out (node "pretty-format")) (saved (at s 4))
         (context (add (add (two "format-popper" values popper) out) stream)))
    (push! context (iv-num 0))
    (set-at! s 4 (ci-env saved "%format-popper" context))
    (ct-run s out code values (iv-num 0) (node "t"))
    (when (ci-ok s) (ct-format-flush-logical context))
    (set-at! s 4 saved) (ci-nil)))
(defun ct-format-literal-segment ((s node) (code node)) str
  (let ((out (node "")))
    (each code (lambda ((d node)) unit
      (if (= (tag d) "literal") (push! out (at d 0))
        (progn (ci-bad s "format logical block prefix/suffix must be literal") (progn0)))))
    (join out "")))
 ; PPRINT-POP, not ordinary FORMAT list packing, owns dotted and
; circular tail handling. Materialize only the reachable argument prefix;
; one more cycle gives the logical printer its repeated-reference check.
(defun ct-format-logical-values ((s node) (arg node)) node
  (let* ((values (node "args")) (cursor (dl-box arg)) (seen (cf-hash-create s (node "args") "eq"))
         (cycle (iv-num -1)) (limit (ci-print-bound s "*print-length*")))
    (while (and (ci-ok s) (ci-more cursor) (< (pos cycle) 0))
      (let* ((cell (at cursor 0)) (prior (cf-hash-value s seen cell)))
        (if (found prior) (move cycle (pos prior))
          (progn
            (cf-hash-set s seen cell (iv-num (size values)))
            (push! values (ci-pop cursor)) (progn0)))))
    (cond ((>= (pos cycle) 0)
           (cond ((and (not (ci-circle-on? s)) (< limit 0))
                  (ci-error s "print-not-readable" "unbounded circular FORMAT logical block") (progn0))
                 (else
                   (let* ((n (size values)) (start (pos cycle))
                          (period (- n start))
                          (target (if (ci-circle-on? s) (+ n period 1) (dt-max n (+ limit 1)))))
                     (fold (i n target) (k 0)
                       (push! values (at values (+ start (rem (- i n) period)))) 0) (progn0)))))
          ((not (ci-null (at cursor 0)))
           ; This final element is never consumed as an ordinary object:
           ; the lexical popper prints it as a dotted tail and exits.
           (push! values (at cursor 0)) (progn0)) (else (progn0))) values))
(defun ct-format-logical-emit ((s node) (out node) (arg node) (code node)
                                (prefix str) (suffix str) (repeat bool) (line node)) unit
  (let* ((stream-var (ci-gen s "format-logical-stream"))
         (arg-var (ci-gen s "format-logical-list"))
         (code-var (ci-gen s "format-logical-code"))
         (values-var (ci-gen s "format-logical-values"))
         (pretty (= (tag out) "pretty-format"))
         (column (if (or pretty (= (size line) 0)) 0 (pos (at line 0))))
         (stream (if pretty (one "pretty-stream" (node "ops"))
                           (one "output-stream" (one "" (node (pp-space column))))))
         (values (if (dl-kind arg "listp") (ct-format-logical-values s arg) (node "args")))
         (scope (ci-bind s (ci-bind s (ci-bind s (ci-bind s (missing)
                    (ci-key stream-var) stream) (ci-key arg-var) arg)
                    (ci-key code-var) code) (ci-key values-var) values))
         (spec (dl-pair stream-var (dl-pair arg-var
                   (dl-pair (ci-keyword s (if repeat "per-line-prefix" "prefix"))
                     (dl-pair (dl-text prefix) (ci-two (ci-keyword s "suffix") (dl-text suffix)))))))
         (popper (ct-pretty-form s "function" (ci-one (ct-pretty-form s "lambda"
                         (ci-two (ci-nil) (ct-pretty-form s "pprint-pop" (ci-nil)))))))
         (body (dl-pair (ci-intern (ci-package s "lispect-sb") "format-logical-body")
                  (dl-pair stream-var (dl-pair code-var (ci-two values-var popper))))))
    (when (ci-ok s) (ct-pretty-block s scope spec (ci-one body)) (progn0))
    (when (ci-ok s)
      (if pretty (each (at stream 0) (lambda ((op node)) unit
                  (push! out (one "format-pretty-op" op)) (progn0)))
        (let ((rendered (join (at stream 0) "")))
          (put out (slice rendered column (bytes rendered))))))) (progn0))
 ; ADD-FILL-STYLE-NEWLINES inserts a fill break following each run of
; literal spaces, except leading spaces adjacent to a tilde-newline.
(defun ct-format-fill-literal ((out node) (literal str) (skip-leading bool)) unit
  (let ((cursor (iv-num 0)) (start (iv-num 0)) (n (bytes literal)))
    (when skip-leading
      (while (and (< (pos cursor) n) (= (peek literal (pos cursor)) 32))
        (move cursor (+ 1 (pos cursor)))))
    (while (< (pos cursor) n)
      (if (= (peek literal (pos cursor)) 32)
        (progn
          (while (and (< (pos cursor) n) (= (peek literal (pos cursor)) 32))
            (move cursor (+ 1 (pos cursor))))
          (push! out (one "literal" (node (slice literal (pos start) (pos cursor)))))
          (push! out (add (two "_" (ci-yes) (ci-nil)) (node "")))
          (move start (pos cursor)))
        (move cursor (+ 1 (pos cursor)))))
    (when (< (pos start) n)
      (push! out (one "literal" (node (slice literal (pos start) n)))))) (progn0))
(defun ct-format-fill-code ((code node)) node
  (let ((out (node (tag code))) (previous (node "")))
    (each code (lambda ((d node)) unit
      ; SBCL inserts fill breaks before nesting directives. Our parser
      ; has already grouped their bodies, so visit each nested segment.
      (cond ((= (tag d) "literal")
             (ct-format-fill-literal out (tag (at d 0)) (= (tag previous) "line-literal")))
            ((ci-has " { [ ( " (tag d))
             (push! out (fold (i 0 (size d)) (copy (node (tag d)))
                          (add copy (if (< i 3) (at d i) (ct-format-fill-code (at d i))))))
             (progn0))
            (else (push! out d) (progn0)))
      (set-tag! previous (tag d)))) out))
(defun ct-format-logical ((s node) (out node) (d node) (args node) (p node) (line node)) unit
  (let* ((count (- (size d) 3)) (colon (dl-truth (at d 0))) (at-sign (dl-truth (at d 1)))
         (prefix (if (>= count 2) (ct-format-literal-segment s (at d 3)) (if colon "(" "")))
         (suffix (if (= count 3) (ct-format-literal-segment s (at d 5)) (if colon ")" "")))
         (raw-code (at d (if (>= count 2) 4 3)))
         (code (if (repl-contains (tag (at d (- (size d) 1))) "@") (ct-format-fill-code raw-code) raw-code))
         (repeat (and (>= count 2) (repl-contains (tag (at d 3)) "@"))))
    (cond ((or (> count 3) (< count 1) (/= (tag (at d 2)) ""))
           (ci-bad s "invalid logical FORMAT block") (progn0))
          (else
            (let ((arg (if at-sign (dl-suffix args (pos p)) (ct-take s args p))))
              (when at-sign (move p (size args)))
              (when (ci-ok s) (ct-format-logical-emit s out arg code prefix suffix repeat line)))))) (progn0))
; Pinned SBCL src/code/format.lisp, PARSE-FORMAT-JUSTIFICATION,
; and src/code/target-format.lisp, INTERPRET-FORMAT-JUSTIFICATION.
; The segment list is rendered to plain strings before distributing gaps.
(defun ct-justify-illegal? ((code node)) bool
  (fold (i 0 (size code)) (bad false)
    (let* ((d (at code i)) (op (tag d)))
      (or bad (= op "w") (= op "_") (= op "i")
          (and (= op "t") (dl-truth (at d 0)))
          (and (= op "<") (begins (tag (at d (- (size d) 1))) ">:"))
          (and (repl-contains "[{(<" op)
               (fold (j 3 (size d)) (seen false) (or seen (ct-justify-illegal? (at d j)))))))))
(defun ct-justify-semi-params ((delimiter str)) node
  (let ((end (iv-num (bytes delimiter))))
    (while (and (> (pos end) 1) (repl-contains ":@" (slice delimiter (- (pos end) 1) (pos end))))
      (move end (- (pos end) 1)))
    (node (slice delimiter 1 (pos end)))))
(defun ct-justify-width ((strings node) (gaps i64) (mincol i64) (colinc i64) (minpad i64)) i64
  (let ((chars (+ (* gaps minpad) (fold (i 0 (size strings)) (n 0) (+ n (pp-column-width (get strings i)))))))
    (if (> chars mincol) (+ mincol (* (/ (+ (- chars mincol) (- colinc 1)) colinc) colinc)) mincol)))
(defun ct-justify-pad ((out node) (state node) (pad str)) unit
  (let* ((gaps (pos (at state 0))) (padding (pos (at state 1)))
         (n (if (= gaps 0) padding (/ padding gaps))))
    (move (at state 0) (- gaps 1)) (move (at state 1) (- padding n))
    (fold (i 0 (dt-max 0 n)) (k 0) (put out pad) 0) (progn0)))
(defun ct-justify-emit ((out node) (strings node) (prefix str) (extra i64) (limit i64)
                       (line node) (left bool) (right bool) (mincol i64) (colinc i64) (minpad i64) (pad str)) unit
  (let* ((gaps (+ (- (size strings) 1) (if left 1 0) (if right 1 0)))
         (width (ct-justify-width strings gaps mincol colinc minpad))
         (chars (fold (i 0 (size strings)) (n 0) (+ n (pp-column-width (get strings i)))))
         (state (two "padding" (iv-num gaps) (iv-num (- width chars))))
         (column (if (> (size line) 0) (pos (at line 0)) 0)))
    (when (and (> (bytes prefix) 0) (> (+ column width extra) limit)) (put out prefix))
    (when (or left (and (not right) (<= (size strings) 1))) (ct-justify-pad out state pad))
    (fold (i 0 (size strings)) (k 0)
      (when (> i 0) (ct-justify-pad out state pad)) (put out (get strings i)) 0)
    (when right (ct-justify-pad out state pad))) (progn0))
(defun ct-justify-read-segments ((s node) (d node) (args node) (p node) (start i64)) node
  (let ((strings (node "args")) (i (iv-num start)) (done (node "")))
    (while (and (ci-ok s) (not (found done)) (< (pos i) (size d)))
      (let* ((buf (node "")) (stopped (ct-run-stop s buf (at d (pos i)) args p (one "t" (iv-num 0)))))
        (if (found stopped) (set-tag! done "yes") (put strings (join buf "")))
        (move i (+ (pos i) 1)))) strings))
(defun ct-format-justify ((s node) (out node) (d node) (args node) (p node) (line node)) unit
  (let* ((closing (tag (at d (- (size d) 1))))
         (bad (fold (i 3 (size d)) (v false) (or v (ct-justify-illegal? (at d i))))))
    (if (or bad (repl-contains closing "@"))
      (progn (ci-bad s "illegal directive inside FORMAT justification block") (progn0))
      (let* ((params (ct-escape-parameters s (at d 2) args p))
             (mincol (ct-integer-parameter s (ci-arg params 0) 0 0))
             (colinc (ct-integer-parameter s (ci-arg params 1) 1 1))
             (minpad (ct-integer-parameter s (ci-arg params 2) 0 0))
             (pad (ct-char-parameter s (ci-arg params 3) " "))
             (first (tag (at d 3)))
             (has-prefix (and (> (size d) 4) (repl-contains first ":")))
             (extra-params (if has-prefix (ct-escape-parameters s (ct-justify-semi-params first) args p) (node "args")))
             (extra (ct-integer-parameter s (ci-arg extra-params 0) 0 0))
             (limit (ct-integer-parameter s (ci-arg extra-params 1) 72 0))
             (prefix-buf (node "")))
        (when (or (> (size params) 4) (> (size extra-params) 2)) (ci-bad s "too many FORMAT justification parameters") (progn0))
        (let* ((escaped (if has-prefix (ct-run-stop s prefix-buf (at d 3) args p (one "t" (iv-num 0))) (missing)))
               (strings (if (found escaped) (node "args") (ct-justify-read-segments s d args p (if has-prefix 4 3)))))
          (when (ci-ok s)
            (ct-justify-emit out strings (if (found escaped) "" (join prefix-buf "")) extra limit line
              (dl-truth (at d 0)) (dl-truth (at d 1)) mincol colinc minpad pad)))))) (progn0))
; SBCL src/code/stream.lisp MAKE-CASE-FROB-STREAM and the four
; CASE-FROB-*-OUT routines. Preserve word state across output pieces,
; including digits, Unicode letters, and nested FORMAT clauses.
(defun ct-format-case-text ((s node) (text str) (colon bool) (at-sign bool)) str
  (let ((items (cf-sequence s (dl-text text))) (out (node "")) (new-word (iv-num 1)))
    (each items (lambda ((c node)) unit
      (let* ((category (pos (sp-category s c)))
             (alpha (or (< category 5) (= category 13)))
             (upper (or (and colon at-sign)
                        (and (or colon at-sign) alpha (= (pos new-word) 1)))))
        (put out (get (sp-case-character s c upper) 0))
        (cond ((and colon (not at-sign)) (move new-word (if alpha 0 1)))
              ((and at-sign (not colon) alpha) (move new-word 0))
              (else (progn0))))))
    (join out "")))
(defun ct-format-case ((s node) (out node) (d node) (args node) (p node)
                      (stop node) (line node) (colon bool) (at-sign bool)) unit
  (if (/= (tag (at d 2)) "")
    (progn (ci-bad s "format ~( accepts no parameters") (progn0))
    (let* ((nested (= (tag out) "case-format"))
           (sub (if nested out (node "case-format")))
           (escaped (ct-run-stop s sub (at d 3) args p line)))
      (unless nested (put out (ct-format-case-text s (join sub "") colon at-sign)))
      (when (found escaped) (set-tag! stop "yes")))) (progn0))
; SBCL FORMAT #\P: colon reuses the previous argument without consuming it;
; parameter rejection must happen before any argument is read.
(defun ct-format-plural ((s node) (out node) (param node) (args node)
                         (p node) (colon bool) (at-sign bool)) unit
  (cond ((and (found param) (/= (tag param) ""))
         (ci-bad s "format ~P accepts no parameters") (progn0))
        ((and colon (or (<= (pos p) 0) (> (pos p) (size args))))
         (ci-bad s "no previous format argument") (progn0))
        (else
         (let ((v (if colon (at args (- (pos p) 1)) (ct-take s args p))))
           (when (ci-ok s)
             (put out (if (ci-eql v (iv-num 1))
                          (if at-sign "y" "") (if at-sign "ies" "s")))))))
  (progn0))
; Pinned SBCL target-format.lisp %FORMAT and #\?: FORMATTER controls
; reuse their parsed directives. @ string retains the original cursor;
; compiled FORMATTER indexes are relative to the remaining arguments.
(defun ct-indirect-run ((s node) (out node) (param node) (args node)
                       (p node) (line node) (colon bool) (at-sign bool)) unit
  (cond ((or colon (and (found param) (/= (tag param) "")))
         (ci-bad s "format ~? accepts no parameters or colon") (progn0))
        ((not (ci-eval-depth-allowed? s))
         (ci-unsupported s "format depth") (progn0))
        (else
         (let* ((control (ct-take s args p))
                (callback (and (/= (tag control) "formatter") (cf-type s control (node "function"))))
                (relative (and at-sign (or callback (= (tag control) "formatter"))))
                (start (pos p))
                (values (cond (relative (dx-tail args start))
                              (at-sign args)
                              (else (ci-pack s (ct-take s args p)))))
                (cursor (if (and at-sign (not relative)) p (iv-num 0))))
           (when (and callback (ci-ok s))
             ; FORMATTER functions return the unused argument tail.
             (let* ((dest (one "output-stream" (node "")))
                    (actual (fold (i 0 (size values)) (v (one "args" dest)) (add v (at values i))))
                    (rest (dl-primary (ce-call s (missing) control actual))))
               (when (ci-ok s)
                 (put out (join (at dest 0) ""))
                 (when relative
                   (let ((n (size (ci-pack s rest))))
                     (if (> n (size values)) (progn (ci-bad s "invalid formatter remainder") (progn0))
                       (move p (- (size args) n))))))))
           (when (and (not callback) (ci-ok s))
             (let ((code (cond ((= (tag control) "formatter") (at control 0))
                               ((= (tag control) "text") (ct-parse s (cp-text control) (iv-num 0) 0))
                               (else (ci-type-error s "format control")))))
               (when (ci-ok s)
                 (move (at s 11) (+ 1 (pos (at s 11))))
                 (ct-run s out code values cursor line)
                 (when relative (move p (+ start (dt-min (pos cursor) (size values)))))
                 (move (at s 11) (- (pos (at s 11)) 1))))))))
  (progn0))
 ; Pinned SBCL target-format.lisp #\*: relative skip consumes args
; (including the logical block popper); explicit/backward positioning
; must satisfy bounds in the original argument list. Never clamp.
(defun ct-format-cursor ((s node) (param node) (args node) (p node)
                         (colon bool) (at-sign bool)) unit
  (let* ((params (ct-escape-parameters s param args p))
         (value (ci-arg params 0))
         (n (if (ci-null value) (iv-num (if at-sign 0 1)) value))
         (start (pos p)) (length-args (size args)))
    (cond ((or (and colon at-sign) (> (size params) 1))
           (ci-bad s "format ~* accepts one parameter and one modifier") (progn0))
          ((not (dl-number? n)) (ci-type-error s "format cursor index") (progn0))
          ((not (ci-ok s)) (progn0))
          (at-sign
           (if (and (>= (dl-cmp n (iv-num 0)) 0)
                    (<= (dl-cmp n (iv-num length-args)) 0))
             (move p (pos n))
             (progn (ci-bad s "format cursor out of bounds") (progn0))))
          (colon
           (if (and (>= (dl-cmp n (iv-num (- start length-args))) 0)
                    (<= (dl-cmp n (iv-num start)) 0))
             (move p (- start (pos n)))
             (progn (ci-bad s "format cursor out of bounds") (progn0))))
          ((<= (dl-cmp n (iv-num 0)) 0) (progn0))
          ((> (dl-cmp n (iv-num (- length-args start))) 0)
           (ci-bad s "format cursor out of bounds") (progn0))
          (else (fold (i 0 (pos n)) (k 0)
                  (when (ci-ok s) (ct-take s args p) (progn0)) 0) (progn0))))
  (progn0))
; SBCL src/code/format.lisp EXTRACT-USER-FUN-NAME and
; src/code/target-format.lisp DEF-FORMAT-INTERPRETER #\/.
; Only the first package separator is special. The remainder is the
; symbol name, including any colons. Resolve the definition on each call.
(defun ct-user-function ((s node) (name str)) node
  (let* ((n (bytes name))
         (end (fold (i 0 n) (k n) (if (and (= k n) (= (byte-at name i) 58)) i k)))
         (start (if (= end n) 0 (+ end (if (= (peek name (+ end 1)) 58) 2 1))))
         (pkg (ci-package s (if (= end n) "common-lisp-user" (lower (slice name 0 end))))))
    (if (found pkg) (ci-intern pkg (lower (slice name start n)))
        (ci-error s "package-error" name))))
(defun ct-user-directive ((s node) (out node) (d node) (args node) (p node)) unit
  (let* ((fn (ct-user-function s (get d 3)))
         (params (ct-escape-parameters s (at d 2) args p))
         (obj (ct-take s args p))
         (pretty (= (tag out) "pretty-format"))
         (stream (if pretty (one "pretty-stream" (node "ops")) (one "output-stream" out)))
         (call (add (add (two "args" stream obj) (at d 0)) (at d 1))))
    (each params (lambda ((v node)) unit (push! call v)))
    (when (ci-ok s)
      (ce-call s (missing) fn call)
      (when pretty
        (each (at stream 0) (lambda ((piece node)) unit
          (push! out (one "format-pretty-op" piece)) (progn0))))) (progn0)))
(defun ct-print ((s node) (out node) (d node) (args node) (p node) (stop node) (line node)) unit
  (let* ((c (tag d)) (colon (and (> (size d) 1) (dl-truth (at d 0))))
         (at-sign (and (> (size d) 1) (dl-truth (at d 1))))
         (param (if (> (size d) 2) (at d 2) (missing)))
         (field (ci-has " a s d b o x r " c))
         (num (if (or (= c "^") (= c "t") (= c "w") (= c "<") (= c "(") (= c "p") (= c "[") (= c "{") (= c "?") (= c "*") (= c "f") (= c "e") (= c "/") field) (missing) (ct-number-parameter s param args p)))
         (n (if (and (/= c "[") (/= c "{") (integer? (tag num))) (dt-min 10000 (dt-max 0 (pos num))) (if (and (= c "*") at-sign) 0 1))))
    (cond
      ((or (= c "literal") (= c "line-literal") (= c "line-literal-colon")) (push! out (at d 0)))
      ((= c "|")
       (fold (i 0 n) (k 0) (put out (get (at s 19) 12)) 0) (progn0))
      ((= c "&")
       (fold (i 0 (dt-max 0 (- n (if (dl-truth line) 1 0)))) (k 0) (put out "\n") 0) (progn0))
      ((or (= c "_") (= c "i")) (ct-format-pretty-op s out c colon at-sign param num))
      ((= c "t") (ct-format-tab s out (ct-escape-parameters s param args p) colon at-sign line))
      ((or (= c "%") (= c "~"))
       (fold (i 0 n) (k 0) (put out (if (= c "~") "~" "\n")) 0) (progn0))
      ((= c "*") (ct-format-cursor s param args p colon at-sign))
      ((= c "^") (ct-format-escape s param args p stop colon at-sign))
      ((= c "p") (ct-format-plural s out param args p colon at-sign))
      ((= c "c") (put out (ct-character s (ct-take s args p) colon at-sign)))
      ((= c "e")
       (let ((params (ct-escape-parameters s param args p)))
         (put out (ct-exp-render s (ct-take s args p) params colon at-sign))))
      ((= c "f")
       (let ((params (ct-escape-parameters s param args p)))
         (put out (ct-fixed-render s (ct-take s args p) params colon at-sign))))
      (field
       (let ((params (ct-escape-parameters s param args p)))
         (put out (ct-format-field s c (ct-take s args p) params colon at-sign))))
      ((= c "w")
       (if (and (found param) (/= (tag param) ""))
         (progn (ci-bad s "format ~W accepts no parameters") (progn0))
         (ct-format-write-object s out (ct-take s args p) colon at-sign line)))
      ((= c "/") (ct-user-directive s out d args p))
      ((= c "?") (ct-indirect-run s out param args p line colon at-sign))
      ((= c "[") (ct-conditional s out d args p stop line param))
      ((= c "{") (ct-iterate s out d args p line param))
      ((= c "<") (if (begins (tag (at d (- (size d) 1))) ">:")
                    (ct-format-logical s out d args p line)
                    (ct-format-justify s out d args p line)))
      ((= c "(") (ct-format-case s out d args p stop line colon at-sign))
      (else (ci-unsupported s (cat "format ~" c)) (progn0)))))
(defun ct-run-stop ((s node) (out node) (code node) (args node) (idx node) (line node)) node
  (let ((stop (node "")))
    ; ~:; in justification needs an output column before it can decide
    ; to break. Pretty-print directives defer that decision, so the two
    ; cannot share a control string, regardless of their order.
    (when (and (fold (i 0 (size code)) (prefix false)
                 (let ((d (at code i)))
                   (or prefix (and (= (tag d) "<") (> (size d) 4)
                                   (repl-contains (get d 3) ":")
                                   (not (begins (get d (- (size d) 1)) ">:"))))))
               (ct-justify-illegal? code))
      (ci-bad s "incompatible FORMAT justification and pretty printing") (progn0))
    (each code (lambda ((d node)) unit
      (when (and (not (found stop)) (ci-ok s))
        (let ((start (size out)) (column (if (> (size line) 0) (pos (at line 0)) 0))
              (previous (tag line)))
          (ct-print s out d args idx stop line)
          (when (ct-format-outer-escaped? s) (set-tag! stop "outer"))
          ; Nested FORMAT runs already update the cursor. Replay their emitted
          ; text once from the saved entry state, not from the nested exit.
          (set-tag! line previous)
          (when (> (size line) 0) (move (at line 0) column))
          (ct-line-update line out start))))) stop))
(defun ct-run ((s node) (out node) (code node) (args node) (idx node) (line node)) unit
  (ct-run-stop s out code args idx line) (progn0))
 ; SBCL target-format.lisp FORMAT/%FORMAT: a function control receives
; the actual destination followed by its arguments. FORMAT discards the
; callback return value (its remainder is used only by indirect FORMAT).
(defun ct-format-function ((s node) (stream node) (fn node) (args node)) node
  (let* ((dest (cond ((ci-null stream) (one "output-stream" (node "")))
                     ((= (tag stream) "t") (ci-var s "*standard-output*"))
                     (else stream)))
         (values (fold (i 0 (size args)) (v (one "args" dest)) (add v (at args i)))))
    (ce-call s (at s 4) fn values)
    (if (ci-null stream) (dl-text (join (at dest 0) "")) (ci-nil))))
(defun cf-format ((s node) (stream node) (fmt node) (args node)) node
  (if (and (/= (tag fmt) "formatter") (cf-type s fmt (node "function")))
    (ct-format-function s stream fmt args)
    (ct-format-direct s stream fmt args)))
(defun ct-format-direct ((s node) (stream node) (fmt node) (args node)) node
  (let* ((dest (if (= (tag stream) "t") (ci-nil) stream))
         (out (if (ci-null stream) (node "") (ct-format-buffer s dest)))
         (cache (at s 24))
         (code (cond ((= (tag fmt) "formatter") (at fmt 0))
                     ((= (tag fmt) "text")
                      (let* ((text (cp-text fmt)) (old (ci-get cache text))
                             (parsed (if (found old) old (ct-parse s text (iv-num 0) 0))))
                        (when (and (ci-ok s) (not (found old)) (> (bytes text) 0))
                          (ci-put cache text parsed) (progn0))
                        parsed))
                     (else (ci-type-error s "format control")))))
    (when (ci-ok s)
      (ct-run s out code args (iv-num 0)
        (if (ci-null stream) (one "t" (iv-num 0)) (ct-output-line s dest))))
    (if (ci-null stream) (dl-text (join out ""))
        (progn (ct-format-emit s dest out) (ci-nil)))))


(defun ct-emit ((s node) (stream node) (text str)) unit
  (let ((out (ct-output-destination s stream)))
    (cond ((sf-closed? out) (ci-io-error s "stream-error" "closed stream" out) (progn0))
          ((= (tag out) "broadcast-stream")
           (each (at out 0) (lambda ((target node)) unit
             (when (ci-ok s) (ct-emit s target text)))))
          ((= (tag out) "pretty-stream") (ct-pretty-text out text))
          ((= (tag out) "output-stream") (sf-write-text s out text))
          ((= (tag out) "stderr") (console "stderr" text) (ct-console-note-line out text))
          ((= (tag out) "stdout") (write text) (ct-console-note-line out text))
          (else (ci-type-error s "output stream") (progn0)))))
; Adapted from the stream.lisp fresh-line contract: return true iff a newline
; was emitted; unknown console position conservatively emits one.
(defun ct-fresh-line ((s node) (stream node)) node
  (let ((dest (ct-output-destination s stream)))
    (cond ((sf-closed? dest) (ci-io-error s "stream-error" "closed stream" dest))
          ((not (sf-output-p dest)) (ci-wrong s "fresh-line" dest "output stream"))
          ((and (= (tag dest) "broadcast-stream") (= (size (at dest 0)) 0)) (ci-nil))
          ((dl-truth (ct-output-line s dest)) (ci-nil))
          (else (ct-emit s dest "\n") (ci-yes)))))
(defun ct-string-input ((s node) (args node) (text node)) node
  (cond ((or (< (size args) 1) (> (size args) 3)) (ci-bad s "make-string-input-stream"))
        ((/= (tag text) "text") (ci-wrong s "make-string-input-stream" text "string"))
        (else
          (let* ((start (if (> (size args) 1) (at args 1) (iv-num 0)))
                 (n (dl-length text)) (end (if (ci-null (ci-arg args 2)) n (at args 2))))
            (if (and (integer? (tag start)) (integer? (tag end))
                     (<= 0 (pos start)) (<= (pos start) (pos end)) (<= (pos end) (pos n)))
              (let* ((src (get text 0))
                     (buffer (if (= (pos end) (pos n)) text
                               (dl-text (slice src 0 (dl-byte-pos src (pos end)))))))
                (two "input-stream" buffer (iv-num (dl-byte-pos src (pos start)))))
              (ci-type-error s "input stream bounds"))))))
; WITH-INPUT-FROM-STRING evaluates bounds outside the new binding.
; INDEX is a generalized place updated only on normal return, in characters.
(defun ct-input-options ((s node) (env node) (spec node)) node
  (let* ((text (cf-text-view s (ce-one s env (ci-first spec 1))))
         (p (dl-box (ci-cdr (ci-cdr spec)))) (opts (node "args")))
    (while (and (ci-ok s) (ci-more p))
      (let* ((key (ci-pop p)) (name (ci-kw key)))
        (if (and (ci-more p) (ci-has " start end index " name))
          (progn (push! opts key)
                 (push! opts (if (= name "index") (ci-pop p) (ce-one s env (ci-pop p)))))
          (progn (ci-bad s "invalid string input option") (progn0)))))
    (let ((args (add (two "args" text (ci-opt opts 0 "start" (iv-num 0)))
                     (ci-opt opts 0 "end" (ci-nil)))))
      (two "input" (if (ci-ok s) (ct-string-input s args text) (ci-nil))
                   (ci-opt opts 0 "index" (missing))))))
(defun ct-stream ((s node) (env node) (spec node) (body node) (output bool)) node
  (let* ((var (ci-car spec)) (saved (at s 4))
         (input (if output (missing) (ct-input-options s env spec)))
         (target (if (and output (ci-pair (ci-cdr spec))) (ce-one s env (ci-first spec 1)) (ci-nil)))
         (options (if (and output (ci-ok s)) (ce-args s env (ci-cdr (ci-cdr spec)) false) (node "args")))
         (stream (if output
                     (if (ci-null target) (one "output-stream" (node ""))
                       (two "output-stream" (node "") (one "fill-target" target)))
                     (at input 0)))
         (specials (ce-let-specials s body))
         (scope (ce-let-bind s env (ci-key var) stream specials))
         (v (if (and (ci-ok s) (sp-valid s options "with-output-to-string" 0 -1 "element-type"))
                (ce-body s (ce-special-scope scope specials) body) (ci-nil))))
    (set-at! s 4 saved)
    (when (and (not output) (ci-ok s) (found (at input 1)))
      (let* ((src (cp-text (at stream 0))) (end (dt-min (bytes src) (pos (at stream 1))))
             (index (dl-length (dl-text (slice src 0 end)))))
        (co-write s env (co-capture-place s env (at input 1)) index) (progn0)))
    (when (sf-string-stream? stream) (set-tag! stream "closed-stream"))
    (if (and output (ci-null target)) (dl-text (join (at stream 0) "")) v)))
; Adapted from src/code/stream.lisp ANSI-STREAM-READ-LINE-FROM-FRC-BUFFER.
; The file overlay has one contiguous buffer, so no chunk join is needed.
; Return both the line and the missing-newline flag, including at EOF.
(defun ct-buffered-line ((s node) (input str) (cursor node) (errorp bool) (fallback node)) node
  (let ((start (pos cursor)) (end (bytes input)))
    (if (>= start end)
      (if errorp (ci-error s "end-of-file" "read-line") (cf-dual fallback true))
      (let ((stop (scan input start true)))
        (move cursor (if (< stop end) (+ 1 stop) stop))
        (cf-dual (dl-text (slice input start stop)) (= stop end))))))
; Standard input is line buffered. Keep the text and byte cursor together
; so the terminal's two-way aliases observe the same pending characters.
(defun ct-refill-stdin ((in node) (blocking bool)) unit
  (when (and blocking (= (tag in) "stdin")
             (>= (pos (at in 1)) (bytes (get (at in 0) 0))))
    (set-at! in 0 (dl-text (console "line" "")))
    (move (at in 1) 0)))
(defun ct-io ((s node) (op str) (args node) (x node) (y node)) node
  (let* ((peek (= op "peek-char")) (stream (if peek y x))
         (eof (ci-arg args (if peek 2 1))) (fallback (ci-arg args (if peek 3 2))))
    (cond
      ((and peek (> (size args) 5)) (ci-bad s op))
      ((and (ci-has " read read-preserving-whitespace read-char read-char-no-hang read-line " op) (> (size args) 4)) (ci-bad s op))
      ((and (= op "write-char") (not (sp-arity s args op 1 2))) (ci-nil))
      ((and (ci-has " input-stream-p output-stream-p get-output-stream-string " op)
            (/= (size args) 1)) (ci-bad s op))
      ((and (ci-has " input-stream-p output-stream-p " op) (not (cf-type s x (node "stream"))))
       (ci-wrong s op x "stream"))
      ((= op "get-output-stream-string")
       (if (and (= (tag x) "output-stream") (sf-string-stream? x))
         (let ((v (if (and (= (size x) 2) (ci-null (at x 1)))
                      (ca-convert s "nil" (node "args")) (dl-text (join (at x 0) "")))))
           (set-at! x 0 (node "")) v) (ci-wrong s op x "string-stream")))
      ((= op "write-char")
       (if (= (tag x) "char") (progn (ct-emit s y (cp-code x)) x) (ci-wrong s op x "character")))
      ((and (ci-has " write-string write-line " op) (/= (size args) 1)
            (not (and (sp-valid s args op 2 -1 "start end") (sf-valid-indices s op args)))) (ci-nil))
      ((or (= op "write-string") (= op "write-line"))
       (if (not (cf-type s (cf-text-view s x) (node "string"))) (ci-wrong s op x "string")
         (let* ((text (cf-text-view s x)) (src (cp-text text)) (opts (dx-tail args 2))
                (n (pos (dl-length text))) (lo (cq-limit s opts "start" 0 n)) (hi (cq-limit s opts "end" n n)))
           (when (> lo hi) (ci-bad s op) (progn0))
           (when (ci-ok s)
             (ct-emit s y (slice src (dl-byte-pos src lo) (dl-byte-pos src hi)))
             (when (= op "write-line") (ct-emit s y "\n"))) x)))
      ((= op "write-to-string")
       (dl-text (ci-print-value s x (dl-truth (ci-opt args 1 "escape" (ci-yes))) 0)))
      ((= op "input-stream-p") (dl-bool (sf-input-p (sf-resolve s x))))
      ((= op "output-stream-p") (dl-bool (sf-output-p (sf-resolve s x))))
      (else
        (let ((in (sf-direction s (cond ((ci-null stream) (ci-var s "*standard-input*"))
                                      ((= (tag stream) "t") (ci-var s "*terminal-io*"))
                                      (else stream)) false)))
          (cond ((sf-closed? in) (ci-io-error s "stream-error" "closed stream" in))
                ((sf-multi-input? in)
                 (let ((errorp (or (dl-truth eof) (<= (size args) (if peek 2 1)))))
                   (cond ((= op "read-line") (sf-composite-line s in errorp fallback))
                         ((or (= op "read") (= op "read-preserving-whitespace"))
                          (sf-composite-object s in errorp fallback (dl-truth (ci-arg args 3))
                                               (= op "read-preserving-whitespace")))
                         (else (sf-composite-character s in peek x errorp fallback)))))
                ((not (and (ci-has " input-stream stdin " (tag in)) (= (get in 0) "text"))) (ci-type-error s op))
                (else
            (ct-refill-stdin in (/= op "read-char-no-hang"))
            (let* ((idx (at in 1)) (text (cp-text (at in 0))) (n (bytes text))
                   (errorp (or (dl-truth eof) (<= (size args) (if peek 2 1)))))
              (when (and peek (dl-truth x))
                (while (and (< (pos idx) n)
                            (let ((ch (cr-char-at text (pos idx))))
                              (if (= (tag x) "t")
                                (= (tag (sh-syntax (ci-var s "*readtable*") ch)) "whitespace")
                                (and (= (tag x) "char") (/= (cp-code x) ch)))))
                  (move idx (+ (pos idx) (bytes (cr-char-at text (pos idx)))))))
              (cond
                ((= op "read-line") (if (and errorp (>= (pos idx) n))
                  (ci-io-error s "end-of-file" op in) (ct-buffered-line s text idx false fallback)))
                ((or (= op "read") (= op "read-preserving-whitespace"))
                 (when (and (= op "read-preserving-whitespace") (ci-null (ci-arg args 3)))
                   (cp-retry-read s in idx))
                 (cr-stream-object s in text idx (dl-truth (ci-var s "*read-suppress*"))
                                   (dl-truth (ci-arg args 3)) errorp fallback
                                   (= op "read-preserving-whitespace")))
                ((>= (pos idx) n) (if errorp (ci-io-error s "end-of-file" op in) fallback))
                (else (let* ((start (pos idx)) (last (iv-num (+ start 1))))
                        (while (and (< (pos last) n) (= (logand (byte-at text (pos last)) 192) 128))
                          (move last (+ 1 (pos last))))
                        (unless peek (move idx (pos last)))
                        (one "char" (node (slice text start (pos last)))))))))))))))
; The stream is not a FORMAT argument. Keep the cursor relative to the
; control string arguments so absolute ~@* indices and # use the same base.
(defun ct-formatter-arguments ((args node)) node
  (fold (i 1 (size args)) (v (node "args")) (add v (at args i))))
(defun ct-formatter ((s node) (fn node) (args node)) node
  (if (= (size args) 0) (ci-bad s "missing formatter stream")
    (let ((out (ct-format-buffer s (at args 0))) (p (iv-num 0)) (values (ct-formatter-arguments args)))
      (ct-run s out (at fn 0) values p (ct-output-line s (at args 0)))
      (when (ci-ok s) (ct-format-emit s (at args 0) out))
      (dl-suffix values (dt-min (pos p) (size values))))))


; Explicit block-start/end op queue, corresponding to SBCL pending blocks.
; Nested depth and matching block ends prevent a child from consuming parent ops.
(defun pp-block-op ((repeat-prefix str) (suffix str)) node (two "start" (node repeat-prefix) (node suffix)))
(defun pp-end-op () node (node "end"))
(defun pp-matching-end ((ops node) (start i64)) i64
  (let ((depth (node "1")) (match-end (node (decimal (size ops)))))
    (fold (i (+ start 1) (size ops)) (k 0)
      (when (> (integer (tag depth)) 0)
        (let ((kind (tag (at ops i))))
          (when (= kind "start") (set-tag! depth (decimal (+ 1 (integer (tag depth))))))
          (when (= kind "end")
            (set-tag! depth (decimal (- (integer (tag depth)) 1)))
            (when (= (integer (tag depth)) 0) (set-tag! match-end (decimal i))))))
      0)
    (integer (tag match-end))))
 ; SBCL PPRINT.LISP COMPUTE-TAB-SIZE and INDEX-COLUMN: absolute and
; relative tabs use the logical section origin, including skipped breaks.
(defun pp-tab-op ((kind str) (column i64) (inc i64)) node
  (add (two "tab" (node kind) (iv-num column)) (iv-num inc)))
(defun pp-tab-size ((op node) (section i64) (column i64)) i64
  (let* ((kind (tag (at op 0))) (colnum (pos (at op 1))) (colinc (pos (at op 2)))
         (origin (if (or (= kind "section") (= kind "section-relative")) section 0))
         (position (- column origin)))
    (cond ((or (= kind "line-relative") (= kind "section-relative"))
           (if (<= colinc 1) colnum
             (let ((r (rem (+ position colnum) colinc)))
               (if (= r 0) colnum (+ colnum (- colinc r))))))
          ((< position colnum) (- colnum position))
          ((= colinc 0) 0)
          (else (- colinc (rem (- position colnum) colinc))))))
(defun pp-queue-section ((ops node) (start i64) (initial-depth i64) (depth-limit i64)
                         (column i64) (section-start i64)) node
  ; Return cumulative text width and whether a terminating forced break occurs
  ; before the first newline at or above the section's depth.
  (let ((depth (node (decimal initial-depth))) (done (node "no")) (force (node "no"))
        (section (iv-num section-start)) (pending-tabs (iv-num 0)))
    (let ((width
      (fold (i start (size ops)) (width 0)
        (let* ((op (at ops i)) (kind (tag op)))
          (cond ((= (tag done) "yes") width)
                ((= kind "text")
                 (let ((n (pp-column-width (tag (at op 0)))))
                   (when (> n 0) (move pending-tabs 0)) (+ width n)))
                ((= kind "tab")
                 (let ((n (pp-tab-size op (pos section) (+ column width))))
                   (move pending-tabs (+ (pos pending-tabs) n)) (+ width n)))
                ((= kind "start") (move section (+ column width)) (set-tag! depth (decimal (+ 1 (integer (tag depth))))) width)
                ((= kind "end") (set-tag! depth (decimal (- (integer (tag depth)) 1))) width)
                ((= kind "break")
                 (move section (+ column width))
                 (when (and (> (integer (tag depth)) depth-limit)
                       (or (= (tag (at op 0)) "literal") (= (tag (at op 0)) "mandatory")))
                   (set-tag! force "yes"))
                 ; INDEX-COLUMN stops before ops at the terminal newline's
                 ; exact position, so same-position pending tabs do not fit-test.
                 (if (<= (integer (tag depth)) depth-limit)
                   (progn (set-tag! done "yes") (- width (pos pending-tabs))) width))
                (else width))))))
      (let ((out (node (decimal width)))) (push! out force) out))))
(defun pp-new-frame ((parent node) (column i64) (prefix str) (line i64) (end i64) (flat bool) (parent-section i64) (suffix str)) node
  (let* ((ret (node "frame")) (base (tag (at parent 2)))
         (repeat (if (= prefix "") base
                   (cat (cat base (pp-space (- (- column (pp-column-width prefix)) (pp-column-width base)))) prefix))))
    (push! ret (node (decimal column))) ; start
    (push! ret (node (decimal (if (> column (pp-column-width repeat)) column (pp-column-width repeat)))))
    (push! ret (node repeat))
    (push! ret (node (decimal line))) ; section line
    (push! ret (node (decimal end)))
    (push! ret (node (if flat "yes" "no")))
    (push! ret (iv-num parent-section)) (push! ret (node suffix)) ret))
 ; SBCL OUTPUT-LINE: emit the consumed line, the abbreviation marker,
; and all active logical-block suffixes before discarding the rest.
(defun pp-abbreviate-line ((state node) (out node) (stack node) (level i64) (kind str)) unit
  (push! out (node (if (= kind "literal") (tag (at state 0)) (pp-trim-right (tag (at state 0))))))
  (push! out (node " .."))
  (fold (i 0 level) (k 0)
    (push! out (at (at stack (- level i)) 7)) 0)
  (pp-set-line state "") (progn0))
 ; FITS-ON-LINE-P reserves the marker and active suffix widths when
; the captured line limit equals the current line number.
(defun pp-fit-margin ((margin i64) (limit i64) (line i64) (stack node) (level i64)) i64
  (if (/= limit line) margin
    (- (- margin 3) (fold (i 0 level) (width 0)
      (+ width (pp-column-width (tag (at (at stack (+ i 1)) 7))))))))
(defun pp-queue-render-at-column ((ops node) (margin i64) (has-miser bool)
                                  (miser-width i64) (start-column i64) (line-limit i64)) str
  (let* ((root (node "frame")) (stack (node "stack")) (state (node "state")) (out (node "")))
    (push! root (node "0")) (push! root (node "0")) (push! root (node "")) (push! root (node "0")) (push! root (node (decimal (size ops)))) (push! root (node "no")) (push! root (iv-num start-column)) (push! root (node ""))
    (push! stack root) (push! state (node "")) (push! state (node "0")) (push! state (node "0"))
    (let ((level (node "0")) (base (iv-num start-column)) (section (iv-num start-column)) (stopped (node "no")))
      (fold (i 0 (size ops)) (k 0)
        (unless (= (tag stopped) "yes")
        (let* ((frame (at stack (integer (tag level)))) (op (at ops i))
               (kind (tag op)) (col (+ (pos base) (pp-column-width (tag (at state 0))))) (flat (= (tag (at frame 5)) "yes"))
               (miser (pp-misering margin (integer (tag (at frame 0))) has-miser miser-width))
               (fit-margin (pp-fit-margin margin line-limit (pp-state-number state 2) stack (pos level))))
          (cond ((= kind "text") (pp-set-line state (cat (tag (at state 0)) (tag (at op 0)))))
                ((= kind "tab") (pp-set-line state (cat (tag (at state 0)) (pp-space (pp-tab-size op (pos section) col)))))
                ((= kind "start")
                 (let* ((old-section (pos section))
                        (end (pp-matching-end ops i)) (scan (pp-queue-section ops (+ i 1) 1 0 col col))
                        (fits (and (not (= (tag (at scan 0)) "yes"))
                               (= (pp-fits-on-line (- fit-margin col) true (integer (tag scan)) false 0) 1)))
                        (child (pp-new-frame frame col (tag (at op 0)) (pp-state-number state 2) end (or flat fits) old-section (tag (at op 1)))))
                   (move section col)
                   (set-tag! level (decimal (+ 1 (integer (tag level)))))
                   (if (= (integer (tag level)) (size stack)) (push! stack child) (set-at! stack (integer (tag level)) child))))
                ((= kind "end")
                 ; An active child was pushed onto the logical block stack.
                 ; Flat queued contents stay in the parent's index scan.
                 (unless flat (move section (pos (at frame 6))))
                 (set-tag! level (decimal (- (integer (tag level)) 1))))
                ((and (not flat) (= kind "indent") (not miser))
                 (set-tag! (at frame 1) (decimal (pp-indent-column (pp-column-width (tag (at frame 2)))
                    (if (= (tag (at op 0)) "current") col (integer (tag (at frame 0)))) (integer (tag (at op 1)))))))
                ((= kind "break")
                 (move section col)
                 (let* ((break-kind (tag (at op 0))) (scan (pp-queue-section ops (+ i 1) 0 0 col col))
                        (next-fit (if (= (tag (at scan 0)) "yes") 0
                          (pp-fits-on-line (- fit-margin col) true (integer (tag scan)) false 0)))
                        (decision (pp-newline-decision break-kind miser (pp-state-number state 2) (integer (tag (at frame 3))) next-fit)))
                   (when (and (not flat) (= decision 1))
                     (if (and (>= line-limit 0) (>= (+ 1 (pp-state-number state 2)) line-limit))
                       (progn
                         (pp-abbreviate-line state out stack (pos level) break-kind)
                         (set-tag! stopped "yes"))
                       (progn
                         (pp-set-number state 1 (integer (tag (at frame 1))))
                         (pp-emit-break state out (tag (at frame 2)) break-kind)
                         (move base 0)
                         (move section (pp-column-width (tag (at state 0))))
                         (unless (= break-kind "literal") (set-tag! (at frame 3) (decimal (pp-state-number state 2)))))))))
                (else (assert true))))) 0))
    (push! out (node (tag (at state 0)))) (join out "")))


; Bounded port of SBCL pretty-stream operations with nested queued blocks.
; Dispatch tables and direct public PPRINT are still incomplete.
(defun ct-pretty-text ((stream node) (text str)) unit
  (let ((ops (at stream 0)) (start (iv-num 0)))
    (fold (i 0 (bytes text)) (k 0)
      (when (= (byte-at text i) 10)
        (when (> i (pos start)) (push! ops (pp-text (slice text (pos start) i))))
        (push! ops (pp-break "literal")) (move start (+ i 1)))
      0)
    (when (< (pos start) (bytes text))
      (push! ops (pp-text (slice text (pos start) (bytes text))))) (progn0)))
(defun ct-pretty-tab ((s node) (args node)) node
  (let* ((kind (ci-arg args 0)) (column (ci-arg args 1)) (inc (ci-arg args 2))
         (dest (ct-output-destination s (ci-arg args 3))))
    (cond ((not (sp-arity s args "pprint-tab" 3 4)) (ci-nil))
          ((not (and (ci-keyword? kind) (ci-has " line line-relative section section-relative " (ci-name kind))))
           (ci-wrong s "pprint-tab" kind "keyword"))
          ((not (and (integer? (tag column)) (>= (dl-cmp column (iv-num 0)) 0) (<= (dl-cmp column (iv-num 1000000)) 0)))
           (ci-wrong s "pprint-tab" column "bounded unsigned integer"))
          ((not (and (integer? (tag inc)) (>= (dl-cmp inc (iv-num 0)) 0) (<= (dl-cmp inc (iv-num 1000000)) 0)))
           (ci-wrong s "pprint-tab" inc "bounded unsigned integer"))
          ((ci-null (ci-var s "*print-pretty*")) (ci-nil))
          ((= (tag dest) "pretty-stream") (push! (at dest 0) (pp-tab-op (ci-name kind) (pos column) (pos inc))) (ci-nil))
          ((sf-output-p dest) (ci-nil))
          (else (ci-wrong s "pprint-tab" dest "output stream")))))
(defun ct-pretty-op ((s node) (op str) (args node)) node
  (let* ((newline (= op "pprint-newline")) (kind (ci-arg args 0))
         (dest (ct-output-destination s (ci-arg args (if newline 1 2)))))
    (cond ((not (sp-arity s args op (if newline 1 2) (if newline 2 3))) (ci-nil))
          ((not (ci-keyword? kind)) (ci-wrong s op kind "keyword"))
          ((not (ci-has (if newline " linear fill miser mandatory " " block current ") (ci-name kind))) (ci-bad s op))
          ((and (not newline) (not (dl-real? (ci-arg args 1)))) (ci-wrong s op (ci-arg args 1) "real"))
          ((ci-null (ci-var s "*print-pretty*")) (ci-nil))
          ((= (tag dest) "pretty-stream")
           (push! (at dest 0) (if newline (pp-break (ci-name kind))
                            (pp-indent (ci-name kind) (pos (dl-primary (cf-call s (missing) "truncate" (one "args" (ci-arg args 1))))))))
           (ci-nil))
          ((sf-output-p dest) (ci-nil))
          (else (ci-wrong s op dest "output stream")))))
(defun ct-pretty-options ((s node) (env node) (keys node)) node
  (let ((opts (node "options")) (cur (dl-box keys)) (seen (ci-table 17)))
    (push! opts (dl-text "")) (push! opts (ci-nil)) (push! opts (dl-text ""))
    (while (and (ci-ok s) (ci-pair (at cur 0)))
      (let ((key (ci-car (at cur 0))) (tail (ci-cdr (at cur 0))))
        (if (or (not (ci-keyword? key)) (not (ci-pair tail)))
          (progn (ci-bad s "pprint-logical-block options") (progn0))
          (let* ((name (ci-name key)) (v (cf-text-view s (ce-one s env (ci-car tail)))))
            (cond ((not (ci-has " prefix per-line-prefix suffix " name)) (progn (ci-bad s "pprint-logical-block option") (progn0)))
                  ((found (ci-get seen name)) (progn0))
                  ((not (= (tag v) "text")) (progn (ci-wrong s "pprint-logical-block" v "string") (progn0)))
                  ((= name "suffix") (set-at! opts 2 v) (ci-put seen name (ci-yes)) (progn0))
                  ((or (found (ci-get seen "prefix")) (found (ci-get seen "per-line-prefix")))
                   (progn (ci-bad s "conflicting logical block prefixes") (progn0)))
                  (else (set-at! opts 0 v) (set-at! opts 1 (dl-bool (= name "per-line-prefix")))
                        (ci-put seen name (ci-yes)) (progn0)))
            (set-at! cur 0 (ci-cdr tail))))))
    (unless (ci-null (at cur 0)) (progn (ci-bad s "pprint-logical-block options") (progn0))) opts))
 ; Adapt pinned SBCL early-pprint.lisp lexical macrolet and
; pprint.lisp PPRINT-LENGTH-CHECK. Generated binding identities cannot
; capture user variables, and every nested block has its own cursor/count.
(defun ct-pretty-form ((s node) (name str) (args node)) node
  (dl-pair (ci-cl-symbol s name) args))
(defun ct-pretty-if ((s node) (test node) (yes node) (no node)) node
  (ct-pretty-form s "if" (dl-pair test (ci-two yes no))))
(defun ct-pretty-return ((s node) (block node)) node
  (ct-pretty-form s "return-from" (ci-one block)))
(defun ct-pretty-macro ((s node) (name str) (expansion node)) node
  (dl-pair (ci-cl-symbol s name) (ci-two (ci-nil)
    (ct-pretty-form s "quote" (ci-one expansion)))))
(defun ct-pretty-length-form ((s node) (binding node) (cursor node)
                             (counter node) (block node) (supplied bool)) node
  (let* ((stop (ct-pretty-return s block))
         (abbrev (ct-pretty-form s "and" (ci-two
           (ct-pretty-form s "not" (ci-one (ci-cl-symbol s "*print-readably*")))
           (ct-pretty-form s "eql" (ci-two counter (ci-cl-symbol s "*print-length*"))))))
         (ellipsis (ct-pretty-form s "write-string" (ci-two (dl-text "...") binding)))
         (dotted (ct-pretty-form s "write-string" (ci-two (dl-text ". ") binding)))
         (emit-tail (ct-pretty-if s (ct-pretty-form s "or" (ci-two
                          (ci-cl-symbol s "*print-escape*") (ci-cl-symbol s "*print-readably*")))
                           (ct-pretty-form s "prin1" (ci-two cursor binding))
                           (ct-pretty-form s "princ" (ci-two cursor binding))))
         (increment (ct-pretty-form s "incf" (ci-one counter)))
         (pop-value (if supplied (ct-pretty-form s "pop" (ci-one cursor)) (ci-nil)))
         (consume (ct-pretty-form s "progn" (ci-two increment pop-value)))
         (tail-test (ct-pretty-form s "and" (dl-pair cursor (ci-two
                     (ct-pretty-form s "plusp" (ci-one counter))
                     (dl-pair (ci-intern (ci-package s "lispect-sb") "pretty-circle-tail-p") (ci-one cursor))))))
         (tail-guard (if supplied (ct-pretty-if s tail-test
             (ct-pretty-form s "progn" (dl-pair dotted (ci-two emit-tail stop))) consume) consume))
         (limited (ct-pretty-if s abbrev (ct-pretty-form s "progn" (ci-two ellipsis stop)) tail-guard)))
    (if supplied
      (ct-pretty-if s (ct-pretty-form s "not" (ci-one (ct-pretty-form s "listp" (ci-one cursor))))
          (ct-pretty-form s "progn" (dl-pair dotted (ci-two emit-tail stop))) limited)
      limited)))
(defun ct-pretty-list-body ((s node) (env node) (binding node) (obj node)
                           (supplied bool) (body node)) node
  (let* ((cursor (ci-gen s "pretty-list")) (counter (ci-gen s "pretty-count"))
         (block (ci-gen s "pretty-block")) (stop (ct-pretty-return s block))
         (exit-form (if supplied
                      (ct-pretty-if s (ct-pretty-form s "null" (ci-one cursor)) stop (ci-nil)) stop))
         (pop-form (ct-pretty-length-form s binding cursor counter block supplied))
         (macros (ci-two (ct-pretty-macro s "pprint-exit-if-list-exhausted" exit-form)
                         (ct-pretty-macro s "pprint-pop" pop-form)))
         (lexical (ct-pretty-form s "macrolet" (dl-pair macros body)))
         (wrapped (ct-pretty-form s "block" (ci-two block lexical)))
         (scope (ci-bind s (ci-bind s env (ci-key cursor) obj) (ci-key counter) (iv-num 0))))
    (ce-one s scope wrapped)))
(defun ct-pretty-capture ((s node) (env node) (binding node) (stream node) (opts node)
                         (obj node) (supplied bool) (body node)) unit
  (if (ct-pretty-level-exhausted? s) (ct-pretty-text stream "#")
    (let* ((ops (at stream 0)) (prefix (cp-text (at opts 0))) (suffix (cp-text (at opts 2)))
         (saved (at s 4)))
    (push! ops (pp-text prefix))
    (push! ops (pp-block-op (if (dl-truth (at opts 1)) prefix "") suffix))
    (set-at! s 4 (ci-env saved "%pretty-depth" (iv-num (+ 1 (ci-pretty-depth s)))))
    (ct-pretty-list-body s (ci-bind s env (ci-key binding) stream) binding obj supplied body)
    (set-at! s 4 saved)
    (when (ci-ok s) (push! ops (pp-end-op)) (push! ops (pp-text suffix))) (progn0))))
(defun ct-pretty-level-exhausted? ((s node)) bool
  (let ((level (ci-print-bound s "*print-level*")))
    (and (>= level 0) (>= (ci-pretty-depth s) level))))
 ; SBCL WITH-CIRCULARITY-DETECTION: when starting a table, run the
; logical body once without marking the root, discard output, then assign.
(defun ct-pretty-circle-once ((s node) (env node) (binding node) (stream node)
                             (opts node) (obj node) (supplied bool) (body node)) unit
  (let ((marker (if supplied (ci-circle-check s obj true "logical") "NIL")))
    (unless (= marker "T")
      (when (integer? marker) (ct-pretty-text stream (ci-circle-label marker)))
      (unless (and (integer? marker) (< (integer marker) 0))
        (ct-pretty-capture s env binding stream opts obj supplied body)))) (progn0))
(defun ct-pretty-circle-capture ((s node) (env node) (binding node) (stream node)
                                (opts node) (obj node) (supplied bool) (body node)) unit
  (cond ((or (not supplied) (not (ci-circle-on? s)) (not (ci-circle-eligible? obj)))
         (ct-pretty-capture s env binding stream opts obj supplied body))
        ((found (ci-circle-context s))
         (ct-pretty-circle-once s env binding stream opts obj supplied body))
        (else
          (let* ((saved (at s 4)) (state (ci-circle-new s))
                 (discard (one "pretty-stream" (node "ops"))))
            (set-at! s 4 (ci-env saved "%printer-circle-state" state))
            (ct-pretty-capture s env binding discard opts obj supplied body)
            (set-tag! state "emit") (move (at state 1) 0)
            (when (ci-ok s) (ct-pretty-circle-once s env binding stream opts obj supplied body))
            (set-at! s 4 saved)))) (progn0))
(defun ct-pretty-block ((s node) (env node) (spec node) (body node)) node
  (let* ((var (ci-car spec)) (object-form (ci-first spec 1))
         (obj (ce-one s env object-form))
         (binding (cond ((ci-null var) (ci-cl-symbol s "*standard-output*"))
                        ((= (tag var) "t") (ci-cl-symbol s "*terminal-io*"))
                        (else var)))
         (dest (ct-output-destination s (ce-one s env binding)))
         (opts (ct-pretty-options s env (ci-cdr (ci-cdr spec))))
         (margin (ci-var s "*print-right-margin*")) (miser (ci-var s "*print-miser-width*")))
    (cond ((not (ci-ok s)) (ci-nil))
          ((/= (tag binding) "sym") (ci-bad s "pprint-logical-block stream variable"))
          ((not (sf-output-p dest))
           (ci-wrong s "pprint-logical-block" dest "output stream"))
          ((not (dl-kind obj "listp"))
           (ct-emit s dest (ci-print-value s obj
             (or (dl-truth (ci-var s "*print-escape*")) (dl-truth (ci-var s "*print-readably*"))) 0)) (ci-nil))
          ((= (tag dest) "pretty-stream") (ct-pretty-circle-capture s env binding dest opts obj (not (ci-null object-form)) body) (ci-nil))
          (else
            (let* ((stream (one "pretty-stream" (node "ops")))
                   (width (if (ci-null margin) 80 (pos margin)))
                   (mw (if (ci-null miser) 0 (pos miser)))
                   (lines (ci-print-bound s "*print-lines*")))
              (ct-pretty-circle-capture s env binding stream opts obj (not (ci-null object-form)) body)
              (when (ci-ok s)
                (ct-emit s dest (pp-queue-render-at-column (at stream 0) width (not (ci-null miser)) mw (ct-output-column dest) lines)))
              (ci-nil))))))

; SBCL PPRINT.LISP PPRINT-FILL and PPRINT-LINEAR use the same logical
; block protocol. Optional colon controls paired delimiters; at-sign
; is ignored, as in the upstream public interface.
 ; Translation of pinned PPRINT.LISP formatter controls for block,
; if, progv, and prog2 into the existing logical-block operation protocol.
(defun pp-form-indent ((s node) (stream node) (kind str) (amount i64)) node
  (ct-pretty-form s "pprint-indent" (dl-pair (ci-keyword s kind) (ci-two (iv-num amount) stream))))
(defun pp-form-break ((s node) (stream node) (kind str)) node
  (ct-pretty-form s "pprint-newline" (ci-two (ci-keyword s kind) stream)))
(defun pp-special-part ((forms node) (exit node) (space node) (br node) (emit node)) unit
  (push! forms exit) (push! forms space) (push! forms br) (push! forms emit) (progn0))
(defun pp-special-body ((s node) (op str) (stream node) (emit node) (exit node) (space node)) node
  (let ((forms (two "args" exit emit))
        (linear (pp-form-break s stream "linear")) (fill (pp-form-break s stream "fill"))
        (mandatory (pp-form-break s stream "mandatory")))
    (if (= op "lispect-sb::pprint-if")
      (progn
        (push! forms exit) (push! forms space) (push! forms (pp-form-indent s stream "current" 0))
        (push! forms emit)
        (push! forms (ct-pretty-form s "loop" (ci-two exit (ct-pretty-form s "progn" (dl-pair space (ci-two mandatory emit)))))))
      (progn
        (push! forms exit) (push! forms (pp-form-indent s stream "block" 3))
        (push! forms space) (push! forms (if (= op "lispect-sb::pprint-progv") linear fill)) (push! forms emit)
        (when (or (= op "lispect-sb::pprint-progv") (= op "lispect-sb::pprint-prog2"))
          (pp-special-part forms exit space linear emit))
        (push! forms (pp-form-indent s stream "block" 1))
        (push! forms (ct-pretty-form s "loop" (ci-two exit (ct-pretty-form s "progn" (dl-pair space (ci-two linear emit))))))))
    (dl-suffix forms 0)))
(defun ct-pretty-list-call ((s node) (env node) (op str) (args node)) node
  (if (not (sp-arity s args op 2 (if (= op "pprint-tabular") 5 4))) (ci-nil)
    (let* ((stream-var (ci-gen s "pprint-output"))
           (list-var (ci-gen s "pprint-input"))
           (item-var (ci-gen s "pprint-item"))
           (parens (or (< (size args) 3) (dl-truth (ci-arg args 2))))
           (spec (dl-pair stream-var (dl-pair list-var
                   (dl-pair (ci-keyword s "prefix") (dl-pair (dl-text (if parens "(" ""))
                     (ci-two (ci-keyword s "suffix") (dl-text (if parens ")" ""))))))))
           (exit-form (ct-pretty-form s "pprint-exit-if-list-exhausted" (ci-nil)))
           (print-object (dl-pair (ci-intern (ci-package s "lispect-sb") "pprint-output-object")
                           (ci-two stream-var item-var)))
           (emit-object (ct-pretty-form s "let"
             (ci-two (ci-one (ci-two item-var (ct-pretty-form s "pprint-pop" (ci-nil)))) print-object)))
           (space (ct-pretty-form s "write-char" (ci-two (one "char" (node " ")) stream-var)))
           (newline (ct-pretty-form s "pprint-newline"
             (ci-two (ci-keyword s (if (= op "pprint-linear") "linear" "fill")) stream-var)))
           (tabsize (if (ci-null (ci-arg args 4)) (iv-num 16) (ci-arg args 4)))
           (tab (ct-pretty-form s "pprint-tab" (dl-pair (ci-keyword s "section-relative")
              (dl-pair (iv-num 0) (ci-two tabsize stream-var)))))
           (tail (if (= op "pprint-tabular") (ci-two tab newline) (ci-one newline)))
           (loop-form (ct-pretty-form s "loop" (dl-pair emit-object (dl-pair exit-form (dl-pair space tail)))))
           (scope (ci-bind s (ci-bind s env (ci-key stream-var) (ci-arg args 0)) (ci-key list-var) (ci-arg args 1))))
      (cond ((= op "lispect-sb::pprint-fun-call")
        (let ((indent (ct-pretty-form s "pprint-indent" (dl-pair (ci-keyword s "current") (ci-two (iv-num 0) stream-var)))))
          (ct-pretty-block s scope spec (dl-pair exit-form (dl-pair emit-object
             (dl-pair exit-form (dl-pair space (dl-pair newline (ci-two indent loop-form)))))))))
        ((ci-has " lispect-sb::pprint-if lispect-sb::pprint-block lispect-sb::pprint-progv lispect-sb::pprint-prog2 " op)
         (ct-pretty-block s scope spec (pp-special-body s op stream-var emit-object exit-form space)))
        (else (ct-pretty-block s scope spec (ci-two exit-form loop-form)))))))

; Pinned SBCL PPRINT.LISP COPY-PPRINT-DISPATCH, SET-PPRINT-DISPATCH,
; PPRINT-DISPATCH: entries are identity-independent from the copied table,
; type equality replaces an entry, higher real priority wins. Initial
; generic cons and ugly-object branches are available; specialized syntax
; and aggregate initial dispatch entries remain separate port work.
(defun pp-dispatch-table () node (two "pprint-dispatch-table" (node "entries") (node "cons-entries")))
(defun pp-dispatch-copy ((table node)) node
  (let ((out (pp-dispatch-table)))
    (unless (ci-null table)
      (each (at table 0) (lambda ((entry node)) unit (push! (at out 0) entry) (progn0)))
      (each (at table 1) (lambda ((entry node)) unit (push! (at out 1) entry) (progn0))))
    out))
 ; SBCL maps a CONS whose CAR is a MEMBER type and CDR is universal
; by each individual EQL key, even if overlapping type specifiers differ.
(defun pp-dispatch-keys ((s node) (ty node)) node
  (let ((args (ci-cdr ty)))
    (if (and (ci-pair ty) (= (ci-name (ci-car ty)) "cons") (ci-pair args)
             (or (ci-null (ci-cdr args)) (ci-has " * t " (ci-name (ci-first args 1)))))
      (let ((car-type (ci-car args)))
        (cond ((and (ci-pair car-type) (= (ci-name (ci-car car-type)) "member"))
               (ci-pack s (ci-cdr car-type)))
              ((and (ci-pair car-type) (= (ci-name (ci-car car-type)) "eql")
                    (ci-pair (ci-cdr car-type)) (ci-null (ci-cdr (ci-cdr car-type))))
               (one "args" (ci-first car-type 1)))
              (else (missing))))
      (missing))))
(defun pp-dispatch-key-set ((table node) (key node) (entry node)) unit
  (let ((out (node "cons-entries")))
    (each (at table 1) (lambda ((mapping node)) unit
      (unless (ci-eql key (at mapping 0)) (push! out mapping)) (progn0)))
    (push! out (two "mapping" key (if (found entry) entry (node "deleted"))))
    (set-at! table 1 out)) (progn0))
(defun pp-dispatch-cons-entry ((v node) (table node)) node
  (if (and (ci-pair v) (not (ci-null table)))
    (let ((hit (dl-box (missing))))
      (each (at table 1) (lambda ((mapping node)) unit
        (when (ci-eql (ci-car v) (at mapping 0)) (dl-store hit (at mapping 1))) (progn0)))
      (dl-load hit)) (missing)))
(defun pp-dispatch-deleted? ((v node) (table node)) bool
  (= (tag (pp-dispatch-cons-entry v table)) "deleted"))
(defun pp-dispatch-set ((s node) (table node) (ty node) (fn node) (priority node)) node
  (let ((keys (pp-dispatch-keys s ty))
        (entry (if (ci-null fn) (missing) (add (two "entry" ty fn) priority))))
    (if (found keys)
      (each keys (lambda ((key node)) unit (pp-dispatch-key-set table key entry)))
      (let ((entries (node "entries")))
        (each (at table 0) (lambda ((old node)) unit
          (unless (ci-equal s ty (at old 0)) (push! entries old)) (progn0)))
        (when (found entry) (push! entries entry))
        (set-at! table 0 entries))) (ci-nil)))
(defun pp-dispatch-find ((s node) (v node) (table node)) node
  (let ((best (dl-box (missing))))
    (unless (ci-null table)
      (each (at table 0) (lambda ((entry node)) unit
        (when (and (ci-ok s) (or (not (found (dl-load best)))
                  (cn-real-test s ">" (at entry 2) (at (dl-load best) 2)))
                   (cf-type s v (at entry 0)))
          (dl-store best entry) (progn0)))))
    (let ((generic (dl-load best)) (specific (pp-dispatch-cons-entry v table)))
      (if (and (found specific) (/= (tag specific) "deleted") (or (not (found generic))
                (cn-real-test s ">" (at specific 2) (at generic 2)))) specific generic))))
 ; Initial special CAR entries from SBCL !PPRINT-COLD-INIT.
(defun pp-initial-special-name ((v node)) str
  (if (not (ci-pair v)) ""
    (let ((name (ci-key (ci-car v))))
      (cond ((ci-has " locally progn step time with-standard-io-syntax " name) "pprint-linear")
            ((= name "if") "lispect-sb::pprint-if")
            ((= name "progv") "lispect-sb::pprint-progv")
            ((ci-has " multiple-value-bind prog2 " name) "lispect-sb::pprint-prog2")
            ((ci-has " block catch return-from throw eval-when multiple-value-call multiple-value-prog1 unwind-protect defconstant defparameter defstruct defvar multiple-value-setq prog1 pprint-logical-block print-unreadable-object unless when with-compilation-unit with-simple-restart with-hash-table-iterator with-package-iterator with-input-from-string with-output-to-string with-open-file with-open-stream " name)
             "lispect-sb::pprint-block")
            (else "")))))
(defun pp-dispatch-lookup ((s node) (v node) (table node)) node
  (let ((entry (pp-dispatch-find s v table)) (special (if (pp-dispatch-deleted? v table) "" (pp-initial-special-name v))))
    (cond ((found entry) (cf-dual (at entry 1) true))
          ((/= special "") (cf-dual (sx-builtin-function s special) true))
          ((and (not (pp-dispatch-deleted? v table)) (ci-pair v) (ci-has " quote function " (ci-key (ci-car v))))
           (cf-dual (sx-builtin-function s "lispect-sb::pprint-quote") true))
          ((and (ci-pair v) (dl-kind (ci-car v) "symbolp")
                (dl-truth (cf-call s (missing) "fboundp" (one "args" (ci-car v)))))
           (cf-dual (sx-builtin-function s "lispect-sb::pprint-fun-call") true))
          ((ci-pair v) (cf-dual (sx-builtin-function s "pprint-fill") true))
          (else (cf-dual (sx-builtin-function s "lispect-sb::pprint-ugly") false)))))
 ; PRINT.LISP PPRINT: bind pretty and escape, output newline, select
; a dispatch printer, and return no values. OUTPUT-OBJECT recursively
; selects a printer for each logical list member while preserving the
; caller's dynamic pretty/escape settings.
(defun ct-pretty-object-once ((s node) (env node) (stream node) (obj node) (fn node)) node
  (let ((marker (ci-circle-check s obj true "ordinary")))
    (cond ((= marker "T") (ci-nil))
          ((and (integer? marker) (< (integer marker) 0))
           (ct-emit s stream (ci-circle-label marker)) (ci-nil))
          (else (when (integer? marker) (ct-emit s stream (ci-circle-label marker)))
                (ce-call s env fn (two "args" stream obj))))))
(defun ct-pretty-object-root ((s node) (env node) (stream node) (obj node) (fn node)) node
  (let* ((saved (at s 4)) (state (ci-circle-new s))
         (discard (one "output-stream" (node ""))))
    (set-at! s 4 (ci-env saved "%printer-circle-state" state))
    (ct-pretty-object-once s env discard obj fn)
    (set-tag! state "emit") (move (at state 1) 0)
    (let ((out (if (ci-ok s) (ct-pretty-object-once s env stream obj fn) (ci-nil))))
      (set-at! s 4 saved) out)))
(defun ct-pretty-object ((s node) (env node) (stream node) (obj node)) node
  (if (dl-truth (ci-var s "*print-pretty*"))
    (let* ((table (ci-var s "*print-pprint-dispatch*")) (choice (pp-dispatch-lookup s obj table))
           (fn (dl-primary choice)))
      (cond ((not (dl-truth (at choice 1))) (ce-call s env fn (two "args" stream obj)))
            ((or (not (ci-circle-on? s)) (not (ci-circle-eligible? obj)))
             (ce-call s env fn (two "args" stream obj)))
            ((found (ci-circle-context s)) (ct-pretty-object-once s env stream obj fn))
            ((ci-circle-compound? obj) (ct-pretty-object-root s env stream obj fn))
            (else (ce-call s env fn (two "args" stream obj)))))
    (ct-pretty-dispatch-call s env "lispect-sb::pprint-ugly" (two "args" stream obj))))
 ; SBCL src/code/print.lisp PRINC and PRIN1 share WRITE's dispatch.
; PRINC suppresses readable syntax even in WITH-STANDARD-IO-SYNTAX.
(defun ct-print-call ((s node) (env node) (op str) (args node)) node
  (let ((text (ci-has " prin1-to-string princ-to-string " op)))
    (if (not (sp-arity s args op 1 (if text 1 2))) (ci-nil)
      (let* ((saved (at s 4)) (value (at args 0))
             (stream (if text (one "output-stream" (node "")) (ci-arg args 1)))
             (plain (ci-has " princ princ-to-string " op)))
        (set-at! s 4 (ci-env saved "*print-escape*" (dl-bool (not plain))))
        (when plain (set-at! s 4 (ci-env (at s 4) "*print-readably*" (ci-nil))))
        (when (= op "print") (ct-emit s stream "\n"))
        (when (ci-ok s) (ct-pretty-object s env stream value) (progn0))
        (when (and (ci-ok s) (= op "print")) (ct-emit s stream " "))
        (set-at! s 4 saved)
        (if text (dl-text (join (at stream 0) "")) value)))))
(defun ct-pprint-call ((s node) (env node) (args node)) node
  (if (not (sp-arity s args "pprint" 1 2)) (ci-nil)
    (let* ((stream (ci-arg args 1)) (saved (at s 4)))
      (set-at! s 4 (ci-env (ci-env saved "*print-pretty*" (ci-yes)) "*print-escape*" (ci-yes)))
      (ct-emit s stream "\n")
      (when (ci-ok s) (ct-pretty-object s env stream (ci-arg args 0)) (progn0))
      (set-at! s 4 saved) (node "values"))))
(defun ct-pprint-quote ((s node) (env node) (args node)) node
  (let ((stream (ci-arg args 0)) (obj (ci-arg args 1)))
    (if (and (ci-pair obj) (ci-pair (ci-cdr obj)) (ci-null (ci-cdr (ci-cdr obj))))
      (progn (ct-emit s stream (if (= (ci-key (ci-car obj)) "function") "#'" "'"))
             (ct-pretty-object s env stream (ci-first obj 1)))
      (ct-pretty-list-call s env "pprint-fill" args))))
(defun ct-pretty-dispatch-call ((s node) (env node) (op str) (args node)) node
  (let* ((copy (= op "copy-pprint-dispatch")) (set (= op "set-pprint-dispatch"))
         (slot (if copy 0 (if set 3 1)))
         (table (if (> (size args) slot) (ci-arg args slot) (ci-var s "*print-pprint-dispatch*"))))
    (cond ((= op "pprint") (ct-pprint-call s env args))
          ((= op "lispect-sb::pprint-output-object") (ct-pretty-object s env (ci-arg args 0) (ci-arg args 1)))
          ((= op "lispect-sb::pprint-quote") (ct-pprint-quote s env args))
          ((ci-has " lispect-sb::pprint-fun-call lispect-sb::pprint-if lispect-sb::pprint-block lispect-sb::pprint-progv lispect-sb::pprint-prog2 " op) (ct-pretty-list-call s env op args))
          ((= op "lispect-sb::pprint-ugly")
           (if (not (sp-arity s args op 2 2)) (ci-nil)
             (progn (ct-emit s (ci-arg args 0) (ci-print-value s (ci-arg args 1)
                      (or (dl-truth (ci-var s "*print-escape*")) (dl-truth (ci-var s "*print-readably*"))) 0))
               (ci-nil))))
          ((not (sp-arity s args op (if copy 0 (if set 2 1)) (if copy 1 (if set 4 2)))) (ci-nil))
          ((not (or (= (tag table) "pprint-dispatch-table") (and (not set) (ci-null table))))
           (ci-wrong s op table "pprint-dispatch-table"))
          (copy (pp-dispatch-copy table))
          (set
           (let ((fn (ci-arg args 1)) (priority (if (> (size args) 2) (ci-arg args 2) (iv-num 0))))
             (cond ((not (cf-function-designator? s fn)) (ci-wrong s op fn "function-designator"))
                   ((not (dl-real? priority)) (ci-wrong s op priority "real"))
                   (else (pp-dispatch-set s table (ci-arg args 0) fn priority)))))
          (else (pp-dispatch-lookup s (ci-arg args 0) table)))))

; PRINT.LISP WRITE / WRITE-TO-STRING share dynamic keyword bindings,
; with leftmost duplicate keywords and restoration on transfer.
(defun ct-write-controls () str
  "escape radix base circle pretty level length case array gensym readably right-margin miser-width lines pprint-dispatch")
(defun ct-write-printer ((s node) (env node) (op str) (args node)) node
  (let* ((text (= op "write-to-string")) (keys (ct-write-controls))
         (allowed (if text keys (cat keys " stream"))))
    (if (not (sp-valid s args op 1 -1 allowed)) (ci-nil)
      (let* ((saved (at s 4)) (obj (ci-arg args 0))
             (stream (if text (one "output-stream" (node "")) (ci-opt args 1 "stream" (ci-nil)))))
        (each (read-all keys) (lambda ((key node)) unit
          (let ((name (cat3 "*print-" (tag key) "*")))
            (set-at! s 4 (ci-env (at s 4) name (ci-opt args 1 (tag key) (ci-var s name))))) (progn0)))
        (let ((case-mode (ci-var s "*print-case*")) (base (ci-var s "*print-base*"))
              (table (ci-var s "*print-pprint-dispatch*")))
          (cond ((not (and (ci-keyword? case-mode) (ci-has " upcase downcase capitalize " (ci-name case-mode))))
                 (ci-wrong s op case-mode "print-case"))
                ((not (and (integer? (tag base)) (>= (dl-cmp base (iv-num 2)) 0)
                           (<= (dl-cmp base (iv-num 36)) 0))) (ci-wrong s op base "print-base"))
                ((not (= (tag table) "pprint-dispatch-table")) (ci-wrong s op table "pprint-dispatch-table"))
                (else (ct-pretty-object s env stream obj))))
        (set-at! s 4 saved)
        (if text (dl-text (join (at stream 0) "")) obj)))))
