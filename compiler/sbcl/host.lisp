; Host operations needed to load SBCL's cold-build tools. All reader
; callbacks operate on Lispect input streams with a shared byte cursor.
; SBCL 2.6.11 src/code/reader.lisp COPY-READTABLE, SET-SYNTAX-FROM-CHAR,
; ASSIGN-CHAR-SYNTAX and COPY-CMT-ENTRY. See compiler/sbcl/COPYING and CREDITS.
; Syntax belongs to the table. Constituent traits belong to the character.
(defun sh-readtable ((base node) (mode node)) node
  (let ((chars (ci-table 31)) (dispatch (ci-table 31)))
    (when (= (tag base) "readtable")
      (fold (i 1 3) (n 0)
        (let ((dest (if (= i 1) chars dispatch)))
          (each (at base i) (lambda ((bucket node)) unit
            (each bucket (lambda ((b node)) unit (ci-put dest (tag b) (at b 0)) (progn0))))) 0)))
    (add (add (two "readtable" mode chars) dispatch)
         (if (and (= (tag base) "readtable") (> (size base) 3)) (at base 3) (ci-nil)))))
(defun sh-copy-readtable ((s node) (args node)) node
  (let ((from (if (= (size args) 0) (ci-var s "*readtable*") (at args 0))) (to (ci-arg args 1)))
    (cond ((> (size args) 2) (ci-bad s "copy-readtable"))
          ((not (or (ci-null from) (= (tag from) "readtable"))) (ci-type-error s "source readtable"))
          ((not (or (ci-null to) (= (tag to) "readtable"))) (ci-type-error s "destination readtable"))
          (else
           (let ((copy (sh-readtable from (if (ci-null from) (ci-keyword s "upcase") (at from 0)))))
             (if (ci-null to) copy
               (progn (fold (i 0 4) (n 0) (set-at! to i (at copy i)) 0) to)))))))
(defun sh-standard-syntax ((key str)) node
  (cond ((= key "\\") (node "single-escape"))
        ((= key "|") (node "multiple-escape"))
        ((and (= (bytes key) 1) (sh-int-space? (byte-at key 0))) (node "whitespace"))
        ((repl-contains "()'\";#,`" key)
         (two "reader-entry" (one "standard-reader" (node key)) (dl-bool (= key "#"))))
        (else (node "constituent"))))
(defun sh-syntax ((table node) (key str)) node
  (let ((v (if (ci-null table) (missing) (ci-get (at table 1) key))))
    (if (found v) v (sh-standard-syntax key))))
(defun sh-dispatch-syntax? ((entry node)) bool
  (and (= (tag entry) "reader-entry") (= (get entry 0) "standard-reader")
       (= (get (at entry 0) 0) "#")))
(defun sh-copy-dispatch ((to node) (dst str) (from node) (src str)) unit
  (let ((items (node "")))
    (unless (ci-null from)
      (each (at from 2) (lambda ((bucket node)) unit
        (each bucket (lambda ((entry node)) unit
          (when (and (begins (tag entry) src) (found (at entry 0)))
            (push! items (one (cat dst (slice (tag entry) (bytes src) (bytes (tag entry)))) (at entry 0)))))))))
    (each (at to 2) (lambda ((bucket node)) unit
      (each bucket (lambda ((entry node)) unit
        (when (begins (tag entry) dst) (set-at! entry 0 (missing)))))))
    (each items (lambda ((entry node)) unit (ci-put (at to 2) (tag entry) (at entry 0)) (progn0)))))
(defun sh-assign-syntax ((s node) (to node) (key str) (entry node)) node
  (set-at! s 32 (ci-yes))
  ; Changing just the handler of an existing terminating character
  ; need not slow down scanning every constituent in the XC sources.
  (unless (and (= (tag entry) "reader-entry") (/= (get entry 0) "standard-reader")
               (ci-null (at entry 1)) (repl-contains "()`,'" key))
    (set-at! to 3 (ci-yes)))
  (ci-put (at to 1) key entry)
  (ci-yes))
