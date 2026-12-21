; Host operations needed to load SBCL's cold-build tools. All reader
; callbacks operate on Lispect input streams with a shared byte cursor.
(defun sh-readtable ((base node) (mode node)) node
  (let ((chars (ci-table 31)) (dispatch (ci-table 31)))
    (when (and (= (tag base) "readtable") (= (size base) 3))
      (fold (i 1 3) (n 0)
        (let ((dest (if (= i 1) chars dispatch)))
          (each (at base i) (lambda ((bucket node)) unit
            (each bucket (lambda ((b node)) unit (ci-put dest (tag b) (at b 0)) (progn0))))) 0)))
    (add (two "readtable" mode chars) dispatch)))
(defun sh-reader ((s node) (op str) (args node)) node
  (let* ((dispatch (repl-contains op "dispatch")) (set (begins op "set-"))
         (x (ci-arg args 0)) (y (ci-arg args 1)) (table-index (if set 3 (if dispatch 2 1)))
         (table (if (> (size args) table-index) (ci-arg args table-index) (ci-var s "*readtable*")))
         (key (if dispatch (cat (cp-code x) (lower (cp-code y))) (cp-code x))))
    (cond ((or (/= (tag x) "char") (and dispatch (/= (tag y) "char"))) (ci-type-error s op))
          ((or (< (size args) (if set (if dispatch 3 2) (if dispatch 2 1))) (> (size args) (+ 1 table-index)))
           (ci-bad s op))
          ((and dispatch (/= (cp-code x) "#")) (ci-error s "error" "not a dispatch character"))
          ((and (or set (not (ci-null table))) (/= (tag table) "readtable")) (ci-type-error s op))
          (else
            (let* ((index (if dispatch 2 1)) (v (if (ci-null table) (missing) (ci-get (at table index) key))))
              (cond
                (set (set-at! s 32 (ci-yes)) (ci-put (at table index) key
                       (if dispatch (at args 2) (two "reader-entry" y (ci-arg args 2)))) (ci-yes))
                (dispatch (if (found v) v (ci-nil)))
                ((found v) (two "values" (at v 0) (at v 1)))
                ((repl-contains "()'\";#," key) (two "values" (one "standard-reader" (node key)) (dl-bool (= key "#"))))
                (else (two "values" (ci-nil) (ci-nil)))))))))
(defun cp-code ((char node)) str (if (= (tag char) "char") (get char 0) ""))
(defun sh-lookup-reader ((s node) (key str) (dispatch bool)) node
  (let* ((table (ci-var s "*readtable*")) (index (if dispatch 2 1)))
    (if (and (= (tag table) "readtable") (> (size table) index)) (ci-get (at table index) key) (missing))))
(defun sh-invoke-reader ((s node) (src str) (p node) (f node) (key str) (prefix str)) node
  (let* ((in (two "input-stream" (dl-text src) p)) (args (two "args" in (one "char" (node key))))
         (dispatch (/= (tag f) "reader-entry")))
    (when dispatch (push! args (if (integer? prefix) (node prefix) (ci-nil))))
    (let ((v (ce-call s (missing) (if dispatch f (at f 0)) args)))
      (if (and (= (tag v) "values") (= (size v) 0)) (missing) (dl-primary v)))))
(defun sh-standard-reader ((s node) (fn node) (args node)) node
  (let* ((stream (ci-arg args 0)) (k (get fn 0)))
    (cond
      ((or (/= (tag stream) "input-stream") (/= (size args) 2)) (ci-type-error s "reader callback"))
      ((= k "\"") (dl-text (cr-token s (cp-text (at stream 0)) (at stream 1) true)))
      ((= k "(") (cr-list s (cp-text (at stream 0)) (at stream 1) 1 false false))
      ((= k ";")
       (let ((p (at stream 1))) (move p (scan (cp-text (at stream 0)) (pos p) true)) (node "values")))
      ((= k "#")
       (let ((v (cr-dispatch s (cp-text (at stream 0)) (at stream 1) 1 (dl-truth (ci-var s "*read-suppress*")))))
         (if (found v) v (node "values"))))
      ((= k "'") (ci-two (cr-atom s "quote") (cr-required s (cp-text (at stream 0)) (at stream 1) 1 false)))
      ((= k ")") (ci-error s "reader-error" "unmatched closing parenthesis"))
      (else (ci-unsupported s (cat "standard reader callback " k))))))
