; Character names and case-sensitive symbol designators. The reader folds
; ordinary tokens, while INTERN and MAKE-SYMBOL preserve explicit spelling.
(defun cs-spelling ((sym node)) str
  (if (and (= (tag sym) "sym") (> (size sym) 3)) (get sym 3) (dialect-upper (ci-name sym))))
(defun cs-intern ((pkg node) (text str) (create bool)) node
  (let ((name (lower text)))
    (if (= text (dialect-upper text))
      (if create (ci-intern pkg name) (ci-search pkg name))
      (let* ((map (at pkg 1)) (slot (cat "exact:" text)) (prev (ci-get map slot)))
        (if (or (found prev) (not create)) prev
          (ci-put map slot (ci-exact-sym name (cat3 (get pkg 0) "::|" (cat text "|")) (get pkg 0) text)))))))
(defun cs-char-names () node
  (let ((out (fold (i 0 128) (v (node "")) (add v (missing)))))
    (each (read-all "(0 Null) (8 Backspace) (9 Tab) (10 Newline) (12 Page) (13 Return) (32 Space) (127 Rubout)
        (33 EXCLAMATION_MARK) (34 QUOTATION_MARK) (35 NUMBER_SIGN) (36 DOLLAR_SIGN) (37 PERCENT_SIGN)
        (38 AMPERSAND) (39 APOSTROPHE) (40 LEFT_PARENTHESIS) (41 RIGHT_PARENTHESIS)
        (42 ASTERISK) (43 PLUS_SIGN) (44 COMMA) (45 HYPHEN-MINUS) (46 FULL_STOP) (47 SOLIDUS)
        (58 COLON) (59 SEMICOLON) (60 LESS-THAN_SIGN) (61 EQUALS_SIGN) (62 GREATER-THAN_SIGN)
        (63 QUESTION_MARK) (64 COMMERCIAL_AT) (91 LEFT_SQUARE_BRACKET) (92 REVERSE_SOLIDUS)
        (93 RIGHT_SQUARE_BRACKET) (94 CIRCUMFLEX_ACCENT) (95 LOW_LINE) (96 GRAVE_ACCENT)
        (123 LEFT_CURLY_BRACKET) (124 VERTICAL_LINE) (125 RIGHT_CURLY_BRACKET) (126 TILDE)")
      (lambda ((spec node)) unit
        (let* ((i (pos (at spec 0))) (raw (get spec 1)) (up (dialect-upper raw)))
          (set-at! out i (node (if (or (<= i 32) (= i 127))
            (cat (slice up 0 1) (slice raw 1 (bytes raw))) up))))))
    (let ((abc "ABCDEFGHIJKLMNOPQRSTUVWXYZ"))
      (fold (i 0 26) (k 0)
        (let ((letter (slice abc i (+ 1 i))))
          (set-at! out (+ i 65) (node (cat "LATIN_CAPITAL_LETTER_" letter)))
          (set-at! out (+ i 97) (node (cat "LATIN_SMALL_LETTER_" letter))) 0)))
    (let ((digits (read-all "zero one two three four five six seven eight nine")))
      (fold (i 0 10) (k 0) (set-at! out (+ 48 i) (node (cat "DIGIT_" (dialect-upper (get digits i))))) 0)) out))
(defun cs-code ((s node) (name str)) i64
  (let ((key (lower name)) (names (at s 26)))
    (if (= key "linefeed") 10
      (fold (i 0 (size names)) (k -1)
        (if (and (found (at names i)) (= key (lower (get names i)))) i k)))))
(defun cs-declaration ((s node) (spec node)) node
  (let ((op (ci-name (ci-car spec))) (store (at s 21)))
    (cond ((= op "declaration")
           (each (ci-pack s (ci-cdr spec)) (lambda ((sym node)) unit
             (let ((key (ci-key sym)))
               (if (or (found (ci-get store (cat "type:" key))) (found (ci-get (at s 20) key)))
                 (ci-error s "error" "declaration conflicts with type")
                 (ci-put store (cat "decl:" key) (ci-yes))) (progn0)))) (ci-nil))
          ((and (begins (ci-key (ci-car spec)) "#") (not (found (ci-get store (cat "decl:" (ci-key (ci-car spec)))))))
           (cs-warn s (dl-text (cat "unknown declaration " op))))
          (else (ci-nil)))))
(defun cs-warn ((s node) (message node)) node
  (let ((handlers (dl-box (at s 27))) (saved (at s 27)) (warning (two "condition" (node "warning") message)))
    (while (and (ci-more handlers) (ci-ok s))
      (let* ((h (ci-pop handlers)) (key (ci-name (at h 0))))
        (when (or (= key "warning") (= key "condition") (= key "t"))
          (set-at! s 27 (at handlers 0))
          (ce-call s (missing) (at h 1) (one "args" warning)) (progn0))))
    (set-at! s 27 saved)
    (unless (ci-ok s) (set-at! s 28 (at s 5)))
    (if (= (get s 5) "muffle") (ci-take s)
      (progn (when (ci-ok s) (console "stderr" (cat3 "Warning: " (ci-show message false 0) "\n"))) (ci-nil)))))
(defun cs-handlers ((s node) (env node) (xs node)) node
  (let* ((saved (at s 27)) (clauses (ci-pack s (ci-car xs)))
         (handlers (fold (i 0 (size clauses)) (v saved)
                     (let ((c (at clauses (- (- (size clauses) i) 1))))
                       (dl-pair (two "" (ci-car c) (ce-one s env (ci-first c 1))) v)))))
    (set-at! s 27 handlers)
    (let ((v (ce-body s env (ci-cdr xs))))
      (set-at! s 27 saved) v)))