(defun sh-copy-syntax ((s node) (args node)) node
  (let* ((x (ci-arg args 0)) (y (ci-arg args 1))
         (to (if (> (size args) 2) (at args 2) (ci-var s "*readtable*"))) (from (ci-arg args 3)))
    (cond ((or (< (size args) 2) (> (size args) 4)) (ci-bad s "set-syntax-from-char"))
          ((or (/= (tag x) "char") (/= (tag y) "char") (/= (tag to) "readtable")
               (not (or (= (tag from) "readtable") (ci-null from)))) (ci-type-error s "set-syntax-from-char"))
          (else
           (let* ((dst (cp-code x)) (src (cp-code y)) (entry (sh-syntax from src)))
             (when (sh-dispatch-syntax? entry) (sh-copy-dispatch to dst from src))
             (sh-assign-syntax s to dst entry))))))
; MAKE-DISPATCH-MACRO-CHARACTER keeps a preexisting dispatch table.
; A new one has no implicit sharp subcharacters.
(defun sh-make-dispatch ((s node) (args node)) node
  (let ((char (ci-arg args 0)) (nonterm (ci-arg args 1))
        (table (if (> (size args) 2) (at args 2) (ci-var s "*readtable*"))))
    (cond ((or (< (size args) 1) (> (size args) 3)) (ci-bad s "make-dispatch-macro-character"))
          ((/= (tag char) "char") (ci-wrong s "make-dispatch-macro-character" char "character"))
          ((/= (tag table) "readtable") (ci-wrong s "make-dispatch-macro-character" table "readtable"))
          (else
           (let* ((key (cp-code char)) (old (sh-syntax table key))
                  (fn (if (sh-dispatch-syntax? old) (at old 0)
                        (progn (sh-copy-dispatch table key (ci-nil) "")
                               (two "standard-reader" (node "#") (node "empty"))))))
             (sh-assign-syntax s table key (two "reader-entry" fn nonterm)))))))
(defun sh-reader ((s node) (op str) (args node)) node
  (cond ((= op "set-syntax-from-char") (sh-copy-syntax s args))
        ((= op "make-dispatch-macro-character") (sh-make-dispatch s args))
        (else (sh-macro-access s op args))))
(defun sh-macro-access ((s node) (op str) (args node)) node
  (let* ((dispatch (repl-contains op "dispatch")) (set (begins op "set-"))
         (x (ci-arg args 0)) (y (ci-arg args 1)) (table-index (if set 3 (if dispatch 2 1)))
         (table (if (> (size args) table-index) (ci-arg args table-index) (ci-var s "*readtable*"))))
    (cond ((or (< (size args) (if set (if dispatch 3 2) (if dispatch 2 1))) (> (size args) (+ 1 table-index)))
           (ci-bad s op))
          ((/= (tag x) "char") (ci-wrong s op x "character"))
          ((and dispatch (/= (tag y) "char")) (ci-wrong s op y "character"))
          ((and (or set (not (ci-null table))) (/= (tag table) "readtable")) (ci-wrong s op table "readtable"))
          ((and set (not dispatch))
           (sh-assign-syntax s table (cp-code x) (two "reader-entry" y (ci-arg args 2))))
          (else
           (let ((entry (sh-syntax table (cp-code x))))
             (cond
               ((not dispatch)
                (if (= (tag entry) "reader-entry") (two "values" (at entry 0) (at entry 1))
                  (two "values" (ci-nil) (ci-nil))))
               ((not (sh-dispatch-syntax? entry)) (ci-error s "error" "not a dispatch character"))
               ((and set (>= (byte-at (cp-code y) 0) 48) (<= (byte-at (cp-code y) 0) 57))
                (ci-error s "error" "dispatch subcharacter must not be a digit"))
               (else
                (let* ((key (cat (cp-code x) (lower (cp-code y))))
                       (v (if (ci-null table) (missing) (ci-get (at table 2) key))))
                  (cond (set (set-at! s 32 (ci-yes)) (ci-put (at table 2) key (at args 2)) (ci-yes))
                        ((found v) v)
                        ((and (= (size (at entry 0)) 1) (= (cp-code y) "|"))
                         (one "standard-reader" (node "#|")))
                        (else (ci-nil)))))))))))