(defun sh-parse-int ((s node) (args node)) node
  (let* ((x (ci-arg args 0)) (text (cp-text x)) (opts (dx-tail args 1)) (n (bytes text))
         (lo (cq-limit s opts "start" 0 n)) (hi (cq-limit s opts "end" n n))
         (base (ci-opt opts 0 "radix" (iv-num 10))) (junk (dl-truth (ci-opt opts 0 "junk-allowed" (ci-nil))))
         (p (iv-num lo)))
    (if (not (and (= (tag x) "text") (integer? (tag base)) (>= (pos base) 2) (<= (pos base) 36) (<= lo hi)))
      (ci-type-error s "parse-integer")
      (progn
        (while (and (< (pos p) hi) (<= (peek text (pos p)) 32)) (move p (+ 1 (pos p))))
        (let ((start (pos p)))
          (when (or (= (peek text start) 43) (= (peek text start) 45)) (move p (+ 1 start)))
          (let ((first (pos p)) (a (lower text)))
            (while (and (< (pos p) hi)
                     (let ((c (peek a (pos p))))
                       (or (and (>= c 48) (< c (dt-min 58 (+ 48 (pos base)))))
                           (and (>= c 97) (< c (+ 87 (pos base)))))))
              (move p (+ 1 (pos p))))
            (let ((stop (pos p)))
              (unless junk (while (and (< (pos p) hi) (<= (peek text (pos p)) 32)) (move p (+ 1 (pos p)))))
              (cond ((and junk (= first stop)) (two "values" (ci-nil) (iv-num start)))
                    ((or (= stop first) (and (not junk) (< (pos p) hi))) (ci-error s "parse-error" "invalid integer"))
                    (else (two "values" (cr-radix s (slice a start stop) (pos base)) p))))))))))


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
(defun sh-do-symbols ((s node) (env node) (op str) (spec node) (body node)) node
  (let* ((all (= op "do-all-symbols"))
         (pkg (cond (all (ci-nil)) ((ci-null (ci-cdr spec)) (ci-var s "*package*"))
                    (else (ci-package s (ci-name (ce-one s env (ci-first spec 1)))))))
         (v (node "args")) (ret (ci-first spec (if all 1 2))))
    (cond
      (all
       (each (ci-pack s (sh-packages s (ci-nil))) (lambda ((p node)) unit (sh-symbols p false v))))
      ((not (found pkg)) (ci-error s "package-error" op) (progn0))
      (else
       (sh-symbols pkg (= op "do-external-symbols") v)
       (when (= op "do-symbols")
         (each (at pkg 2) (lambda ((p node)) unit
           (let ((inherited (node "args")))
             (sh-symbols p true inherited)
             (each inherited (lambda ((sym node)) unit
               (when (same-node? (ci-search pkg (ci-name sym)) sym) (push! v sym))))))))))
    (co-iterate s env (dl-pair (ci-car spec) (ci-two (ci-two (cr-atom s "quote") (dl-suffix v 0)) ret))
                (sh-iteration-body s body) false)))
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
  (or (= (tag v) "bits") (and (= (tag v) "fill-vector") (= (get v 3) "bit"))))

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
    (cond ((= op "array-has-fill-pointer-p") (if (cf-array? x) (dl-bool (sh-pointer? x)) (ci-type-error s op)))
          ((not (sh-pointer? v)) (ci-type-error s "expected a vector with a fill pointer"))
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
(defun sh-expand ((s node) (env node) (macro node) (form node)) node
  (if (= (tag macro) "macro-hook")
    (ce-call s env (at macro 0) (two "args" form (one "environment" env)))
    (let* ((saved (at s 23))
           (expanded (progn (set-at! s 23 env) (ce-run s macro (ci-pack s (ci-cdr form)) form))))
      (set-at! s 23 saved) expanded)))
(defun sh-macro ((s node) (env node) (sym node)) node
  (let ((m (ce-function s env sym true)) (op (ci-key sym)))
    (cond ((= (tag m) "macro-hook") (at m 0))
          ((found m) (one "expander" m))
          ((ci-has " defun defmacro defvar defparameter defconstant when unless and or cond return prog1 prog2 incf decf push pop setf dolist dotimes loop multiple-value-bind multiple-value-list multiple-value-prog1 multiple-value-setq nth-value " op)
           (one "expander" (node op)))
          (else (ci-nil)))))
(defun sh-apply-macro ((s node) (f node) (args node)) node
  (let* ((m (at f 0)) (form (ci-arg args 0)) (e (ci-arg args 1)) (key (tag m))
         (a (ci-first form 1)) (rest (ci-cdr (ci-cdr form))))
    (cond ((or (/= (size args) 2) (not (ci-pair form))) (ci-bad s "macro expander arguments"))
          ((= key "function") (sh-expand s (if (= (tag e) "environment") (at e 0) (missing)) m form))
          ((or (= key "when") (= key "unless"))
           (let ((body (dl-pair (cr-atom s "progn") rest)))
             (dl-pair (cr-atom s "if") (dl-pair a (if (= key "when") (ci-one body) (ci-two (ci-nil) body))))))
          ((= key "return") (dl-pair (cr-atom s "return-from") (ci-two (ci-nil) a)))
          (else (dl-pair (ci-sym key (cat "%special:" key) "lispect") (ci-cdr form))))))
(defun sh-macroexpand ((s node) (env node) (x node) (once bool)) node
  (let ((cur (dl-box x)) (expanded (node "nil")) (done (node "")) (depth (iv-num 0)))
    (while (and (ci-ok s) (ci-pair (at cur 0)) (not (found done)))
      (let ((f (sh-macro s env (ci-car (at cur 0)))))
        (if (ci-null f) (set-tag! done "t")
          (progn
            (move depth (+ (pos depth) 1))
            (when (> (pos depth) 128) (ci-unsupported s "macro expansion depth") (progn0))
            (dl-store cur (dl-primary (ce-call s env f (two "args" (at cur 0) (one "environment" env)))))
            (set-tag! expanded "t") (when once (set-tag! done "t"))))))
    (two "values" (at cur 0) expanded)))
