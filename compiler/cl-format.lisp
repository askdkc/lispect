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
                   (push! out (one "literal" (node (if at-sign "\n" "")))))
                  (else (push! out d))))))))))
    out))
(defun ct-take ((s node) (args node) (p node)) node
  (if (< (pos p) (size args)) (let ((v (at args (pos p)))) (move p (+ (pos p) 1)) v)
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
          ((= (pos n) 1) (and (dl-numeric? a) (cn-number-equal a (iv-num 0))))
          ((= (pos n) 2) (ci-eql a b))
          ((= (pos n) 3) (and (dl-real? a) (dl-real? b) (dl-real? c)
                               (cn-real-test s "<=" a b) (cn-real-test s "<=" b c)))
          (else (progn (ci-error s "error" "too many format escape parameters") false)))))
; Keep a beginning-of-line flag from the most recent nonempty text chunk.
(defun ct-line-update ((line node) (pieces node) (start i64)) unit
  (fold (i start (size pieces)) (k 0)
    (let ((text (get pieces i)))
      (when (> (bytes text) 0)
        (set-tag! line (if (= (byte-at text (- (bytes text) 1)) 10) "t" "nil"))) 0))
  (progn0))
(defun ct-output-line ((s node) (stream node)) node
  (let* ((dest (cond ((ci-null stream) (ci-var s "*standard-output*"))
                     ((= (tag stream) "t") (ci-var s "*terminal-io*")) (else stream)))
         (line (dl-bool (= (tag dest) "output-stream"))))
    (when (= (tag dest) "output-stream") (ct-line-update line (at dest 0) 0)) line))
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
(defun ct-conditional ((s node) (out node) (d node) (args node) (p node) (line node) (param node)) unit
  (let* ((colon (dl-truth (at d 0))) (at-sign (dl-truth (at d 1)))
         (count (- (size d) 3))
         (v (if (or colon at-sign (ci-null param) (= (tag param) "")) (ct-take s args p) param))
         (index (cond (at-sign (if (ci-null v) -1 (progn (move p (- (pos p) 1)) 0)))
                      (colon (if (ci-null v) 0 1))
                      (else (ct-clause-index s v count))))
         (choice (cond ((and (>= index 0) (< index count)) (+ 3 index))
                       ((and (> (size d) 4) (= (get d (- (size d) 2)) ";:")) (- (size d) 1))
                       (else -1))))
    (when (>= choice 0) (ct-run s out (at d choice) args p line))))
; A missing iteration limit means consume the argument sequence, not one pass.
(defun ct-iteration-limit ((s node) (param node)) i64
  (if (or (ci-null param) (= (tag param) "")) -1
    (let ((n (ct-clause-index s param 2147483647)))
      (if (< n 0) (progn (ci-error s "error" "format iteration count") 0) n))))
(defun ct-iteration-code ((s node) (d node) (args node) (p node)) node
  (let ((body (at d 3)))
    (if (> (size body) 0) body
      (let ((control (ct-take s args p)))
        (cond ((= (tag control) "formatter") (at control 0))
              ((= (tag control) "text") (ct-parse s (cp-text control) (iv-num 0) 0))
              (else (ci-type-error s "format iteration control")))))))