(defun cp-code ((char node)) str (if (= (tag char) "char") (get char 0) ""))
(defun sh-lookup-reader ((s node) (key str) (dispatch bool)) node
  (let* ((table (ci-var s "*readtable*")) (index (if dispatch 2 1)))
    (if (and (= (tag table) "readtable") (> (size table) index)) (ci-get (at table index) key) (missing))))
(defun sh-invoke-reader ((s node) (src str) (p node) (f node) (key str) (prefix str)) node
  (let* ((in (two "input-stream" (dl-text src) p)) (args (two "args" in (one "char" (node key))))
         (dispatch (/= (tag f) "reader-entry")))
    (when dispatch (push! args (if (> (bytes prefix) 0) (sx-integer (cr-int prefix)) (ci-nil))))
    (let ((v (ce-call s (missing) (if dispatch f (at f 0)) args)))
      (if (and (= (tag v) "values") (= (size v) 0)) (missing) (dl-primary v)))))
(defun sh-standard-reader ((s node) (fn node) (args node)) node
  (let* ((stream (ci-arg args 0)) (k (get fn 0)))
    (cond
      ((/= (tag stream) "input-stream") (ci-type-error s "reader callback"))
      ((and (= k "#|") (= (size args) 3))
       (cr-block-comment s (cp-text (at stream 0)) (at stream 1)) (node "values"))
      ((/= (size args) 2) (ci-type-error s "reader callback"))
      ((= k "\"") (dl-text (cr-token s (cp-text (at stream 0)) (at stream 1) true)))
      ((= k "(") (cr-list s (cp-text (at stream 0)) (at stream 1) 1 false false))
      ((= k ";")
       (let ((p (at stream 1))) (move p (scan (cp-text (at stream 0)) (pos p) true)) (node "values")))
      ((= k "#")
       (let ((v (cr-dispatch-key s (cp-text (at stream 0)) (at stream 1) 1 (dl-truth (ci-var s "*read-suppress*")) (cp-code (at args 1)))))
         (if (found v) v (node "values"))))
      ((or (= k "'") (= k ",") (= k "`"))
       (cr-read-prefix s (cp-text (at stream 0)) (at stream 1) 1
                       (dl-truth (ci-var s "*read-suppress*")) (byte-at k 0)))
      ((= k ")") (ci-error s "reader-error" "unmatched closing parenthesis"))
      (else (ci-unsupported s (cat "standard reader callback " k))))))
 ; PARSE-INTEGER accepts active character vectors and returns character,
 ; not UTF-8 byte, positions. ASCII input uses the same byte scanner.
(defun sh-int-space? ((c i64)) bool
  (or (= c 9) (= c 10) (= c 12) (= c 13) (= c 32)))
(defun sh-int-byte-index ((text str) (index i64) (ascii bool)) i64
  (if ascii index
    (let ((p (iv-num 0)))
      (fold (i 0 index) (n 0) (ct-skip-character text p) 0) (pos p))))
(defun sh-int-char-index ((text str) (index i64) (ascii bool)) node
  (if ascii (iv-num index) (dl-length (dl-text (slice text 0 index)))))
(defun sh-int-digit? ((c i64) (base i64)) bool
  (or (and (>= c 48) (< c (dt-min 58 (+ 48 base))))
      (and (>= c 97) (< c (+ 87 base)))
      (and (>= c 65) (< c (+ 55 base)))))
(defun sh-int-scan ((s node) (text str) (lo i64) (hi i64) (base i64) (junk bool) (ascii bool)) node
  (let ((p (iv-num lo)))
    (while (and (< (pos p) hi) (sh-int-space? (peek text (pos p)))) (move p (+ 1 (pos p))))
    (let ((start (pos p)))
      (when (and (< start hi) (or (= (peek text start) 43) (= (peek text start) 45)))
        (move p (+ 1 start)))
      (let ((first (pos p)))
        (while (and (< (pos p) hi) (sh-int-digit? (peek text (pos p)) base))
          (move p (+ 1 (pos p))))
        (let ((stop (pos p)))
          (unless junk
            (while (and (< (pos p) hi) (sh-int-space? (peek text (pos p))))
              (move p (+ 1 (pos p)))))
          (cond ((and junk (= first stop)) (two "values" (ci-nil) (sh-int-char-index text stop ascii)))
                ((or (= first stop) (and (not junk) (< (pos p) hi))) (ci-error s "parse-error" "invalid integer"))
                (else (two "values" (cr-radix s (lower (slice text start stop)) base)
                                      (sh-int-char-index text (pos p) ascii)))))))))
(defun sh-parse-int ((s node) (args node)) node
  (if (not (sp-valid s args "parse-integer" 1 -1 "start end radix junk-allowed")) (ci-nil)
    (let ((x (cf-text-view s (ci-arg args 0))))
      (if (not (cf-string-object? x)) (ci-wrong s "parse-integer" x "string")
        (let* ((str (cf-string-text s x)) (text (cp-text str)) (opts (dx-tail args 1))
               (n (pos (dl-length str))) (ascii (= n (bytes text)))
               (lo (cq-limit s opts "start" 0 n)) (hi (cq-limit s opts "end" n n))
               (base (ci-opt opts 0 "radix" (iv-num 10)))
               (junk (dl-truth (ci-opt opts 0 "junk-allowed" (ci-nil)))))
          (cond ((not (ci-ok s)) (ci-nil))
                ((not (and (integer? (tag base)) (>= (pos base) 2) (<= (pos base) 36)))
                 (ci-wrong s "parse-integer radix" base "integer"))
                ((> lo hi) (ci-type-error s "parse-integer bounds"))
                (else (sh-int-scan s text (sh-int-byte-index text lo ascii)
                         (sh-int-byte-index text hi ascii) (pos base) junk ascii))))))))

(defun sh-packages ((s node) (only node)) node
  (let ((names (node "args")))
    (each (at s 3) (lambda ((bucket node)) unit
      (each bucket (lambda ((b node)) unit
        (let ((p (at b 0)))
          (when (found p)
            (if (ci-null only)
              (when (= (get p 0) (tag b)) (push! names p))
              (when (and (same-node? p only) (/= (tag b) (get p 0)))
                (push! names (dl-text (dialect-upper (tag b))))))))))))
    (dl-suffix names 0)))
(defun sh-symbols ((pkg node) (external bool) (out node)) unit
  (each (at pkg 1) (lambda ((bucket node)) unit
    (each bucket (lambda ((b node)) unit
      (when (and (found (at b 0)) (if external (begins (tag b) ".")
                     (or (begins (tag b) "=") (begins (tag b) "exact:"))))
        (push! out (at b 0))))))))
 ; Enumerate visible symbols by access status, not by their home package.
(defun sh-iterator-status ((pkg node) (sym node)) str
  (let* ((raw (cs-spelling sym)) (table (at pkg 1))
         (own (ci-get table (cs-present-key raw))))
    (cond ((found (cs-external pkg raw)) "external")
          ((found own) "internal")
          (else "inherited"))))
(defun sh-iterator-row ((s node) (pkg node) (sym node) (types node) (rows node) (seen node)) unit
  (let* ((raw (cs-spelling sym)) (status (sh-iterator-status pkg sym)))
    (when (and (not (found (ci-get seen raw))) (ci-eql (cs-intern pkg raw false) sym)
               (co-member types (ci-keyword s status)))
      (ci-put seen raw (ci-yes))
      (push! rows (add (add (two "values" (ci-yes) sym) (ci-keyword s status)) pkg)) (progn0))))