(defun ct-iterate ((s node) (out node) (d node) (args node) (p node) (line node) (param node)) unit
  (let* ((limit (ct-iteration-limit s param)) (code (ct-iteration-code s d args p))
         (colon (dl-truth (at d 0))) (at-sign (dl-truth (at d 1)))
         (force-once (= (tag (at d 3)) "}:"))
         (vs (if at-sign args (ci-pack s (ct-take s args p))))
         (idx (if at-sign p (iv-num 0))) (count (iv-num 0)) (escaped (node "")))
    (while (and (ci-ok s) (not (found escaped)) (or (< limit 0) (< (pos count) limit))
                (or (< (pos idx) (size vs)) (and force-once (= (pos count) 0))) (ci-budget s))
      (let ((before (pos idx)))
        (if colon
          (ct-run s out code (if (< (pos idx) (size vs)) (ci-pack s (ct-take s vs idx)) (node "args")) (iv-num 0) line)
          (set-tag! escaped (tag (ct-run-stop s out code vs idx line))))
        (move count (+ 1 (pos count)))
        (when (and (not (found escaped)) (< limit 0) (= before (pos idx)) (< (pos idx) (size vs)))
          (ci-error s "error" "non-consuming format iteration") (progn0))))))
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
(defun ct-radix-text ((s node) (value node) (params node) (radix i64) (colon bool) (at-sign bool)) str
  (let* ((width (ct-integer-parameter s (ci-arg params 0) 0 0))
         (pad (ct-char-parameter s (ci-arg params 1) " "))
         (separator (ct-char-parameter s (ci-arg params 2) ","))
         (interval (ct-integer-parameter s (ci-arg params 3) 3 1)))
    (when (> (size params) 4) (ci-error s "error" "too many format integer parameters"))
    (cond ((or (< radix 2) (> radix 36)) (ci-type-error s "format radix") "")
          ((not (dl-number? value)) (ci-print-value s value false 0))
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
(defun ct-print ((s node) (out node) (d node) (args node) (p node) (stop node) (line node)) unit
  (let* ((c (tag d)) (colon (and (> (size d) 1) (dl-truth (at d 0))))
         (at-sign (and (> (size d) 1) (dl-truth (at d 1))))
         (param (if (> (size d) 2) (at d 2) (missing)))
         (field (ci-has " a s d b o x r " c))
         (num (if (or (= c "^") field) (missing) (ct-number-parameter s param args p)))
         (n (if (and (/= c "[") (/= c "{") (integer? (tag num))) (dt-min 10000 (dt-max 0 (pos num))) (if (and (= c "*") at-sign) 0 1))))
    (cond
      ((= c "literal") (push! out (at d 0)))
      ((= c "|")
       (fold (i 0 n) (k 0) (put out (get (at s 19) 12)) 0) (progn0))
      ((= c "&")
       (fold (i 0 (dt-max 0 (- n (if (dl-truth line) 1 0)))) (k 0) (put out "\n") 0) (progn0))
      ((or (= c "%") (= c "~") (= c "t") (= c "_"))
       (fold (i 0 n) (k 0) (put out (cond ((= c "~") "~") ((or (= c "t") (= c "_")) " ") (else "\n"))) 0) (progn0))
      ((= c "*") (move p (dt-max 0 (cond (at-sign n) (colon (- (pos p) n)) (else (+ n (pos p)))))))
      ((= c "^") (when (ct-escape-test s (ct-escape-parameters s param args p) args p) (set-tag! stop "yes")))
      ((= c "p")
       (let ((v (if (and colon (> (pos p) 0)) (at args (- (pos p) 1)) (ct-take s args p))))
         (put out (if (= (tag v) "1") (if at-sign "y" "") (if at-sign "ies" "s")))))
      ((= c "c") (put out (ct-character s (ct-take s args p) colon at-sign)))
      (field
       (let ((params (ct-escape-parameters s param args p)))
         (put out (ct-format-field s c (ct-take s args p) params colon at-sign))))
      ((= c "w") (put out (ci-print-value s (ct-take s args p) true 0)))
      ((= c "?")
       (let* ((control (ct-take s args p)) (values (if at-sign args (ci-pack s (ct-take s args p))))
              (cursor (if at-sign p (iv-num 0))))
         (cond ((/= (tag control) "text") (ci-type-error s "format control") (progn0))
               ((not (ci-eval-depth-allowed? s)) (ci-unsupported s "format depth") (progn0))
               (else
                (move (at s 11) (+ 1 (pos (at s 11))))
                (ct-run s out (ct-parse s (get control 0) (iv-num 0) 0) values cursor line)
                (move (at s 11) (- (pos (at s 11)) 1))))))
      ((= c "[") (ct-conditional s out d args p line num))
      ((= c "{") (ct-iterate s out d args p line num))
      ((= c "<") (ct-run s out (at d (- (size d) 1)) args p line))
      ((= c "(")
       (let ((sub (node "")))
         (ct-run s sub (at d 3) args p line)
         (put out (if (and colon at-sign) (dialect-upper (join sub "")) (lower (join sub ""))))))
      (else (ci-unsupported s (cat "format ~" c)) (progn0)))))
(defun ct-run-stop ((s node) (out node) (code node) (args node) (idx node) (line node)) node
  (let ((stop (node "")))
    (each code (lambda ((d node)) unit
      (when (and (not (found stop)) (ci-ok s))
        (let ((start (size out)))
          (ct-print s out d args idx stop line)
          (ct-line-update line out start))))) stop))
(defun ct-run ((s node) (out node) (code node) (args node) (idx node) (line node)) unit
  (ct-run-stop s out code args idx line) (progn0))
(defun cf-format ((s node) (stream node) (fmt node) (args node)) node
  (let* ((text (cp-text fmt)) (out (node "")) (cache (at s 24))
         (old (ci-get cache text))
         (code (if (found old) old (ct-parse s text (iv-num 0) 0))))
    (when (and (ci-ok s) (not (found old)) (> (bytes text) 0)) (ci-put cache text code) (progn0))
    (ct-run s out code args (iv-num 0)
      (if (ci-null stream) (node "t") (ct-output-line s (if (= (tag stream) "t") (ci-nil) stream))))
    (let ((str (join out "")))
      (cond ((ci-null stream) (dl-text str))
            ((= (tag stream) "output-stream") (put (at stream 0) str) (ci-nil))
            ((= (tag stream) "stderr") (console "stderr" str) (ci-nil))
            (else (ct-emit s (if (= (tag stream) "t") (ci-nil) stream) str) (ci-nil))))))


(defun ct-emit ((s node) (stream node) (text str)) unit
  (let ((out (cond ((ci-null stream) (ci-var s "*standard-output*"))
                   ((= (tag stream) "t") (ci-var s "*terminal-io*")) (else stream))))
    (cond ((and (sf-file? out) (not (sf-open? out))) (ci-error s "stream-error" "closed stream") (progn0))
          ((= (tag out) "output-stream") (put (at out 0) text))
          ((= (tag out) "stderr") (console "stderr" text) (progn0))
          ((= (tag out) "stdout") (write text))
          (else (ci-type-error s "output stream") (progn0)))))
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
(defun ct-stream ((s node) (env node) (spec node) (body node) (output bool)) node
  (let* ((var (ci-car spec)) (saved (at s 4))
         (stream (if output (one "output-stream" (node ""))
                   (two "input-stream" (cf-text-view s (ce-one s env (ci-first spec 1))) (iv-num 0))))
         (v (ce-body s (ci-bind s env (ci-key var) stream) body)))
    (set-at! s 4 saved)
    (if output (dl-text (join (at stream 0) "")) v)))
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
(defun ct-io ((s node) (op str) (args node) (x node) (y node)) node
  (let* ((peek (= op "peek-char")) (stream (if peek y x))
         (eof (ci-arg args (if peek 2 1))) (fallback (ci-arg args (if peek 3 2))))
    (cond
      ((= op "get-output-stream-string")
       (if (= (tag x) "output-stream")
         (let ((v (dl-text (join (at x 0) "")))) (set-at! x 0 (node "")) v) (ci-type-error s op)))
      ((or (= op "write-string") (= op "write-line") (= op "write-char"))
       (if (or (= (tag x) "text") (= (tag x) "char"))
         (progn (ct-emit s y (get x 0)) (when (= op "write-line") (ct-emit s y "\n")) x) (ci-type-error s op)))
      ((= op "write-to-string")
       (dl-text (ci-print-value s x (dl-truth (ci-opt args 1 "escape" (ci-yes))) 0)))
      ((= op "input-stream-p") (dl-bool (or (= (tag x) "input-stream") (= (tag x) "stdin"))))
      ((= op "output-stream-p") (dl-bool (or (= (tag x) "output-stream") (= (tag x) "stdout") (= (tag x) "stderr"))))
      (else
        (let ((in (if (ci-null stream) (ci-var s "*standard-input*") stream)))
          (if (or (and (sf-file? in) (not (sf-open? in))) (/= (tag in) "input-stream") (/= (get in 0) "text")) (ci-type-error s op)
            (let* ((idx (at in 1)) (text (cp-text (at in 0))) (n (bytes text))
                   (errorp (or (dl-truth eof) (<= (size args) (if peek 2 1)))))
              (when (= op "read") (cr-space s text idx))
              (when (and peek (dl-truth x))
                (while (and (< (pos idx) n) (if (= (tag x) "t") (<= (byte-at text (pos idx)) 32)
                                             (and (= (tag x) "char") (/= (peek (get x 0) 0) (byte-at text (pos idx))))))
                  (move idx (+ (pos idx) 1))))
              (cond
                ((= op "read-line") (ct-buffered-line s text idx errorp fallback))
                ((>= (pos idx) n) (if errorp (ci-error s "end-of-file" "string input") fallback))
                ((= op "read")
                 (cr-stream-object s text idx (dl-truth (ci-var s "*read-suppress*"))
                                   (dl-truth (ci-arg args 3))))
                (else (let* ((start (pos idx)) (last (iv-num (+ start 1))))
                        (while (and (< (pos last) n) (= (logand (byte-at text (pos last)) 192) 128))
                          (move last (+ 1 (pos last))))
                        (unless peek (move idx (pos last)))
                        (one "char" (node (slice text start (pos last))))))))))))))
; The stream is not a FORMAT argument. Keep the cursor relative to the
; control string arguments so absolute ~@* indices and # use the same base.
(defun ct-formatter-arguments ((args node)) node
  (fold (i 1 (size args)) (v (node "args")) (add v (at args i))))
(defun ct-formatter ((s node) (fn node) (args node)) node
  (if (= (size args) 0) (ci-bad s "missing formatter stream")
    (let ((out (node "")) (p (iv-num 0)) (values (ct-formatter-arguments args)))
      (ct-run s out (at fn 0) values p (ct-output-line s (at args 0)))
      (when (ci-ok s) (ct-emit s (at args 0) (join out "")))
      (dl-suffix values (dt-min (pos p) (size values))))))