(defun sh-iterator-package ((s node) (pkg node) (types node) (rows node)) unit
  (let ((own (node "args")) (seen (ci-table 127)))
    (sh-symbols pkg false own)
    (each own (lambda ((sym node)) unit (sh-iterator-row s pkg sym types rows seen)))
    (when (co-member types (ci-keyword s "inherited"))
      (each (at pkg 2) (lambda ((used node)) unit
        (let ((external (node "args")))
          (sh-symbols used true external)
          (each external (lambda ((sym node)) unit (sh-iterator-row s pkg sym types rows seen)))))))))
(defun sh-iterator-types? ((types node)) bool
  (and (> (size types) 0)
       (fold (i 0 (size types)) (valid true)
         (and valid (ci-has " internal external inherited " (ci-kw (at types i)))))))
(defun sh-iterator-rows ((s node) (designators node) (types node)) node
  (let ((rows (node "args")))
    (each (if (or (ci-pair designators) (ci-null designators)) (ci-pack s designators) (one "args" designators))
      (lambda ((designator node)) unit
        (let ((pkg (cf-package-designator s designator)))
          (cond ((not (ci-ok s)) (progn0))
                ((not (found pkg)) (cs-missing-package s designator) (progn0))
                (else (sh-iterator-package s pkg types rows)))))) rows))
(defun sh-iterator-next ((s node) (iterator node)) node
  (let ((rows (at iterator 0)) (index (at iterator 1)))
    (if (>= (pos index) (size rows)) (ci-nil)
      (let ((v (at rows (pos index)))) (move index (+ 1 (pos index))) v))))
 ; A compiled iterator expansion can be reused on the next invocation.
; Only its lexical key is constant. Each invocation binds a fresh cursor.
(defun sh-iterator-key ((name node)) str (cat "%iterator:" (ci-key name)))
(defun sh-iterator-scope ((env node) (name node) (iterator node)) node
  (ci-env (ci-env env (sh-iterator-key name) iterator) (cat "m:" (ci-key name)) iterator))
(defun sh-with-package-iterator ((s node) (env node) (spec node) (body node)) node
  (let* ((name (ci-car spec)) (types (ci-cdr (ci-cdr spec))) (type-vector (ci-pack s types)))
    (if (not (and (= (tag name) "sym") (ci-pair (ci-cdr spec)) (sh-iterator-types? type-vector)))
      (ci-bad s "with-package-iterator")
      (let* ((designators (ce-one s env (ci-first spec 1)))
             (rows (if (ci-ok s) (sh-iterator-rows s designators types) (node "args")))
             (iterator (two "package-iterator" rows (iv-num 0)))
             (scope (sh-iterator-scope env name iterator)))
        (if (ci-ok s) (ce-body s scope body) (ci-nil))))))
(defun sh-hash-iterator-entries ((s node) (table node)) node
  (let ((entries (node "args")))
    (each (at table 0) (lambda ((bucket node)) unit
      (each bucket (lambda ((entry node)) unit
        (when (and (ci-ok s) (found (at entry 0)) (ci-budget s))
          (push! entries entry))))))
    entries))
(defun sh-hash-iterator-next ((s node) (iterator node)) node
  (let ((entries (at iterator 0)) (index (at iterator 1)) (answer (dl-box (missing))))
    (while (and (ci-ok s) (< (pos index) (size entries)) (not (found (at answer 0))))
      (let ((entry (at entries (pos index))))
        (move index (+ 1 (pos index)))
        (when (found (at entry 0))
          (dl-store answer (add (two "values" (dl-bool true) (at entry 1)) (at entry 0))) (progn0))))
    (if (found (at answer 0)) (at answer 0) (ci-nil))))
(defun sh-with-hash-table-iterator ((s node) (env node) (spec node) (body node)) node
  (let ((name (ci-car spec)))
    (if (not (and (= (tag name) "sym") (ci-pair (ci-cdr spec)) (ci-null (ci-cdr (ci-cdr spec)))))
      (ci-bad s "with-hash-table-iterator")
      (let ((table (ce-one s env (ci-first spec 1))))
        (cond ((not (ci-ok s)) (ci-nil))
              ((/= (tag table) "hash") (ci-wrong s "with-hash-table-iterator" table "hash-table"))
              (else (let* ((entries (sh-hash-iterator-entries s table))
                           (iterator (two "hash-iterator" entries (iv-num 0)))
                           (scope (sh-iterator-scope env name iterator)))
                      (if (ci-ok s) (ce-body s scope body) (ci-nil)))))))))
(defun sh-do-symbols ((s node) (env node) (op str) (spec node) (body node)) node
  (let* ((all (= op "do-all-symbols"))
         (designator (cond (all (ci-nil)) ((ci-null (ci-cdr spec)) (ci-var s "*package*"))
                           (else (ce-one s env (ci-first spec 1)))))
         (pkg (if all (ci-nil) (cf-package-designator s designator)))
         (v (node "args")) (ret (ci-first spec (if all 1 2))))
    (cond
      (all
       (each (ci-pack s (sh-packages s (ci-nil))) (lambda ((p node)) unit (sh-symbols p false v))))
      ((not (ci-ok s)) (progn0))
      ((not (found pkg)) (cs-missing-package s designator) (progn0))
      (else
       (sh-symbols pkg (= op "do-external-symbols") v)
       (when (= op "do-symbols")
         (each (at pkg 2) (lambda ((p node)) unit
           (let ((inherited (node "args")))
             (sh-symbols p true inherited)
             (each inherited (lambda ((sym node)) unit
               (when (ci-eql (cs-intern pkg (cs-spelling sym) false) sym) (push! v sym))))))))))
    (let* ((scope (ce-block-scope env (ci-nil)))
           (ir (sn-iteration s scope (dl-pair (ci-car spec) (ci-two (ci-nil) ret))
                             (sh-iteration-body s body) "dolist" 0)))
      (if (ci-ok s)
        (ce-end-block s (at scope 0) (sn-iterate s scope (at ir 0) (dl-suffix v 0)))
        (ci-nil)))))
; Resolve initial forward GO chains once, before entering the symbol loop.
; If there is a backward edge or any other executable form, keep TAGBODY
; intact to preserve local and nonlocal transfers.
(defun sh-iteration-body ((s node) (body node)) node
  (let* ((forms (ci-pack s body)) (n (size forms)) (next (iv-num 0))
         (label (fold (i 0 n) (yes false) (or yes (not (ci-pair (at forms i)))))))
    (if (not label) body
      (progn
        (while (and (>= (pos next) 0) (< (pos next) n))
          (let* ((i (pos next)) (x (at forms i)))
            (cond ((not (ci-pair x)) (move next (+ 1 i)))
                  ((and (= (ci-key (ci-car x)) "go") (ci-pair (ci-cdr x)) (ci-null (ci-cdr (ci-cdr x))))
                   (move next (fold (j (+ 1 i) n) (target -1)
                     (if (ci-eql (at forms j) (ci-first x 1)) (+ 1 j) target))))
                  (else (move next -1)))))
        (if (= (pos next) n) (ci-nil) (ci-one (dl-pair (cr-atom s "tagbody") body)))))))
(defun sh-bit-vector? ((v node)) bool
  (or (= (tag v) "bits") (and (= (tag v) "fill-vector") (= (get v 3) "bit")) (and (ca-vector-view? v) (= (cq-element v) "bit"))))

; Cache each load-time-value by the identity of its occurrence, not by its
; printed form. An evaluation that signalled an error must not be cached.
(defun sh-once ((s node) (site node) (expr node)) node
  (let* ((cache (at s 30)) (hit (fold (i 0 (size cache)) (v (missing))
             (let ((row (at cache i))) (if (same-node? (at row 0) site) (at row 1) v)))))
    (if (found hit) hit
      (let ((v (ce-one s (missing) expr)))
        (when (ci-ok s) (push! cache (two "" site v))) v))))
; Strings with fill pointers keep the full array of characters separate
; from the prefix exposed to the sequence operations and printer.
; A fill-vector retains its entire element storage, including positions
; beyond the active sequence prefix. AREF uses storage, ELT uses the prefix.
(defun sh-vector ((s node) (data node) (fill node) (adjustable node) (kind str)) node
  (let ((n (if (= (tag fill) "t") (size data) (if (integer? (tag fill)) (pos fill) -1))))
    (if (or (< n 0) (> n (size data))) (ci-type-error s "vector fill pointer")
      (add (add (two "fill-vector" (iv-num n) data) adjustable) (node kind)))))
(defun sh-active ((v node)) node
  (fold (i 0 (pos (at v 0))) (data (node (if (= (get v 3) "bit") "bits" "vector")))
    (add data (at (at v 1) i))))
(defun sh-pointer? ((x node)) bool (or (sh-buffer? x) (= (tag x) "fill-vector")))
(defun sh-count ((v node)) node (if (sh-buffer? v) (dl-length v) (at v 0)))
(defun sh-buffer? ((x node)) bool (and (= (tag x) "text") (= (size x) 3)))
(defun sh-buffer ((s node) (items node) (fill node) (adjustable node)) node
  (let ((n (if (= (tag fill) "t") (size items) (if (integer? (tag fill)) (pos fill) -1))))
    (if (or (< n 0) (> n (size items))) (ci-type-error s "string fill pointer")
      (let ((chars (fold (i 0 n) (v (node "args")) (add v (at items i)))))
        (add (add (ca-text s chars) items) adjustable)))))
(defun sh-fill ((s node) (v node) (n node)) node
  (if (not (and (sh-pointer? v) (integer? (tag n)) (<= 0 (pos n)) (<= (pos n) (size (at v 1)))))
     (ci-type-error s "fill-pointer")
    (if (= (tag v) "fill-vector") (progn (set-at! v 0 n) n)
      (let ((text (ca-text s (fold (i 0 (pos n)) (vs (node "args")) (add vs (at (at v 1) i))))))
      (when (ci-ok s) (set-at! v 0 (at text 0))) n))))
(defun sh-sync-string ((v node) (items node)) unit
  (when (sh-buffer? v)
    (fold (i 0 (dt-min (size (at v 1)) (size items))) (k 0) (set-at! (at v 1) i (at items i)) 0) (progn0)))
(defun sh-put-char ((s node) (v node) (idx node) (char node)) node
  (if (and (integer? (tag idx)) (>= (pos idx) 0) (< (pos idx) (size (at v 1))) (= (tag char) "char"))
    (progn (set-at! (at v 1) (pos idx) char) (sh-fill s v (dl-length v)) char)
    (ci-type-error s "string element")))
(defun sh-vector-op ((s node) (op str) (x node) (y node)) node
  (let* ((push (begins op "vector-push")) (v (if push y x)))
    (cond ((= op "array-has-fill-pointer-p") (if (cf-array? x) (dl-bool (sh-pointer? x)) (ci-wrong s op x "array")))
          ((not (sh-pointer? v)) (ca-fill-pointer-type-error s op v))
          ((= op "fill-pointer") (sh-count x))
          (else
            (let* ((n (sh-count v)) (i (pos n)) (data (at v 1)))
              (cond
                ((= op "vector-pop")
                 (if (= i 0) (ci-error s "error" "pop from empty vector")
                   (progn (sh-fill s v (iv-num (- i 1))) (at data (- i 1)))))
                ((and (sh-buffer? v) (/= (tag x) "char")) (ci-type-error s op))
                ((and (= i (size data)) (= op "vector-push")) (ci-nil))
                ((and (= i (size data)) (ci-null (at v 2))) (ci-error s "error" "vector cannot grow"))
                (else
                 (if (= i (size data)) (push! data x) (set-at! data i x))
                 (set-at! v 0 (if (sh-buffer? v) (node (cat (get v 0) (get x 0))) (iv-num (+ 1 i)))) n)))))))


; A macro function accepts the whole form and the expansion environment.
; An ordinary DEFMACRO takes the destructured tail instead.
(defun sh-expand-compiled ((s node) (env node) (macro node) (args node) (form node)) node
  (let* ((saved (at s 23))
         (expanded (progn (set-at! s 23 env) (sx-run-whole s macro args form))))
    (set-at! s 23 saved) expanded))
(defun sh-compiler-macro-arguments ((s node) (form node)) node
  (ci-cdr (if (ci-eql (ci-car form) (ci-cl-symbol s "funcall")) (ci-cdr form) form)))
(defun sh-expand ((s node) (env node) (macro node) (form node)) node
  (cond ((or (= (tag macro) "package-iterator") (= (tag macro) "hash-iterator"))
         (if (ci-null (ci-cdr form))
           (let ((op (if (= (tag macro) "hash-iterator") "hash-iterator-next" "package-iterator-next")))
             (ci-two (ci-sym op (cat "%special:" op) "lispect")
                     (ci-sym "iterator" (sh-iterator-key (ci-car form)) "lispect")))
           (ci-bad s "iterator arguments")))
        ((= (tag macro) "macro-hook")
         (ce-call s env (at macro 0) (two "args" form (ce-expansion-environment env))))
        (else (sh-expand-compiled s env macro (ci-pack s (ci-cdr form)) form))))
(defun sh-standard-macro? ((op str)) bool
  (ci-has " do do* formatter in-package with-simple-restart lambda assert declaim defclass defgeneric defmethod defstruct define-condition define-compiler-macro deftype define-method-combination define-setf-expander defsetf destructuring-bind with-compilation-unit with-standard-io-syntax with-input-from-string with-output-to-string pprint-logical-block with-open-file restart-case restart-bind handler-case handler-bind ignore-errors time prog prog* defun defmacro defvar defparameter defconstant define-symbol-macro when unless and or cond check-type case ecase ccase typecase etypecase ctypecase return prog1 prog2 incf decf push pop pushnew setf psetf psetq remf rotatef shiftf with-package-iterator with-hash-table-iterator defpackage do-symbols do-external-symbols do-all-symbols dolist dotimes loop loop-finish multiple-value-bind multiple-value-list multiple-value-prog1 multiple-value-setq nth-value " op))
(defun sh-macro ((s node) (env node) (sym node)) node
  (let ((m (ce-function s env sym true)) (op (ci-key sym)))
    (cond ((= (tag m) "macro-hook") (at m 0))
          ((found m) (one "expander" m))
          ((sh-standard-macro? op)
           (one "expander" (node op)))
          (else (ci-nil)))))
(defun sh-apply-macro ((s node) (f node) (args node)) node
  (let* ((m (at f 0)) (form (ci-arg args 0)) (e (ci-arg args 1)) (key (tag m))
         (a (ci-first form 1)) (rest (ci-cdr (ci-cdr form))))
    (cond ((or (/= (size args) 2) (not (ci-pair form))) (ci-bad s "macro expander arguments"))
          ((and (= key "compiled") (> (size f) 1) (= (tag (at f 1)) "compiler-macro"))
           (sh-expand-compiled s (if (= (tag e) "environment") (at e 0) (missing)) m
                               (ci-pack s (sh-compiler-macro-arguments s form)) form))
          ((or (= key "compiled") (= key "package-iterator") (= key "hash-iterator")) (sh-expand s (if (= (tag e) "environment") (at e 0) (missing)) m form))
          ((= key "lambda") (ci-two (ci-cl-symbol s "function") form))
          ((or (= key "when") (= key "unless"))
           (let ((body (dl-pair (ci-cl-symbol s "progn") rest)))
             (dl-pair (ci-cl-symbol s "if") (dl-pair a (if (= key "when") (ci-one body) (ci-two (ci-nil) body))))))
          ((= key "return") (dl-pair (ci-cl-symbol s "return-from") (ci-two (ci-nil) a)))
          ((and (= key "loop-finish") (not (ci-null (ci-cdr form)))) (ci-bad s "LOOP-FINISH arguments"))
          ((= key "loop")
           (co-loop s (missing) (ci-cdr form) false)
           (if (ci-ok s) (dl-pair (ci-sym key "%special:loop" "lispect") (ci-cdr form)) (ci-nil)))
          (else (dl-pair (ci-sym key (cat "%special:" key) "lispect") (ci-cdr form))))))
