; Hosted Emacs backend. Linked with the Lispect compiler by make emacs-module.
; The reader preserves original text for the host's literal reader. Neither
; macro bodies nor top-level forms run during compilation.
(defun em-space ((s str) (p node)) unit
  (move p (skip s (pos p))))
(defun em-advance ((p node) (n i64)) unit (move p (+ (pos p) n)))
(defun em-char ((s str) (p node)) unit
  (let ((b (peek s (pos p))))
    (require (>= b 0) "incomplete character")
    (em-advance p (cond ((< b 192) 1) ((< b 224) 2) ((< b 240) 3) (else 4)))
    (require (<= (pos p) (bytes s)) "truncated character")))
(defun em-character ((s str) (p node)) unit
  (when (= (peek s (pos p)) 92)
    (em-advance p 1)
    (let ((control (node "yes")))
    (while (and (found control) (= (peek s (+ 1 (pos p))) 45)
                (or (= (peek s (pos p)) 67) (= (peek s (pos p)) 77) (= (peek s (pos p)) 83)
                    (= (peek s (pos p)) 72) (= (peek s (pos p)) 115) (= (peek s (pos p)) 65)))
      (em-advance p 2)
      (if (= (peek s (pos p)) 92) (em-advance p 1) (set-tag! control "")))
    (let ((b (peek s (pos p))))
      (cond ((and (found control) (= b 94))
             (em-advance p 1) (when (= (peek s (pos p)) 92) (em-advance p 1)))
            ((and (= b 78) (= (peek s (+ (pos p) 1)) 123))
             (while (and (< (pos p) (bytes s)) (/= (peek s (pos p)) 125)) (em-advance p 1)))
            (else (progn0))))))
  (em-char s p)
  (while (and (not (delimiter (peek s (pos p)))) (/= (peek s (pos p)) 93)
              (/= (peek s (pos p)) 91)) (em-advance p 1)))
(defun em-read ((s str) (p node) (depth i64)) node
  ; comp--type-check-optim-block reaches depth 142 after expansion.
  (require (< depth 192) "Emacs reader depth exceeded")
  (let ((i (pos p)) (b (peek s (pos p))) (next (peek s (+ (pos p) 1))))
    (require (and (>= b 0) (/= b 41) (/= b 93)) (cat "unexpected delimiter at byte " (tag p)))
    (em-advance p 1)
    (cond
      ((or (= b 40) (= b 91))
       (let ((out (node "(")) (end (if (= b 40) 41 93)))
         (em-space s p)
         (while (/= (peek s (pos p)) end)
           (push! out (em-read s p (+ depth 1))) (em-space s p))
         (em-advance p 1)
         (if (= b 40) out (node (slice s i (pos p))))))
      ((= b 34)
       (while (/= (peek s (pos p)) 34)
         (when (= (peek s (pos p)) 92) (em-advance p 1))
         (em-char s p))
       (em-advance p 1) (node (slice s i (pos p))))
      ((and (= b 35) (= next 38))
       ; A #& bit vector with a length and string payload is one host literal. Escapes and
       ; delimiter bytes inside its payload follow string reader rules.
       (em-advance p 1)
       (let ((start (pos p)))
         (while (and (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
           (em-advance p 1))
         (require (and (> (pos p) start) (= (peek s (pos p)) 34)) "invalid bool vector"))
       (em-read s p (+ depth 1))
       (node (slice s i (pos p))))
      ((= b 63) (when (> next 32) (em-character s p)) (node (slice s i (pos p))))
      ((or (= b 39) (= b 96) (= b 44)
           (and (= b 35) (or (= next 39) (= next 40) (= next 91)
                              (and (= next 115) (= (peek s (+ i 2)) 40)))))
       (when (or (and (= b 44) (= next 64)) (and (= b 35) (or (= next 39) (= next 115)))) (em-advance p 1))
       (em-space s p) (em-read s p (+ depth 1)) (node (slice s i (pos p))))
      (else
       (when (= b 92) (em-char s p))
       (while (let ((ch (peek s (pos p)))) (and (not (delimiter ch)) (/= ch 91) (/= ch 93)))
         (when (= (peek s (pos p)) 92) (em-advance p 1))
         (em-char s p))
       (node (slice s i (pos p)))))))
(defun em-forms ((s str)) node
  (let ((p (node "0")) (forms (node "")))
    (when (begins s "#!") (move p (scan s 0 true)))
    (em-space s p)
    (while (< (pos p) (bytes s))
      (let* ((start (pos p)) (x (em-read s p 0)))
        (push! forms (one (slice s start (pos p)) x)))
      (em-space s p))
    forms))

; A flat Lispect instruction stream avoids the scalar reader's nesting
; limit for macro expansions. Trivia is needed for file variables and
; autoload cookies, but contributes no arguments to the lowered calls.
(defun em-ir-escape-start ((s str) (i i64)) i64
  (decreases (- (bytes s) i))
  (if (>= i (bytes s)) i
    (let ((b (byte-at s i)))
      (if (or (= b 34) (= b 92) (= b 10) (= b 13) (= b 9)) i
        (em-ir-escape-start s (+ i 1))))))
(defun em-ir-escaped ((s str) (first i64)) str
  (let* ((parts (node "")) (end
    (fold (i first (bytes s)) (start 0)
      (let ((b (byte-at s i)))
        (if (or (= b 34) (= b 92) (= b 10) (= b 13) (= b 9))
            (progn (put parts (slice s start i))
              (put parts (cond ((= b 34) "\\\"") ((= b 92) "\\\\") ((= b 10) "\\n")
                               ((= b 13) "\\r") (else "\\t"))) (+ i 1))
          start)))))
    (put parts (slice s end (bytes s)))
    (cat3 "\"" (join parts "") "\"")))
(defun em-ir-quote ((s str)) str
  (let ((first (em-ir-escape-start s 0)))
    (if (= first (bytes s)) (cat3 "\"" s "\"") (em-ir-escaped s first))))

(defun em-ir-space ((s str) (cursor node) (ops node)) unit
  (let ((start (pos cursor)))
    (when (and (= start 0) (begins s "#!")) (move cursor (scan s 0 true)))
    (em-space s cursor)
    (when (< start (pos cursor))
      (put ops (cond
        ((and (= (pos cursor) (+ start 1)) (= (byte-at s start) 32)) "(trivia \" \")")
        ((and (= (pos cursor) (+ start 1)) (= (byte-at s start) 10)) "(trivia \"\\n\")")
        (else (cat3 "(trivia " (em-ir-quote (slice s start (pos cursor))) ")")))))))

; Emit list boundaries directly. The ordinary reader owns the complete
; span of each literal, including vectors and reader-prefixed lists.
(defun em-ir-emit ((s str) (p node) (ops node) (depth i64)) unit
  (if (= (peek s (pos p)) 40)
      (progn
        (require (< depth 192) "Emacs reader depth exceeded")
        (em-advance p 1)
        (let ((b (peek s (pos p))))
          (if (and (> b 32) (/= b 59) (/= b 40) (/= b 41))
              (put ops (cat3 "(form " (em-ir-quote (tag (em-read s p (+ depth 1)))) ")"))
            (put ops "open")))
        (em-ir-space s p ops)
        (while (/= (peek s (pos p)) 41)
          (em-ir-emit s p ops (+ depth 1))
          (em-ir-space s p ops))
        (put ops "close") (em-advance p 1))
    (put ops (cat3 "(atom " (em-ir-quote (tag (em-read s p depth))) ")"))))

(defun em-ir-source ((s str)) str
  (let ((ops (node "")) (p (node "0")))
    (put ops "(elisp-module 1)")
    (em-ir-space s p ops)
    (while (< (pos p) (bytes s))
      (em-ir-emit s p ops 0)
      (em-ir-space s p ops))
    (join ops "\n")))

; Decode one instruction at a time. Generated modules use a fixed spelling.
; Hand-edited Lispect with comments or alternative spacing uses the full reader.
(defun em-ir-op ((s str) (p node) (i i64)) node
  (let* ((end (bytes s)) (b (byte-at s i))
         (prefix (if (and (= b 40) (<= (+ i 7) end)) (slice s i (+ i 7)) ""))
         (kind (cond ((= prefix "(atom \"") "atom") ((= prefix "(form \"") "form")
                     ((and (= prefix "(trivia") (<= (+ i 9) end)
                           (= (slice s (+ i 7) (+ i 9)) " \"")) "trivia")
                     (else ""))))
    (cond
      ((/= kind "")
       (let* ((start (+ i (if (= kind "trivia") 9 7))) (stop (string-end s start)))
         (if (and (= (peek s stop) 34) (= (peek s (+ stop 1)) 41))
             (progn (move p (+ stop 2)) (one kind (node (slice s start stop))))
           (progn
             (move p start)
             (let ((token (at (read-string s p (node "")) 0)))
               (move p (skip s (pos p)))
               (require (= (peek s (pos p)) 41) "E_ELISP_IR: invalid instruction")
               (em-advance p 1) (one kind token))))))
      ((and (= b 111) (<= (+ i 4) end) (= (slice s i (+ i 4)) "open") (delimiter (peek s (+ i 4))))
       (move p (+ i 4)) (node "open"))
      ((and (= b 99) (<= (+ i 5) end) (= (slice s i (+ i 5)) "close") (delimiter (peek s (+ i 5))))
       (move p (+ i 5)) (node "close"))
      (else
       (let ((op (read-at s p 0 i)))
         (if (or (= (tag op) "open") (= (tag op) "close")) op
           (progn
             (require (and (or (iv-arity op "form" 1) (iv-arity op "trivia" 1) (iv-arity op "atom" 1))
                           (= (get op 1) "\"")) "E_ELISP_IR: invalid instruction")
             (one (head op) (at (at op 1) 0)))))))))

(defun em-ir-decode ((program str)) node
  (let* ((p (node "0")) (forms (node "")) (stack (node "0"))
         (parts (node "")) (current (one "" (node ""))))
    (when (begins program "#!") (move p (scan program 0 true)))
    (require (= (iv-text (read-one program p 0)) "(elisp-module 1)") "E_ELISP_IR: unsupported module")
    (move p (skip program (pos p)))
    (while (< (pos p) (bytes program))
      (let* ((op (em-ir-op program p (pos p))) (kind (tag op))
             (depth (pos stack)) (raw (at current 0)))
        (cond
          ((or (= kind "open") (= kind "form"))
           (require (< depth 192) "E_ELISP_IR: nesting limit")
           (if (= depth (size stack)) (push! stack (node "(")) (set-at! stack depth (node "(")))
           (move stack (+ depth 1)) (put raw "(")
           (when (= kind "form")
             (push! (at stack depth) (at op 0)) (push! raw (at op 0))))
          ((= kind "close")
           (require (> depth 0) "E_ELISP_IR: unmatched close")
           (move stack (- depth 1)) (put raw ")"))
          ((and (= kind "trivia") (= depth 0)) (push! parts (at op 0)))
          (else (push! raw (at op 0))))
        (when (or (= kind "atom") (= kind "close"))
          (let ((x (if (= kind "atom") (at op 0) (at stack (- depth 1)))))
            (if (= (pos stack) 0)
                (let ((text (join raw "")))
                  (put parts text) (push! forms (one text x))
                  (set-at! current 0 (node "")))
              (push! (at stack (- (pos stack) 1)) x))))
        (move p (skip program (pos p)))))
    (require (= (pos stack) 0) "E_ELISP_IR: missing close")
    (set-tag! forms (join parts ""))
    forms))

(defun em-ir-identical ((x node) (y node)) bool
  (and (= (tag x) (tag y)) (= (size x) (size y))
       (fold (i 0 (size x)) (ok true)
         (and ok (em-ir-identical (at x i) (at y i))))))

; Both backends and the projection must agree on the reader's syntax.
; An edited trivia or atom must not introduce or hide a call.
(defun em-ir-checked ((program str)) node
  (let* ((forms (em-ir-decode program)) (s (tag forms)) (p (node "0")))
    (when (begins s "#!") (move p (scan s 0 true)))
    (em-space s p)
    (each forms (lambda ((entry node)) unit
      (require (and (< (pos p) (bytes s)) (em-ir-identical (at entry 0) (em-read s p 0)))
               "E_ELISP_IR: projected form differs")
      (em-space s p)))
    (require (= (pos p) (bytes s)) "E_ELISP_IR: extra projected form")
    forms))
(defun em-ir-project ((program str)) str
  (tag (em-ir-checked program)))
(defun em-input-forms ((s str)) node
  (if (begins s "(elisp-module ") (em-ir-checked s)
    (let ((forms (em-forms s))) (set-tag! forms s) forms)))

; Lower Emacs 31 initialization packets to single-assignment
; Lispect calls. The file reader supplies the constant vector at load time.
; A packet is atomic: never emit a prefix of an unsupported instruction stream.
(defun em-init-number ((x node) (limit i64)) i64
  (require (and (integer? (tag x)) (>= (pos x) 0) (< (pos x) limit))
           "E_INIT: invalid index")
  (pos x))
(defun em-init-fetch ((code node) (pc node)) i64
  (require (< (pos pc) (size code)) "E_INIT: truncated instruction")
  (let ((b (em-init-number (at code (pos pc)) 256)))
    (em-advance pc 1) b))
(defun em-init-wide ((code node) (pc node)) i64
  (let* ((lo (em-init-fetch code pc)) (hi (em-init-fetch code pc)))
    (+ lo (* hi 256))))
(defun em-init-operand ((code node) (pc node) (op i64)) i64
  (let ((low (rem op 8)))
    (cond ((>= op 192) (- op 192))
          ((or (= op 49) (= op 50) (and (>= op 129) (<= op 134)) (= op 179)) (em-init-wide code pc))
          ((or (= op 175) (= op 176) (= op 177) (= op 178) (= op 182)) (em-init-fetch code pc))
          ((>= op 48) 0)
          ((= low 7) (em-init-wide code pc))
          ((= low 6) (em-init-fetch code pc))
          (else low))))
(defun em-init-push ((stack node) (value node)) unit
  (if (= (pos stack) (size stack)) (push! stack value)
    (set-at! stack (pos stack) value))
  (em-advance stack 1))
(defun em-init-call ((ops node) (stack node) (name str) (n i64)) unit
  (let ((start (- (pos stack) n)) (call (one "(" (node name))))
    (require (>= start 0) "E_INIT: stack underflow")
    (fold (j start (pos stack)) (k 0) (push! call (at stack j)) 0)
    (move stack start)
    (em-init-push stack (iv-num (size ops)))
    (push! ops call)))
(defun em-init-builtins ((by-name bool)) node
  (let ((rows (read-all "
    (56 nth 2) (57 symbolp 1) (58 consp 1) (59 stringp 1) (60 listp 1)
    (61 eq 2) (62 memq 2) (63 not 1) (64 car 1) (65 cdr 1) (66 cons 2)
    (71 length 1) (72 aref 2) (73 aset 3) (74 symbol-value 1)
    (75 symbol-function 1) (76 set 2) (77 fset 2) (78 get 2) (79 substring 3)
    (83 1- 1) (84 1+ 1) (85 = 2) (86 > 2) (87 < 2) (88 <= 2) (89 >= 2)
    (90 - 2) (92 + 2) (93 max 2) (94 min 2) (95 * 2)
    (91 negate 1) (96 point 0) (98 goto-char 1) (99 insert 1)
    (100 point-max 0) (101 point-min 0) (102 char-after 1)
    (103 following-char 0) (104 preceding-char 0) (105 current-column 0)
    (108 eolp 0) (109 eobp 0) (110 bolp 0) (111 bobp 0) (117 forward-char 1)
    (118 forward-word 1) (121 forward-line 1) (122 char-syntax 1)
    (123 buffer-substring 2) (125 narrow-to-region 2) (126 widen 0) (127 end-of-line 1)
    (119 skip-chars-forward 2) (120 skip-chars-backward 2) (124 delete-region 2)
    (112 current-buffer 0) (113 set-buffer 1) (147 set-marker 3) (148 match-beginning 1) (149 match-end 1)
    (150 upcase 1) (151 downcase 1) (152 string-equal 2) (153 string-lessp 2)
    (154 equal 2) (155 nthcdr 2) (156 elt 2) (157 member 2) (158 assq 2)
    (159 nreverse 1) (160 setcar 2) (161 setcdr 2) (162 car-safe 1)
    (163 cdr-safe 1) (164 nconc 2) (165 / 2) (166 % 2) (167 numberp 1)
    (168 integerp 1)")))
    (each rows (lambda ((row node)) unit (set-tag! row (get row (if by-name 1 0)))))
    (name-index rows)))
(defun em-init-edge ((targets node) (queue node) (stack node) (offset i64) (depth i64)) node
  (require (and (>= offset 0) (< offset (size targets))) "E_INIT: invalid jump")
  (let ((dest (at targets offset)) (call (two "(" (node "jump") (iv-num offset))))
    (require (= (tag dest) "block") "E_INIT: jump into operand")
    (if (= (size dest) 0)
        (progn (push! dest (iv-num depth)) (push! queue (iv-num offset)))
      (require (= (pos (at dest 0)) depth) "E_INIT: inconsistent join depth"))
    (fold (i 0 depth) (k 0) (push! call (at stack i)) 0)
    call))

(defun em-init-table ((code node) (index i64)) node
  (let ((layout (at code 0)))
    (fold (i 1 (size layout)) (table (node ""))
      (let ((row (at layout i)))
        (require (and (group? row) (> (size row) 1)) "E_INIT: invalid switch table")
        (if (= index (em-init-number (at row 0) 65536)) row table)))))
; A block receives a tuple of stack values. Each edge names the actual
; arguments for the next block, including the asymmetric else-pop opcodes.
(defun em-init-block ((code node) (builtins node) (targets node) (queue node) (start i64)) node
  (let* ((layout (at code 0)) (pool (em-init-number (if (group? layout) (at layout 0) layout) 65537))
         (limit (em-init-number (at code 1) 65537))
         (argc0 (pos (at (at targets start) 0)))
         (pc (iv-num (+ start 2))) (stack (node "0")) (ops (node "")) (outcome (node "")))
    (fold (i 0 argc0) (k 0)
      (em-init-push stack (iv-num i)) (push! ops (two "(" (node "param") (iv-num i))) 0)
    (while (and (< (pos pc) (size code)) (= (size outcome) 0))
      (let* ((op (em-init-fetch code pc)) (n (em-init-operand code pc op)) (depth (pos stack))
             (builtin (named-lookup builtins (decimal op))))
        (cond
          ((or (>= op 192) (= op 129) (and (>= op 8) (< op 32)))
           (require (< n pool) "E_INIT: constant out of bounds")
           (em-init-push stack (iv-num (size ops)))
           (push! ops (two "(" (node "pool") (iv-num n)))
           (cond ((< op 16) (em-init-call ops stack "symbol-value" 1))
                 ((< op 32)
                  (require (> depth 0) "E_INIT: empty variable store")
                  (let ((prev (at stack (- depth 1))))
                    (set-at! stack (- depth 1) (at stack depth))
                    (set-at! stack depth prev))
                  (em-init-call ops stack (if (< op 24) "set" "bind") 2)
                  (move stack (- depth 1)))
                 (else (progn0))))
          ((and (>= op 40) (< op 48)) (push! ops (two "(" (node "unbind") (iv-num n))))
          ((= op 140) (push! ops (one "(" (node "save-restriction"))))
          ((= op 138) (push! ops (one "(" (node "save-position"))))
          ((= op 114) (push! ops (one "(" (node "save-buffer"))))
          ((= op 142)
           (require (> depth 0) "E_INIT: missing cleanup")
           (push! ops (two "(" (node "protect") (at stack (- depth 1))))
           (move stack (- depth 1)))
          ((and (>= op 32) (< op 40)) (em-init-call ops stack "funcall" (+ n 1)))
          ((or (= op 137) (and (> op 0) (< op 8)))
           (require (< n depth) "E_INIT: invalid stack reference")
           (em-init-push stack (at stack (- (- depth 1) n))))
          ((or (= op 136) (= op 182))
           (let* ((count (if (= op 136) 1 (rem n 128))) (keep (>= n 128)))
             (require (>= depth (+ count (if keep 1 0))) "E_INIT: invalid discard")
             (move stack (- depth count))
             (when keep (set-at! stack (- (pos stack) 1) (at stack (- depth 1))))))
          ((or (= op 178) (= op 179))
           (require (< n depth) "E_INIT: invalid stack assignment")
           (set-at! stack (- (- depth 1) n) (at stack (- depth 1)))
           (move stack (- depth 1)))
          ((found builtin) (em-init-call ops stack (get builtin 1) (pos (at builtin 2))))
          ((and (>= op 80) (<= op 82)) (em-init-call ops stack "concat" (- op 78)))
          ((= op 176) (em-init-call ops stack "concat" n))
          ((= op 177) (em-init-call ops stack "insert" n))
          ((and (>= op 67) (<= op 70)) (em-init-call ops stack "list" (- op 66)))
          ((= op 175) (em-init-call ops stack "list" n))
          ((= op 183)
           (require (>= depth 2) "E_INIT: missing switch operands")
           (let* ((ref (at stack (- depth 1))) (load-op (at ops (pos ref)))
                  (branch (two "(" (node "switch") (at stack (- depth 2)))))
             (require (iv-arity load-op "pool" 1) "E_INIT: nonconstant jump table")
             (let ((table (em-init-table code (pos (at load-op 1)))))
               (require (found table) "E_INIT: missing switch table")
               (push! branch ref)
               (push! branch (em-init-edge targets queue stack (- (pos pc) 2) (- depth 2)))
               (fold (i 1 (size table)) (k 0)
                 (push! branch (em-init-edge targets queue stack (pos (at table i)) (- depth 2))) 0)
               (push! outcome branch))))
          ((or (= op 49) (= op 50))
           (require (> depth 0) "E_INIT: missing condition")
           (let ((branch (two "(" (node (if (= op 49) "try" "try-tag")) (at stack (- depth 1)))))
             (push! branch (em-init-edge targets queue stack (- (pos pc) 2) (- depth 1)))
             ; An error replaces the condition on the saved stack.
             (push! branch (em-init-edge targets queue stack n depth))
             (push! outcome branch)))
          ((= op 48)
           (push! outcome (one "(" (node "end-try")))
           (push! (at outcome 0) (em-init-edge targets queue stack (- (pos pc) 2) depth)))
          ((= op 130) (push! outcome (em-init-edge targets queue stack n depth)))
          ((and (>= op 131) (<= op 134))
           (require (> depth 0) "E_INIT: missing branch test")
           (let* ((mode (if (or (= op 131) (= op 133)) "if-nil" "if-true"))
                  (branch (two "(" (node mode) (at stack (- depth 1)))))
             (push! branch (em-init-edge targets queue stack n (if (< op 133) (- depth 1) depth)))
             (push! branch (em-init-edge targets queue stack (- (pos pc) 2) (- depth 1)))
             (push! outcome branch)))
          ((= op 135)
           (require (and (> depth 0) (or (= (pos pc) (size code))
                        (= (get targets (- (pos pc) 2)) "block"))) "E_INIT: invalid return")
           (push! outcome (two "(" (node "result") (at stack (- depth 1)))))
          (else (error "E_INIT: unrecognized opcode")))
        (require (<= (pos stack) limit) "E_INIT: declared stack exceeded")
        (when (and (= (size outcome) 0) (< (pos pc) (size code))
                   (= (get targets (- (pos pc) 2)) "block"))
          (push! outcome (em-init-edge targets queue stack (- (pos pc) 2) (pos stack))))))
    (require (> (size outcome) 0) "E_INIT: missing return")
    (let ((body (two "(" (iv-num start) (iv-num argc0))))
      (each ops (lambda ((op node)) unit (push! body op)))
      (add body (at outcome 0)))))

(defun em-init-function ((code node) (builtins node) (args i64)) str
  (require (and (group? code) (>= (size code) 3)) "E_INIT: empty packet")
  (let* ((pc (node "2")) (targets (node "")) (edges (node "")) (unsupported (node ""))
         (cut (node "512")) (previous (node "-1")) (queue (one "0" (node "0"))) (body (two "(" (node ":lispect-init") (node "lp-pool"))))
    (fold (i 2 (size code)) (k 0) (put targets "") 0)
    (while (and (< (pos pc) (size code)) (not (found unsupported)))
      (let* ((offset (- (pos pc) 2)) (op (em-init-fetch code pc)) (n (em-init-operand code pc op)))
        (set-tag! (at targets offset) "op")
        ; Bound native temporaries even in large generated parser tables.
        (when (>= offset (pos cut))
          (push! edges (iv-num offset)) (move cut (+ offset 512)))
        (cond
          ((= op 183)
           (let ((table (em-init-table code (pos previous))))
             (if (not (found table)) (set-tag! unsupported "host-183")
               (progn
                 (push! edges (iv-num (- (pos pc) 2)))
                 (fold (i 1 (size table)) (k 0)
                   (push! edges (iv-num (em-init-number (at table i) 65536))) 0)
                 (progn0)))))
          ((or (= op 48) (= op 49) (= op 50))
           (push! edges (iv-num (- (pos pc) 2)))
           (when (/= op 48) (push! edges (iv-num n))))
          ((and (>= op 130) (<= op 134))
           (push! edges (iv-num n))
           (when (> op 130) (push! edges (iv-num (- (pos pc) 2)))))
          ((and (= op 135) (< (pos pc) (size code)) (= (size edges) 0))
           (error "E_INIT: invalid return"))
          ((or (and (> op 0) (< op 48)) (= op 114) (= op 138) (= op 140) (= op 142)
               (and (>= op 67) (<= op 70)) (and (>= op 80) (<= op 82))
               (= op 129) (and (>= op 135) (<= op 137)) (= op 175) (= op 176) (= op 177)
               (= op 178) (= op 179) (= op 182) (>= op 192)
               (found (named-lookup builtins (decimal op)))) (progn0))
          (else (set-tag! unsupported (cat "host-" (decimal op)))))
        (move previous (if (or (>= op 192) (= op 129)) n -1))))
    (if (found unsupported) (tag unsupported)
      (progn
        (each edges (lambda ((target node)) unit
          (require (and (< (pos target) (size targets)) (/= (get targets (pos target)) ""))
                   "E_INIT: jump into operand")
          (set-tag! (at targets (pos target)) "block")))
        (set-tag! (at targets 0) "block") (push! (at targets 0) (iv-num args))
        (while (< (pos queue) (size queue))
          (let ((block (em-init-block code builtins targets queue (pos (at queue (pos queue))))))
            (when (> (size block) 4000) (set-tag! unsupported "host-frame"))
            (push! body block))
          (em-advance queue 1))
        (cond ((found unsupported) (tag unsupported))
              ((and (= (size edges) 0) (= args 0))
               (let ((block (at body 2)))
                 (require (= (pos (at code (- (size code) 1))) 135) "E_INIT: invalid return")
                 (set-at! block 0 (node ":lispect-init")) (set-at! block 1 (node "lp-pool"))
                 (iv-text block)))
              (else (set-at! body 0 (node ":lispect-flow")) (iv-text body)))))))
; Each prototype gets a separate factory slot. Keep the original prototype
; available as data and when a different callee receives it as an argument.
(defun em-init-route ((block node) (factories node)) unit
  (fold (i 2 (- (size block) 1)) (k 0)
    (let ((op (at block i)))
      (when (and (= (head op) "funcall") (>= (size op) 3))
        (let ((choices (node "(")))
          (each factories (lambda ((row node)) unit
            (when (= (pos (at row 2)) (- (size op) 3))
              (push! choices (two "(" (at row 0) (at row 1))))))
          (when (> (size choices) 0)
            (set-at! block i
              (fold (j 1 (size op)) (call (two "(" (node "instantiate") choices))
                (add call (at op j))))))) 0))
  (progn0))
(defun em-init-routes ((body str) (factories node)) str
  (if (= (size factories) 0) body
    (let ((x (at (read-all body) 0)))
      (if (= (head x) ":lispect-init") (em-init-route x factories)
        (progn
          (require (= (head x) ":lispect-flow") "E_INIT: missing closure parent")
          (fold (i 2 (size x)) (k 0) (em-init-route (at x i) factories) 0)
          (progn0)))
      (iv-text x))))

; The factory's pool is shared only as an immutable template. Every call
; copies it and installs its own captured values before the body can escape.
(defun em-init-factory ((count i64) (pool str) (doc str) (body str)) str
  (let ((args (node "")) (parts (node "")))
    (fold (i 0 count) (k 0) (put args (cat "lp-cap-" (decimal i))) 0)
    (put parts (cat3 "(internal-make-closure (" (join args " ") ")"))
    (put parts (cat4 "(" pool " " (cat doc ") nil")))
    (put parts "(let ((lp-bound-pool (copy-sequence (internal-get-closed-var 0))))")
    (fold (i 0 count) (k 0)
      (put parts (cat4 "(aset lp-bound-pool " (decimal i) " " (cat (get args i) ")"))) 0)
    (put parts (cat body "))"))
    (join parts " ")))

; The command and its interactive argument thunk have separate constant
; vectors. Capture the vector now, but let call-interactively run the thunk.
(defun em-init-command ((entry str) (packet node) (builtins node)) str
  (let ((code (em-init-function packet builtins 0)) (parts (node "")))
    (require (not (begins code "host-")) (cat "E_INIT: unsupported command packet " code))
    (put parts (cat3 "(cons (aref " entry " 4) (vector (list 'funcall (list 'quote"))
    (put parts (cat3 "(internal-make-closure () ((nth 2 (cadr (interactive-form " entry ")))) nil"))
    (put parts (cat3 "(let ((lp-pool (internal-get-closed-var 0))) " code "))))"))
    (put parts (cat3 "(command-modes " entry ")))"))
    (join parts " ")))

(defun em-init-lambda ((row node) (limit i64) (builtins node) (factories node)) str
  (require (and (group? row) (>= (size row) 4)) "E_INIT: malformed closure")
  (let* ((index (decimal (em-init-number (at row 0) limit)))
         (desc (em-init-number (at row 1) 32768))
         (meta (at row 2)) (factory (iv-arity meta "proto" 2))
         (info (if factory (at meta 1) (at row 2)))
         (doc (if (iv-arity info "command" 1) 3 (em-init-number info 3)))
         (lo (rem desc 128)) (hi (/ desc 256)) (rest (>= (rem desc 256) 128))
         (args (node "")) (entry (cat3 "(aref lp-pool " index ")")))
    (require (<= lo hi) "E_INIT: invalid closure arity")
    (fold (i 0 hi) (k 0)
      (when (= i lo) (put args "&optional"))
      (put args (cat "lp-arg-" (decimal i))) 0)
    (when rest (put args "&rest") (put args (cat "lp-arg-" (decimal hi))))
    (let* ((packet (at row 3)) (code (em-init-function packet builtins (+ hi (if rest 1 0))))
           (source (node "")) (raw (cat3 "(aref " entry " 2)"))
           (inner (node ""))
           (pool (if (= (size row) 4) raw (em-init-pool row 4 raw "lp-pool" builtins inner))))
      (require (not (begins code "host-")) (cat "E_INIT: unsupported nested packet " code))
      (let* ((text (cond ((= doc 3) (em-init-command entry (at info 1) builtins))
                         ((= doc 2) (cat4 "(cons (aref " entry " 4) (aref " (cat entry " 5))")))
                         ((= doc 1) (cat3 "(aref " entry " 4)")) (else "nil")))
             (slot (if factory (decimal (+ limit (size factories))) index)))
        (put source (cat3 "(internal-make-closure (" (join args " ") ")"))
        (put source (cat3 "(" (if factory "lp-bound-pool" pool) ")"))
        (put source (cat3 "(:lispect-doc " (if factory "(internal-get-closed-var 1)" text)
                          (if (>= doc 2) " :lispect-command)" " nil)")))
        (put source "(let ((lp-pool (internal-get-closed-var 0)))")
        (put source (cat (em-init-routes code inner) "))"))
        (let ((body (join source " ")))
          (cat4 "(aset lp-pool " slot " "
            (cat (if factory
                     (let* ((layout (at packet 0))
                            (capacity (em-init-number (if (group? layout) (at layout 0) layout) 65537))
                            (n (em-init-number (at meta 2) (+ 1 capacity))))
                       (require (<= n 127) "E_INIT: too many captures")
                       (push! factories (add (two "" (node index) (node slot)) (iv-num n)))
                       (em-init-factory n pool text body))
                   body) ")")))))))

(defun em-init-pool ((tree node) (start i64) (pool str) (body str) (builtins node) (factories node)) str
  (let* ((main (at tree (- start 1))) (layout (at main 0))
         (limit (em-init-number (if (group? layout) (at layout 0) layout) 65537))
         (parts (node "")) (previous (node "-1")))
    (put parts "")
    (fold (i start (size tree)) (k 0)
      (let* ((row (at tree i)) (binding (em-init-lambda row limit builtins factories)))
        (require (> (pos (at row 0)) (pos previous)) "E_INIT: duplicate or unordered closure")
        (move previous (pos (at row 0))) (put parts binding) 0))
    (set-at! parts 0 (node (if (= (size factories) 0)
      (cat3 "(let ((lp-pool (copy-sequence " pool ")))")
      (cat4 "(let ((lp-pool (vconcat " pool " (make-vector " (cat (decimal (size factories)) " nil))))")))))
    (put parts (cat (if (= body "lp-pool") body (em-init-routes body factories)) ")"))
    (join parts " ")))
(defun em-init-lower ((code node) (builtins node)) str
  (if (/= (head code) "nested") (em-init-function code builtins 0)
    (progn
      (require (>= (size code) 3) "E_INIT: missing closure table")
      (let ((body (em-init-function (at code 1) builtins 0)))
        (require (not (begins body "host-")) (cat "E_INIT: unsupported initializer " body))
        (em-init-pool code 2 "lp-pool" body builtins (node ""))))))
(defun em-init-main () unit
  (require (= (argc) 2) "usage: lispect-emacs lower-init FILE")
  (let* ((builtins (em-init-builtins false)) (s (read-file (arg 1)))
         (p (node (decimal (skip s (if (begins s "#!") (scan s 0 true) 0))))))
    (while (< (pos p) (bytes s))
      (print (em-init-lower (read-at s p 0 (pos p)) builtins))
      (move p (skip s (pos p))))
    (progn0)))

; Only for freshly emitted programs. Verify the round trip against the
; original bytes while decoding, without retaining a second syntax tree.
; Hand-edited projects still pass through em-ir-project and em-read.
(defun em-ir-check-source ((program str) (s str)) unit
  (let ((p (node "0")) (cursor (node "0")) (level (node "0")))
    (require (= (iv-text (read-one program p 0)) "(elisp-module 1)") "E_ELISP_IR: unsupported module")
    (move p (skip program (pos p)))
    (while (< (pos p) (bytes program))
      (let* ((op (em-ir-op program p (pos p))) (kind (tag op)))
        (when (or (= kind "open") (= kind "form"))
          (require (< (pos level) 192) "E_ELISP_IR: nesting limit")
          (require (= (peek s (pos cursor)) 40) "E_ELISP_IR: source round trip")
          (em-advance cursor 1) (em-advance level 1))
        (cond
          ((= kind "close")
           (require (> (pos level) 0) "E_ELISP_IR: unmatched close")
           (require (= (peek s (pos cursor)) 41) "E_ELISP_IR: source round trip")
           (em-advance cursor 1) (em-advance level -1))
          ((/= kind "open")
           (let* ((part (get op 0)) (end (+ (pos cursor) (bytes part))))
             (require (and (<= end (bytes s)) (= (slice s (pos cursor) end) part))
                      "E_ELISP_IR: source round trip")
             (move cursor end)))
          (else (progn0)))
        (move p (skip program (pos p)))))
    (require (= (pos level) 0) "E_ELISP_IR: missing close")
    (require (= (pos cursor) (bytes s)) "E_ELISP_IR: source round trip")))

(defun em-ir-convert ((s str) (emit bool)) str
  (if emit
      (let ((program (em-ir-source s)))
        (em-ir-check-source program s)
        program)
    (em-ir-project s)))
; File jobs keep the transient Lispect program in the worker. The
; lossless check walks each of its instructions against the exact
; source sent to the loader. Keep code only for --emit-lispect.
(defun em-ir-files ((emit bool) (manifest str) (inventory bool)) unit
  (let ((rows (split-lines (read-file manifest))))
    (require (= (rem (size rows) 3) 0) "E_ELISP_IR: incomplete file job")
    (fold (i 0 (/ (size rows) 3)) (k 0)
      (let* ((p (* i 3)) (from (get rows p)) (to (get rows (+ p 1))) (keep (get rows (+ p 2)))
             (input (if emit (ez-input (console "read-hex" from)) (ez-decode (read-file from))))
             (s (get input 0)) (program (em-ir-convert s emit))
             (text (if emit s program)))
        (when (/= keep "")
          (require emit "E_ELISP_IR: cannot re-export during projection")
          (ez-write keep (ez-module program (tag input)) ""))
        (if (= from to)
          (require emit "E_ELISP_IR: project output cannot replace its input")
          (ez-write to text (tag input)))
        (when inventory (print (cat (if (ez-source-only text 0) "S " "B ") to)))
        0))
    (progn0)))
(defun em-ir-main () unit
  (require (>= (argc) 2) "usage: lispect-emacs emit-lispect|project-elisp FILE")
  (let ((emit (= (arg 0) "emit-lispect")))
    (cond
      ((= (argc) 2) (write (em-ir-convert (read-file (arg 1)) emit)))
      ((and (= (argc) 3) (or (= (arg 1) "--files") (= (arg 1) "--inventory")))
       (em-ir-files emit (arg 2) (= (arg 1) "--inventory")))
      (else
      (let ((input (read-file "-")) (cursor (node "0")))
        (require (and (= (arg 1) "--batch") (<= (argc) 66)) "E_ELISP_IR: invalid batch")
        (fold (i 2 (argc)) (k 0)
          (let* ((start (pos cursor))
                 (n (em-init-number (node (arg i)) (+ 1 (- (bytes input) start))))
                 (data (em-ir-convert (slice input start (+ start n)) emit)))
            (print (decimal (bytes data))) (write data) (em-advance cursor n) 0))
        (require (= (pos cursor) (bytes input)) "E_ELISP_IR: trailing batch bytes"))))))

; Escape all non-ASCII bytes for the intermediate C translation unit.
(defun em-string ((s str)) str
  (let* ((out (node "")) (start
    (fold (i 0 (bytes s)) (a 0)
      (let ((b (byte-at s i)))
        (if (and (>= b 32) (< b 127) (/= b 34) (/= b 92) (/= b 63)) a
          (progn
            (when (< a i) (put out (slice s a i)))
            (put out (cat4 "\\" (octal (shr b 6)) (octal (shr b 3)) (octal b))) (+ i 1)))))))
    (put out (slice s start (bytes s)))
    (cat3 "\"" (join out "") "\"")))
; Frame: instructions, literal pool, called names, bindings to guard,
; rejection, exit target, capture mode, nested definitions, function id.
(defun em-frame ((id str)) node
  (let ((f (two "0" (node "") (node ""))))
    (push! f (node "")) (push! f (node "")) (put f "") (put f "return NIL;")
    (put f "") (push! f (node "")) (put f id) f))
(defun em-line ((f node) (s str)) unit (put (at f 0) s))
; Native frames use eight-byte values. Keep the temporary array at or
; below 32 KiB, including the spare element emitted by en-function.
(defun em-frame-full ((f node)) bool
  (if (en-mode f) (>= (pos f) 4095) (> (pos f) 1024)))
(defun em-slot ((f node)) str
  ; Parameter binding and generated helpers can allocate slots outside em-expr.
  (if (em-frame-full f) (em-reject f "frame-size")
    (let ((v (cat3 "v[" (tag f) "]"))) (em-advance f 1) v)))
(defun em-save ((f node) (s str)) str
  (let ((v (em-slot f))) (em-line f (cat4 v "=" s ";")) v))
(defun em-reject ((f node) (reason str)) str
  (unless (found (at f 4)) (set-tag! (at f 4) reason)) "NIL")
(defun em-entry ((table node) (s str)) str
  (let ((entry (lookup table s)))
    (if (found entry) (get entry 0)
      (let ((id (decimal (size table)))) (push! table (one s (node id))) id))))
(defun em-ref ((f node) (s str)) str
  (if (and (en-mode f) (integer? s) (en-small (integer s)))
      (cat3 "FIX(" (decimal (integer s)) ")")
    (let ((slot (em-entry (at f 1) s)))
      (cond ((not (en-mode f)) (cat3 "k[" slot "]"))
            ((en-static-symbol (at f 9) s) (en-symbol-ref (at f 9) s))
            (else (en-constant (en-pool-index f s)))))))
(defun em-check ((f node)) unit
  (unless (en-mode f) (em-line f (cat "if(BAD())" (get f 5)))))
(defun em-value ((f node) (s str)) str
  (let ((v (em-save f s))) (em-check f) v))
(defun em-poll ((f node)) unit
  (em-line f (if (en-mode f) "if((++ticks&63)==0)POLL();"
               (cat "if(e->process_input(e)==emacs_process_input_quit)" (get f 5))))
  (em-check f))
(defun em-call ((f node) (op str) (args node)) str
  (if (en-mode f) (en-call f op args)
    (let ((id (em-ref f op)))
    (em-entry (at f 2) op)
    (em-value f (cat4 "e->funcall(e," id (cat3 "," (decimal (size args)) ",")
                 (if (= (size args) 0) "NULL)" (cat3 "(V[]){" (join args ",") "})")))))))
(defun em-name? ((s str)) bool
  (let ((b (peek s 0)))
    (and (> b 32) (/= b 34) (/= b 39) (/= b 40) (/= b 63) (/= b 91) (/= b 35)
         (/= b 96) (/= b 44) (/= b 58) (/= s "nil") (/= s "t") (/= s ".")
         (not (integer? s)) (not (repl-contains s "\\")))))
(defun em-escaped-name ((f node) (x node)) bool
  (and (not (group? x)) (em-escaped-symbol f (tag x))))
(defun em-escaped-symbol ((f node) (s str)) bool
  (let ((b (peek s 0)))
    (and (en-mode f) (en-captured-mode) (repl-contains s "\\")
         (or (= b 92) (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))))
(defun em-bind ((f node) (env node) (s str) (value str)) unit
  (if (or (not (em-name? s)) (begins s "&")) (progn (em-reject f "binding") (progn0))
    (progn
      (em-entry (at f 3) s) (em-ref f s)
      (push! env (one s (node (if (found (at f 6)) (em-two f "cons" value "NIL") (em-save f value))))))))
(defun em-seq ((f node) (env node) (x node) (start i64)) str
  ; Only the last value escapes. Bindings in env already precede mark.
  (let ((mark (pos f)))
    (fold (i start (size x)) (v "NIL")
      (let ((value (em-expr f env (at x i))))
        (when (< (+ i 1) (size x)) (en-reclaim f mark))
        value))))
(defun em-set ((f node) (dst str) (value str)) unit
  (em-line f (cat4 dst "=" value ";")))
(defun em-if ((f node) (env node) (x node)) str
  (let ((test (em-expr f env (at x 1))) (dst (em-slot f)) (op (head x)))
    (em-line f (cat4 "if(" (if (= op "unless") "!" "") "TRUTH(" (cat test ")){")))
    (em-set f dst (if (= op "if") (em-expr f env (at x 2)) (em-seq f env x 2)))
    (em-line f "}else{")
    (em-set f dst (if (= op "if") (em-seq f env x 3) "NIL"))
    (em-line f "}") dst))
(defun em-logic ((f node) (env node) (x node)) str
  (let* ((all (= (head x) "and")) (dst (em-save f (if all "TRUE" "NIL"))))
    (em-line f "do{")
    (fold (i 1 (size x)) (k 0)
      (em-set f dst (em-expr f env (at x i)))
      (em-line f (cat4 "if(" (if all "!" "") "TRUTH(" (cat dst "))break;"))) 0)
    (em-line f "}while(0);") dst))
(defun em-cond ((f node) (env node) (x node)) str
  (let ((dst (em-save f "NIL")))
    (em-line f "do{")
    (fold (i 1 (size x)) (k 0)
      (let ((cl (at x i)) (mark (pos f)))
        (if (and (group? cl) (> (size cl) 0))
          (progn (em-set f dst (em-expr f env (at cl 0)))
            (em-line f (cat3 "if(TRUTH(" dst ")){"))
            (when (> (size cl) 1) (em-set f dst (em-seq f env cl 1)))
            (em-line f "break;}")
            (en-reclaim f mark))
          (progn (em-reject f "cond") (progn0))) 0))
    (em-line f "}while(0);") dst))
(defun em-locals ((f node) (env node) (x node)) str
  (let ((inner (copy env)) (serial (= (head x) "let*")))
    (each (at x 1) (lambda ((p node)) unit
      (cond ((not (group? p)) (em-bind f inner (tag p) "NIL"))
            ((and (> (size p) 0) (<= (size p) 2))
             (em-bind f inner (head p) (if (= (size p) 2) (em-expr f (if serial inner env) (at p 1)) "NIL")))
            (else (em-reject f "let") (progn0)))))
    (em-seq f inner x 2)))
(defun em-assign ((f node) (env node) (x node)) str
  (if (= (rem (size x) 2) 0) (em-reject f "setq")
    (fold (i 0 (/ (size x) 2)) (last "NIL")
      (let* ((j (+ 1 (* i 2))) (name (get x j)) (b (lookup env name))
             (v (em-expr f env (at x (+ j 1)))))
        (cond ((and (found b) (> (size b) 1)) (en-local-store f b v))
              ((found b) (if (found (at f 6)) (em-two f "setcar" (get b 0) v)
                           (progn (em-set f (get b 0) v) v)))
              ((or (em-name? name) (em-escaped-symbol f name)) (em-call f "set" (two "" (node (em-ref f name)) (node v))))
              (else (em-reject f "setq")))))))
; Lower a single level of backquote. Evaluate unquotes in source order
; before linking the resulting list from the end.
(defun em-prefixed ((s str) (offset i64)) node
  (em-read s (node (decimal (skip s offset))) 0))
(defun em-template ((f node) (env node) (x node)) str
  (cond
    ((group? x)
     (let ((values (node "")) (tail (node "NIL")))
       (fold (i 0 (size x)) (k 0)
         (let* ((elem (at x i)) (s (tag elem)))
           (cond ((= s ".")
                  (if (= (+ i 2) (size x))
                    (set-tag! tail (em-template f env (at x (+ i 1))))
                    (progn (em-reject f "dotted-template") (progn0))))
                 ((and (> i 0) (= (get x (- i 1)) ".")) (progn0))
                 ((begins s ",@")
                  (push! values (one "append" (node (em-expr f env (em-prefixed s 2))))))
                 (else (push! values (one "cons" (node (em-template f env elem)))))) 0))
       (fold (j 0 (size values)) (v (tag tail))
         (let ((a (at values (- (- (size values) 1) j))))
           (em-two f (tag a) (get a 0) v)))))
    ((begins (tag x) ",") (em-expr f env (em-prefixed (tag x) 1)))
    ((or (= (peek (tag x) 0) 96) (and (begins (tag x) "[") (repl-contains (tag x) ",")))
     (em-reject f "nested-template"))
    (else (em-ref f (tag x)))))
(defun em-float-digits ((s str) (p node)) bool
  (let ((start (pos p)))
    (while (and (< (pos p) (bytes s)) (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
      (em-advance p 1))
    (> (pos p) start)))
; Negative numbers and ordinary symbol names can both start with a
; dash. Only admit the complete decimal spelling emitted by prin1.
(defun em-negative-float ((s str)) bool
  (let ((p (node "1")))
    (or (= s "-1.0e+INF")
        (and (begins s "-") (em-float-digits s p)
             (or (= (peek s (pos p)) 46) (= (peek s (pos p)) 101))
             (or (/= (peek s (pos p)) 46)
                 (progn (em-advance p 1) (em-float-digits s p)))
             (or (/= (peek s (pos p)) 101)
                 (progn
                   (em-advance p 1)
                   (when (or (= (peek s (pos p)) 43) (= (peek s (pos p)) 45)) (em-advance p 1))
                   (em-float-digits s p)))
             (= (pos p) (bytes s))))))
; Captured identifiers such as 5x5-grid are symbols, even when used
; as free variables. Leave the exponent marker to numeric literals.
(defun em-symbol-prefix ((s str)) bool
  (let ((p (node "0")))
    (while (and (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
      (em-advance p 1))
    (let ((dot (= (peek s 0) 46)))
      (when dot (em-advance p 1))
      (let ((ch (peek s (pos p))))
        (and (> (pos p) 0) (or dot (and (/= ch 69) (/= ch 101)))
             (or (and (>= ch 65) (<= ch 90)) (and (>= ch 97) (<= ch 122)) (= ch 95) (and (not dot) (= ch 45))))))))
(defun em-atom ((f node) (env node) (s str)) str
  (let ((b (lookup env s)) (first (peek s 0)))
    (cond ((and (found b) (> (size b) 1)) (en-local-read f b))
          ((found b) (if (found (at f 6)) (em-one f "car" (get b 0)) (em-save f (get b 0))))
          ((= s "nil") "NIL") ((= s "t") "TRUE")
          ((begins s "#'(") (em-lambda f env (em-read s (node "2") 0)))
          ((= first 96) (em-template f env (em-prefixed s 1)))
          ((or (= first 44) (= s ".")) (em-reject f "reader-expression"))
          ((= first 39) (em-ref f (slice s 1 (bytes s))))
          ((begins s "#'") (em-ref f (slice s 2 (bytes s))))
          ((and (en-mode f) (en-captured-mode)
                (or (= first 46) (and (>= first 48) (<= first 57))) (em-symbol-prefix s))
           (em-call f "symbol-value" (one "" (node (em-ref f s)))))
          ((or (= first 34) (= first 91) (= first 63) (= first 58) (= first 35)
               (integer? s) (and (>= first 48) (<= first 57)))
           (em-ref f s))
          ((and (= first 45) (em-negative-float s)) (em-ref f s))
          ((or (begins s "-.") (begins s "+.") (begins s ".")
               (and (or (= first 45) (= first 43)) (>= (peek s 1) 48) (<= (peek s 1) 57)))
           (em-reject f "numeric-literal"))
          ((or (em-name? s) (em-escaped-symbol f s)) (em-call f "symbol-value" (one "" (node (em-ref f s)))))
          (else (em-reject f "symbol")))))
(defun em-iteration ((f node) (env node) (x node)) str
  (let* ((spec (at x 1)) (counter (= (head x) "dotimes")) (inner (copy env)))
    (if (not (and (group? spec) (or (= (size spec) 2) (= (size spec) 3)))) (em-reject f "iteration")
      (let* ((limit (em-expr f env (at spec 1)))
             (cursor (em-save f (if counter (em-ref f "0") limit))))
        (em-line f "for(;;){")
        (let ((test (if counter (em-call f "<" (two "" (node cursor) (node limit))) cursor)))
          (em-line f (cat3 "if(!TRUTH(" test "))break;")))
        (em-poll f)
        (em-bind f inner (head spec) (if counter cursor (em-call f "car" (one "" (node cursor)))))
        (em-seq f inner x 2)
        (em-set f cursor (em-call f (if counter "1+" "cdr") (one "" (node cursor))))
        (em-line f "}")
        (if (= (size spec) 2) "NIL"
          (progn
            (when counter (em-bind f inner (head spec) cursor))
            (em-expr f (if counter inner env) (at spec 2))))))))
(defun em-update ((f node) (env node) (x node)) str
  (let* ((op (head x)) (place (at x (if (= op "push") 2 1))))
    (if (not (em-name? (tag place))) (em-reject f "generalized-place")
      (if (= op "pop")
        (let ((old (em-expr f env place)))
          (em-assign f env (iv-bin "setq" place (iv-binding "cdr" place)))
          (em-call f "car" (one "" (node old))))
        (let ((rhs (if (= op "push") (iv-bin "cons" (at x 1) place)
                     (iv-bin (if (= op "cl-incf") "+" "-") place (if (= (size x) 3) (at x 2) (iv-num 1))))))
          (em-assign f env (iv-bin "setq" place rhs)))))))
; Route exits through nested cleanups before propagating an error/throw.
; During a cleanup the pending exit is held in ordinary module handles.
(defun em-one ((f node) (op str) (arg1 str)) str
  (em-call f op (one "" (node arg1))))
(defun em-two ((f node) (op str) (arg1 str) (arg2 str)) str
  (em-call f op (two "" (node arg1) (node arg2))))
(defun em-handlers ((f node) (env node) (x node) (reason str) (key str) (data str) (dst str)) unit
  (em-line f (cat3 "if(" reason "==emacs_funcall_exit_signal){"))
  (let ((conditions (em-two f "get" key (em-ref f "error-conditions"))))
    (em-line f "do{")
    (fold (i 3 (size x)) (j 0)
      (let ((handler (at x i)) (inner (copy env)))
        (if (and (group? handler) (> (size handler) 0) (em-name? (head handler)))
          (let ((match (em-two f "memq" (em-ref f (head handler)) conditions)))
            (em-line f (cat3 "if(TRUTH(" match ")){"))
            (unless (= (get x 1) "nil") (em-bind f inner (get x 1) (em-two f "cons" key data)))
            (em-set f dst (em-seq f inner handler 1))
            (em-line f (cat reason "=0;break;}")))
          (progn (em-reject f "condition-clause") (progn0))) 0))
    (em-line f "}while(0);}")))
(defun em-protected ((f node) (env node) (x node)) str
  (let* ((op (head x)) (id (tag f)) (dst (em-save f "NIL")) (key (em-slot f)) (data (em-slot f))
         (outer (get f 5)) (reason (cat "reason" id)) (label (cat "cleanup" id))
         (catching (= op "catch")) (handlers (= op "condition-case")) (unwind (= op "unwind-protect"))
         (temp (= op "with-temp-buffer")) (position (= op "save-excursion"))
         (match (= op "save-match-data"))
         (old-match (if match (em-call f "match-data" (node "")) ""))
         (narrow (= op "save-restriction"))
         (limited (if narrow (em-call f "buffer-narrowed-p" (node "")) ""))
         (lo (if narrow (em-one f "copy-marker" (em-call f "point-min" (node ""))) ""))
         (hi (if narrow (em-two f "copy-marker" (em-call f "point-max" (node "")) "TRUE") ""))
         (buffer (not (or unwind catching handlers match)))
         (before (if buffer (em-call f "current-buffer" (node "")) ""))
         (marker (if position (em-call f "point-marker" (node "")) ""))
         (tag-value (if catching (em-expr f env (at x 1)) ""))
         (tmp (if temp (em-two f "generate-new-buffer" (em-ref f "\" *temp*\"") "TRUE") "")))
    (set-tag! (at f 5) (cat3 "goto " label ";"))
    (when temp (em-one f "set-buffer" tmp))
    (when (= op "with-current-buffer") (em-one f "set-buffer" (em-expr f env (at x 1))))
    (em-set f dst
      (cond (unwind (em-expr f env (at x 1)))
            (handlers (em-expr f env (at x 2)))
            (else (em-seq f env x (if (or catching (= op "with-current-buffer")) 2 1)))))
    (set-tag! (at f 5) outer)
    (em-line f (cat4 label ":;int " reason
      (cat4 "=e->non_local_exit_get(e,&" key ",&" (cat data ");e->non_local_exit_clear(e);"))))
    (cond
      (unwind (em-seq f env x 2) (progn0))
      (match (em-one f "set-match-data" old-match) (progn0))
      (handlers (em-handlers f env x reason key data dst))
      (catching
       (em-line f (cat4 "if(" reason "==emacs_funcall_exit_throw && e->eq(e,"
                  (cat4 key "," tag-value ")){")))
       (em-set f dst data) (em-line f (cat reason "=0;}")))
      (narrow
        (let ((after (em-call f "current-buffer" (node ""))))
          (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" before) ")){"))
          (em-one f "set-buffer" before)
          (em-call f "widen" (node ""))
          (em-line f (cat3 "if(TRUTH(" limited ")){"))
          (em-two f "narrow-to-region" lo hi) (em-line f "}")
          (em-one f "set-buffer" after)
          (em-line f "}")
          (em-two f "set-marker" lo "NIL") (em-two f "set-marker" hi "NIL") (progn0)))
      (else
        (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" before) ")){"))
        (em-one f "set-buffer" before)
        (when position (em-one f "goto-char" marker))
        (em-line f "}")
        (when position (em-two f "set-marker" marker "NIL"))
        (when temp
          (em-line f (cat3 "if(TRUTH(" (em-one f "buffer-live-p" tmp) ")){"))
          (em-one f "kill-buffer" tmp) (em-line f "}"))))
    (em-line f (cat4 "if(" reason "==emacs_funcall_exit_signal)e->non_local_exit_signal(e,"
                (cat4 key "," data ");")))
    (em-line f (cat4 "if(" reason "==emacs_funcall_exit_throw)e->non_local_exit_throw(e,"
                (cat4 key "," data ");")))
    (em-check f) dst))
(defun em-captures? ((x node)) bool
  (if (group? x)
    (fold (i 0 (size x)) (yes (= (head x) "lambda")) (or yes (em-captures? (at x i))))
    (begins (tag x) "#'(")))
; A closure and its creating function must see the very same bindings.
; The host owns the cons cells, so captured values survive the module call
; without keeping environment-local emacs_value handles in native memory.
(defun em-lambda ((f node) (env node) (x node)) str
  (let ((converted (and (en-mode f) (= (head x) "internal-make-closure"))))
    (if (or (and (not converted) (or (/= (head x) "lambda") (not (found (at f 6)))))
            (< (size x) (if converted 5 3))
            (not (or (group? (at x 1)) (= (get x 1) "nil")))
            (> (size env) 128)) (em-reject f "closure")
      (em-lambda-body f env x (if converted 4 2) false))))
(defun em-lambda-body ((f node) (env node) (x node) (start i64) (literal bool)) str
  (let* ((id (cat4 (get f 8) "_" (en-position f) "_l")) (child (em-frame id))
         (inner (node "")) (actuals (node "")))
    (fold (i 1 5) (j 0) (set-at! child i (at f i)) 0)
    (when (en-mode f)
      (en-attach child (at f 9) (get f 10))
      (set-at! child 15 (at f 15))
      (set-at! child 12 (at f 12)))
    (set-tag! (at child 6) "cells")
    (fold (i 0 (size env)) (j 0)
      (let ((b (copy (at env i))))
        (set-at! b 0 (node (cat3 "a[" (decimal i) "]"))) (push! inner b) 0))
    (let* ((ps (em-params child inner (at x 1))) (spec (at x start))
           (converted (and (en-mode f) (en-captured-mode) (= (head x) "internal-make-closure")))
           (command (and converted (= (head spec) "interactive")))
           (v (em-seq child inner x (if command (+ 1 start) start))))
      (when command
        (cond
          ((= (size spec) 1) (put ps "nil"))
          ((/= (size spec) 2) (em-reject f "closure-interactive") (progn0))
          ((group? (at spec 1))
           ; Resolve the argument thunk before assigning the command slot.
           (put ps "") (put ps "nil") (put ps "")
           (put ps (en-interactive child (at spec 1))))
          ((or (= (get spec 1) "nil") (begins (get spec 1) "\""))
           (put ps (get spec 1)))
          (else (em-reject f "closure-interactive") (progn0))))
      (when (and converted (begins (get x 3) "\""))
        (when (= (size ps) 2) (put ps ""))
        (when (= (size ps) 3) (put ps "nil") (put ps ""))
        (set-at! ps 3 (at x 3)))
      (em-line child (cat3 "return " v ";"))
      (unless (en-mode f) (put (at f 7) (em-emit-fn child id)))
      (let ((fn (if (en-mode f)
                  (if literal
                    (progn (em-advance (at f 14) 1) (en-lambda child ps))
                    (em-save f (en-lambda child ps)))
                  (em-value f (cat4 "e->make_function(e," (get ps 0) ","
                       (cat4 (get ps 1) ",f" id ",NULL,k)"))))))
        (let ((documented (and converted (iv-arity (at x 3) ":lispect-doc" 2))))
          (if (and (= (size env) 0) (not documented)) fn
            (progn (put actuals fn)
              (when documented
                (put actuals (tag env))
                (put actuals (em-ref f (iv-text (at x 1))))
                (put actuals (em-ref f (iv-text (at (at x 3) 2)))))
              (each env (lambda ((b node)) unit (put actuals (get b 0))))
              (em-call f (cond (documented "lispect--documented")
                               ((and (en-mode f) (en-captured-mode)) "lispect--partial")
                               (else "apply-partially")) actuals))))))))
; cconv already boxes mutable variables. Pass the actual Lisp values,
; in order, as the hidden prefix of the native function's argument list.
(defun em-closure ((f node) (env node) (x node)) str
  (let ((captured (node "")))
    (if (not (and (>= (size x) 5)
                  (or (= (get x 3) "nil")
                      (and (en-captured-mode) (iv-arity (at x 3) ":lispect-doc" 2))
                      (and (en-captured-mode) (= (size (at x 2)) 0) (begins (get x 3) "\"")))
                  (or (group? (at x 2)) (= (get x 2) "nil")) (<= (size (at x 2)) 128)))
      (em-reject f "closure-layout")
      (progn
        (each (at x 2) (lambda ((expr node)) unit
          (push! captured (one "#closed" (node (em-save f (em-expr f env expr)))))))
        ; cconv evaluates the documentation in the enclosing scope,
        ; after the captures. Keep it separate from the indexed prefix.
        (when (iv-arity (at x 3) ":lispect-doc" 2)
          (set-tag! captured (em-save f (em-expr f env (at (at x 3) 1)))))
        (em-lambda f captured x)))))
(defun em-closed-ref ((f node) (env node) (x node)) str
  (if (not (and (= (size x) 2) (integer? (get x 1)))) (em-reject f "closure-index")
    (let ((i (pos (at x 1))))
      (if (and (>= i 0) (< i (size env)) (= (get env i) "#closed"))
        (em-save f (get (at env i) 0)) (em-reject f "closure-index")))))
(defun em-pattern ((f node) (env node) (test node) (val str)) str
  (let ((s (tag test)))
    (cond ((or (= s "_") (= s "t")) "TRUE")
          ((and (= (peek s 0) 96) (not (repl-contains s ",")))
           (em-two f "equal" val (em-ref f (slice s 1 (bytes s)))))
          ((or (begins s "'") (begins s "\"") (begins s ":") (integer? s))
           (em-two f "equal" val (em-atom f (node "") s)))
          ((and (iv-arity test "pred" 1) (em-name? (get test 1))) (em-one f (get test 1) val))
          ((iv-arity test "guard" 1) (em-expr f env (at test 1)))
          ((= (head test) "or")
           (let ((dst (em-save f "NIL")))
             (em-line f "do{")
             (fold (i 1 (size test)) (k 0)
               (em-set f dst (em-pattern f env (at test i) val))
               (em-line f (cat3 "if(TRUTH(" dst "))break;")) 0)
             (em-line f "}while(0);") dst))
          (else (em-reject f "pcase-pattern")))))
(defun em-pcase ((f node) (env node) (x node)) str
  (let ((v (em-expr f env (at x 1))) (dst (em-save f "NIL")))
    (em-line f "do{")
    (fold (i 2 (size x)) (k 0)
      (let ((cl (at x i)))
        (if (and (group? cl) (> (size cl) 0))
          (let ((pass (em-pattern f env (at cl 0) v)))
            (em-line f (cat3 "if(TRUTH(" pass ")){"))
            (em-set f dst (em-seq f env cl 1)) (em-line f "break;}"))
          (progn (em-reject f "pcase-clause") (progn0))) 0))
    (em-line f "}while(0);") dst))
(defun em-expr ((f node) (env node) (x node)) str
  (cond ((found (at f 4)) "NIL")
        ((and (en-mode f) (group? x) (= (size (lookup (at (at f 9) 6) (head x))) 2))
         (en-expanded f env x (lookup (at (at f 9) 6) (head x))))
        ((and (en-mode f) (en-projection? x) (iv-arity (at x 1) "cons" 2)
              (en-primitive? f (head x)) (en-primitive? f "cons"))
         (en-immediate-pair f env x))
        ((and (en-mode f) (en-prefix? x)) (en-prefix f env x))
        ((and (en-mode f) (en-scalar-op (head x)) (> (size x) 1)
              (or (group? (at x 1)) (and (> (size x) 2) (group? (at x 2)))))
         (en-inline f env x))
        (else (em-plain f env x))))
(defun em-plain ((f node) (env node) (x node)) str
  (let ((op (head x)) (n (size x)))
    (cond
      ((found (at f 4)) "NIL")
      ((em-frame-full f) (em-reject f "frame-size"))
      ((not (group? x)) (em-atom f env (tag x)))
      ((= n 0) "NIL")
      ((and (en-mode f) (en-library-mode) (= op ":lispect-init")) (en-init f env x))
      ((and (en-mode f) (en-library-mode) (= op ":lispect-flow")) (en-init-flow f env x))
      ((and (en-mode f) (en-captured-mode) (= op ":lispect-function-pair"))
       (en-function-pair f x))
      ((and (en-mode f) (en-captured-mode) (= op ":lispect-catch-tag"))
       ; Older staged units have just the slot, without the source name.
       (if (and (or (= n 2) (and (= n 3) (begins (get x 2) "\"")))
                (integer? (get x 1)) (>= (pos (at x 1)) 0))
         (let* ((key (cat "#:lispect-catch-" (get x 1))) (ref (em-ref f key))
                (entry (lookup (at f 1) key)))
           (when (= n 3)
             (if (= (size entry) 1) (put entry (get x 2))
               (unless (= (get entry 1) (get x 2)) (em-reject f "catch-tag-name"))))
           ref)
         (em-reject f "catch-tag")))
      ((and (en-mode f) (= op "internal-make-closure")) (em-closure f env x))
      ((and (en-mode f) (= op "internal-get-closed-var")) (em-closed-ref f env x))
      ((= op "lambda") (em-lambda f env x))
      ((and (iv-arity x "function" 1) (group? (at x 1))) (em-lambda f env (at x 1)))
      ((or (iv-arity x "quote" 1) (and (iv-arity x "function" 1) (not (group? (at x 1)))))
       (em-ref f (iv-text (at x 1))))
      ((= op "progn") (em-seq f env x 1))
      ((and (= op "prog1") (> n 1))
       (let ((v (em-expr f env (at x 1)))) (em-seq f env x 2) v))
      ((or (and (= op "if") (>= n 3)) (and (or (= op "when") (= op "unless")) (>= n 2)))
       (em-if f env x))
      ((or (= op "and") (= op "or")) (em-logic f env x))
      ((= op "cond") (em-cond f env x))
      ((and (= op "pcase") (> n 1)) (em-pcase f env x))
      ((and (en-mode f) (en-captured-mode)
            (or (= op ":lispect-dlet") (= op ":lispect-dlet*")) (>= n 2) (group? (at x 1)))
       (en-locals f env x))
      ; The Emacs printer writes empty binding lists as nil.
      ((and (or (= op "let") (= op "let*")) (>= n 2) (= (get x 1) "nil"))
       (em-seq f env x 2))
      ((and (or (= op "let") (= op "let*")) (>= n 2) (group? (at x 1)))
       (if (en-mode f) (en-owned-let f env x) (em-locals f env x)))
      ((and (en-mode f) (or (= op "ignore-errors") (= op "ignore-error")))
       (en-ignore f env x))
      ((= op "setq") (em-assign f env x))
      ((and (en-mode f) (or (= op "pcase-let") (= op "pcase-let*"))
            (>= n 2) (group? (at x 1))) (en-pcase-let f env x))
      ((and (en-mode f) (= op "cl-loop") (>= n 7)) (en-loop f env x))
      ((and (en-mode f)
            (or (iv-arity x "setf" 2) (and (iv-arity x "pop" 1) (group? (at x 1)))
                (and (iv-arity x "push" 2) (group? (at x 2)))
                (and (or (= op "cl-incf") (= op "cl-decf")) (or (= n 2) (= n 3)) (group? (at x 1)))))
       (en-setf f env x))
      ((and (en-mode f) (= (head (at x 0)) "lambda"))
       (em-expr f env (fold (i 0 n) (y (one "(" (node "funcall"))) (add y (at x i)))))
      ((and (or (= op "dolist") (= op "dotimes")) (>= n 2)) (em-iteration f env x))
      ((or (iv-arity x "push" 2) (iv-arity x "pop" 1)
           (and (or (= op "cl-incf") (= op "cl-decf")) (or (= n 2) (= n 3)))) (em-update f env x))
      ((and (= op "while") (>= n 2))
       (when (en-mode f) (en-batch f env x))
       (em-line f "for(;;){")
       (let ((test (em-expr f env (at x 1))))
         (em-line f (cat3 "if(!TRUTH(" test "))break;"))
         (em-poll f)
         (em-seq f env x 2) (em-line f "}") "NIL"))
      ((or (and (>= n 2) (or (= op "unwind-protect") (= op "catch") (= op "with-current-buffer")))
           (and (>= n 3) (= op "condition-case")) (= op "save-current-buffer") (= op "save-excursion")
           (= op "save-restriction") (= op "save-match-data") (= op "with-temp-buffer"))
       (if (en-mode f) (en-protect f env x) (em-protected f env x)))
      ((or (= op "lambda") (= op "function")
           (= op "pcase") (= op "pcase-let") (= op "pcase-let*")
           (= op "cl-loop") (= op "cl-labels") (= op "cl-flet") (= op "defvar")
           (= op "defconst") (= op "declare") (= op "interactive"))
       (em-reject f op))
      ((or (> n 160) (not (or (em-name? op) (em-escaped-name f (at x 0)))))
       (em-reject f "computed-call"))
      ((and (en-mode f) (found (lookup (at (at f 9) 10) op)))
       (en-private-call f env x (lookup (at (at f 9) 10) op)))
      (else (let ((args (node "")))
              (fold (i 1 n) (k 0) (put args (em-expr f env (at x i))) 0)
              (em-call f op args))))))
; Required, optional and rest arguments enter the same lexical environment.
(defun em-params ((f node) (env node) (ps node)) node
  (let ((lo (iv-num (size env))) (hi (iv-num (size env))) (mode (node "required")))
    (each ps (lambda ((p node)) unit
      (cond
        ((and (= (tag p) "&optional") (= (tag mode) "required")) (set-tag! mode "optional"))
        ((and (= (tag p) "&rest") (/= (tag mode) "done")) (set-tag! mode "rest"))
        ((= (tag mode) "rest")
         (let ((v (em-value f (cat4 (if (en-mode f) "R(1125,V(*)(I,V*))(" "e->funcall(e,")
                 (if (en-mode f) "" (cat (em-ref f "list") ",")) "n>" (cat4 (tag hi)
                 (cat3 "?n-" (tag hi) ":0,n>") (tag hi) (cat3 "?a+" (tag hi) ":NULL)"))))))
           (em-bind f env (tag p) v) (set-tag! mode "done") (set-tag! hi "emacs_variadic_function")))
        ((= (tag mode) "done") (em-reject f "rest") (progn0))
        (else
          (em-bind f env (tag p) (cat4 "n>" (tag hi) "?a[" (cat (tag hi) "]:NIL")))
          (when (= (tag mode) "required") (em-advance lo 1))
          (em-advance hi 1)))))
    (when (= (tag mode) "rest") (em-reject f "rest"))
    (two "" lo hi)))
(defun em-function ((form node) (f node)) node
  (let* ((ps (at form 2)) (env (node "")) (arity-pair (em-params f env ps))
         (doc (and (> (size form) 4) (begins (get form 3) "\"")))
         (start (node (if doc "4" "3"))) (interactive (node "")) (modes (node "")) (computed (node "")))
    ; Escaped names enter the Lisp reader as relocations, never C identifiers.
    (unless (and (group? ps)
                 (or (em-name? (get form 1)) (em-escaped-name f (at form 1))))
      (em-reject f "signature"))
    (while (and (< (pos start) (size form)) (= (head (at form (pos start))) "declare"))
      (when (en-mode f) (en-declaration f (at form (pos start))))
      (em-advance start 1))
    (when (and (< (pos start) (size form)) (= (head (at form (pos start))) "interactive"))
      (let ((it (at form (pos start))))
        (cond ((= (size it) 1) (set-tag! interactive "nil"))
              (else
               (if (and (en-mode f) (iv-arity (at it 1) "lispect--compute-args" 1))
                 (set-tag! computed (en-interactive f (at (at it 1) 1)))
                 (set-tag! interactive (iv-text (at it 1))))
               (when (> (size it) 2)
                 (set-tag! modes (iv-text (fold (i 2 (size it)) (xs (node "(")) (add xs (at it i)))))))))
      (em-advance start 1))
    (let ((value (if (en-mode f) (en-body f env form (pos start) arity-pair)
                   (em-seq f env form (pos start)))))
      (em-line f (cat3 "return " value ";")))
    (push! arity-pair interactive)
    (put arity-pair (if doc (get form 3) "nil")) (push! arity-pair modes)
    (when (found computed) (push! arity-pair computed))
    arity-pair))

; Emit the module ABI and a per-file constant pool. Pool values are global
; references, argument and temporary handles live in the Emacs call frame.
(defun em-header () str
  "#include <emacs-module.h>
#include <string.h>
typedef emacs_value V;
typedef emacs_env E;
#define TRUTH(x) e->is_not_nil(e,x)
int plugin_is_GPL_compatible;
static V NIL, TRUE, shorthand_reader;
#define BAD() (e->non_local_exit_check(e)!=emacs_funcall_exit_return)
#define CHECK() do{if(BAD())return NIL;}while(0)
static V call(E*e,const char*op,int n,V*args){
  V fn=e->intern(e,op); CHECK();
  return e->funcall(e,fn,n,args);
}
static V read_one(E*e,const char*s){
  V text=e->make_string(e,s,strlen(s)); CHECK();
  if(shorthand_reader)return e->funcall(e,shorthand_reader,1,&text);
  return call(e,\"read\",1,&text);
}
static V host(E*e,const char*s,V lexical){
  V form=read_one(e,s); CHECK();
  return call(e,\"eval\",2,(V[]){form,lexical});
}
static int pred(E*e,const char*s,V v){
  V r=call(e,s,1,&v);
  return !BAD() && e->is_not_nil(e,r);
}
typedef struct {
  const char *source, *name, *doc, *interactive, *modes;
  int macro;
  emacs_function fn;
  ptrdiff_t lo,hi;
  const char **literals;
  V *pool;
  const int *checks;
} Entry;
static int install(E*e, const Entry*d, int strict, V lexical){
  if(d->fn){
    int ok=1;
    for(int j=0;d->literals[j];++j){
      V val=read_one(e,d->literals[j]); if(BAD())return 1;
      d->pool[j]=val;
      if((d->checks[j]&1) && (pred(e,\"macrop\",val)||pred(e,\"special-form-p\",val)))ok=0;
      if(BAD())return 1;
      if((d->checks[j]&2) && pred(e,\"special-variable-p\",val))ok=0;
      if(BAD())return 1;
    }
    if(ok){
      for(int j=0;d->literals[j];++j){
        d->pool[j]=e->make_global_ref(e,d->pool[j]); if(BAD())return 1;
      }
      if(!d->name){
        d->fn(e,0,NULL,d->pool);
        return BAD();
      }
      V fn=e->make_function(e,d->lo,d->hi,d->fn,NULL,d->pool);
      if(BAD())return 1;
      if(d->interactive){
        V spec=read_one(e,d->interactive); if(BAD())return 1;
        e->make_interactive(e,fn,spec); if(BAD())return 1;
      }
      V name=read_one(e,d->name); if(BAD())return 1;
      V doc=read_one(e,d->doc); if(BAD())return 1;
      if(d->macro){
        V marker=e->intern(e,\"macro\"); if(BAD())return 1;
        fn=call(e,\"cons\",2,(V[]){marker,fn}); if(BAD())return 1;
      }
      call(e,\"defalias\",3,(V[]){name,fn,doc});
      if(BAD())return 1;
      if(d->modes){
        V modes=read_one(e,d->modes); if(BAD())return 1;
        V prop=e->intern(e,\"command-modes\"); if(BAD())return 1;
        call(e,\"put\",3,(V[]){name,prop,modes});
      }
      return BAD();
    }
  }
  if(strict)return 2;
  host(e,d->source,lexical);
  return BAD();
}
")
(defun em-shorthand-pairs ((src str)) str
  (let* ((p (node "0")) (prefix ";; read-symbol-shorthands: ")
         (n (bytes prefix)) (text (slice src (dt-max 0 (- (bytes src) 4096)) (bytes src))))
    (while (and (<= (+ (pos p) n) (bytes text))
                (not (and (or (= (pos p) 0) (= (byte-at text (- (pos p) 1)) 10))
                          (= (slice text (pos p) (+ (pos p) n)) prefix))))
      (em-advance p 1))
    (if (> (+ (pos p) n) (bytes text)) ""
      (let* ((start (+ (pos p) n)) (raw (slice text start (scan text start true)))
             (pairs (read-all raw)))
        (require (and (= (size pairs) 1) (group? (at pairs 0))) "invalid shorthands")
        (each (at pairs 0) (lambda ((pair node)) unit
          (require (and (group? pair) (= (size pair) 3) (= (get pair 0) "\"") (= (get pair 1) ".")
                        (= (get pair 2) "\"")) "invalid shorthand pair")))
        (repl-source pairs)))))
(defun em-shorthands ((src str)) str
  (let ((pairs (em-shorthand-pairs src)))
    (if (= pairs "") ""
      (cat3 "shorthand_reader=read_one(e,"
        (em-string (cat3 "(lambda (text) (let ((read-symbol-shorthands '" pairs ")) (read text)))"))
        "); if(BAD())return 1;\n"))))
(defun em-loader ((strict bool) (lexical bool) (reader str)) str
  (cat4 (cat3 "int emacs_module_init(struct emacs_runtime *r){
  if(r->size < sizeof(*r))return 1;
  E*e=r->get_environment(r);
  if(e->size<sizeof(struct emacs_env_28))return 1;
  NIL=e->make_global_ref(e,e->intern(e,\"nil\"));
  TRUE=e->make_global_ref(e,e->intern(e,\"t\"));
  if(BAD())return 1;
  " reader "for(const Entry*d=entries;d->source;++d){
    int status=install(e,d,") (if strict "1," "0,") (if lexical "TRUE" "NIL")
  ");
    if(status)return status;
  }
  return 0;
}
"))
(defun em-emit-fn ((f node) (id str)) str
  (cat (join (at f 7) "")
    (cat4 (cat4 "static V f" id "(E*e,ptrdiff_t n,V*a,void*data){V*k=data; V v[" (decimal (+ 1 (pos f))))
          "];\n" (join (at f 0) "\n") "\n}\n")))
(defun em-table ((f node) (form node) (id str) (ps node)) str
  (let ((lits (node "")) (flags (node "")))
    (each (at f 1) (lambda ((k node)) unit
      (put lits (em-string (tag k)))
      (put flags (decimal (+ (if (found (lookup (at f 2) (tag k))) 1 0)
                             (if (found (lookup (at f 3) (tag k))) 2 0))))))
    (put lits "NULL") (put flags "0")
    (let ((fields (node "")))
      (put fields (if (em-directive? (head form)) "NULL" (em-string (get form 1))))
      (put fields (em-string (get ps 3)))
      (put fields (if (= (get ps 2) "") "NULL" (em-string (get ps 2))))
      (put fields (if (or (< (size ps) 5) (= (get ps 4) "")) "NULL" (em-string (get ps 4))))
      (put fields (if (= (head form) "defmacro") "1" "0"))
      (put fields (cat "f" id)) (put fields (get ps 0)) (put fields (get ps 1))
      (put fields (cat3 "(const char*[]){" (join lits ",") "}"))
      (put fields (cat3 "(V[" (decimal (size lits)) "]){0}"))
      (put fields (cat3 "(const int[]){" (join flags ",") "}"))
      (join fields ","))))
(defun em-lexical ((s str)) bool
  (let* ((head-line (slice s 0 (scan s 0 true))) (parts (node "")))
    (fold (i 0 (bytes head-line)) (n 0)
      (when (> (byte-at head-line i) 32) (put parts (slice head-line i (+ 1 i)))) 0)
    (repl-contains (join parts "") "lexical-binding:t")))
(defun em-directive? ((op str)) bool
  (or (= op "provide") (= op "require") (= op "put") (= op "add-hook")
      (= op "autoload") (= op "defalias") (= op "define-key") (= op "setq")
      (= op "custom-autoload") (= op "register-definition-prefixes")
      (= op "make-obsolete") (= op "make-obsolete-variable")))
(defun em-top ((x node) (f node)) node
  (let ((v (em-expr f (node "") x)))
    (em-line f (cat3 "return " v ";"))
    (add (add (two "" (node "0") (node "0")) (node "")) (node "nil"))))
(defun em-unit ((s str) (stats node) (strict bool) (report bool)) str
  (let* ((forms (em-input-forms s)) (lexical (em-lexical (tag forms))) (defs (node "")) (entries (node ""))
         (total (node "0")) (native (node "0")) (direct (node "0")))
    (each forms (lambda ((entry node)) unit
      (let* ((x (at entry 0)) (id (decimal (size entries))) (f (em-frame id))
             (fun (and (= (head x) "defun") (>= (size x) 4)))
             (extra (and (or (= (head x) "defmacro") (= (head x) "defsubst")) (>= (size x) 4)))
             (ps (progn
                   (when (em-captures? x) (set-tag! (at f 6) "cells"))
                   (cond ((and lexical (or fun extra)) (em-function x f))
                       ((and lexical (em-directive? (head x))) (em-top x f))
                       (else (node "")))))
             (ok (and (> (size ps) 0) (not (found (at f 4))))))
        (when fun
          (em-advance total 1)
          (when report (print (cat4 (if ok "candidate" "host") "\t" (get x 1)
                              (cat "\t" (if lexical (get f 4) "dynamic-binding"))))))
        (when ok (em-advance (if fun native direct) 1) (push! defs (node (if report "" (em-emit-fn f id)))))
        (when strict (require ok (cat "E_EMACS: host form required: " (if fun (get x 1) (head x)))))
        (put entries (if report "" (cat4 "{" (em-string (tag entry))
                    (if ok (cat "," (em-table f x id ps)) "") "},"))))))
    (put stats (decimal (size entries))) (put stats (tag total)) (put stats (tag native))
    (put stats (decimal (- (pos total) (pos native))))
    (put stats (decimal (- (- (size entries) (pos total)) (pos direct)))) (put stats (tag direct))
    (cat4 (em-header) (join defs "") (cat3 "static const Entry entries[]={\n" (join entries "\n") "\n{0}};\n")
      (em-loader strict lexical (em-shorthands (tag forms))))))
(defun em-build ((source str) (output str) (include str) (code str) (opt str)) unit
  (require (and (/= output source) (dialect-suffix output ".dylib")) "expected distinct .dylib output")
  (let ((cmd (node "clang")))
    (put cmd "-arch") (put cmd "arm64") (put cmd "-std=c11") (put cmd "-dynamiclib")
    (put cmd opt) (put cmd "-I") (put cmd include)
    (put cmd "-x") (put cmd "c") (put cmd "-") (put cmd "-o") (put cmd output)
    (let ((r (run-process cmd code)))
      (console "stderr" (get r 1))
      (require (= (tag r) "0") "E_EMACS: module build failed"))))
(defun em-main () unit
  (require (>= (argc) 2) "usage: lispect-emacs report|emit|build|mixed FILE.el [OUT.dylib INCLUDE [-O0]]")
  (let* ((op (arg 0)) (src (arg 1)) (stats (node "")) (report (= op "report")))
    (diagnostic-at src 0 false)
    (let ((code (em-unit (read-file src) stats (= op "build") report)))
      (cond ((= op "emit") (write code))
            (report (print (join stats "\t")))
            (else
              (require (and (or (= op "build") (= op "mixed")) (>= (argc) 4)) "bad module command")
              (em-build src (arg 2) (arg 3) code (if (and (= (argc) 5) (= (arg 4) "-O0")) "-O0" "-O2"))
              (print (cat3 src "\t" (join stats "\t"))))))))
(defun em-cli () unit
  (let ((op (if (> (argc) 0) (arg 0) "")))
    (cond
      ((and (= (argc) 2) (= op "check-config")) (en-check-config (read-file (arg 1))))
      ((and (= (argc) 2) (= op "extract-preloads"))
       (print (em-select-preloads (read-file (cat (arg 1) "/functions.el"))
                                  (read-file (cat (arg 1) "/selected.sexp")))))
      ((and (= (argc) 2) (or (= op "extract-editor") (= op "extract-editor-ir")))
       (let ((text (em-editor-program (arg 1))))
         (write (if (= op "extract-editor-ir") (em-ir-convert text true) text))))
      ((and (= (argc) 2) (= op "lower-init")) (em-init-main))
      ((or (= op "emit-lispect") (= op "project-elisp")) (em-ir-main))
      ((and (> (argc) 0) (en-check-mode)) (en-check-main))
      ((or (= op "eln-batch") (= op "eln-library-batch")) (en-batch-files))
      ((and (or (= (argc) 2) (= (argc) 3)) (= op "abi-profile"))
       (let* ((profile (en-query-target (arg 1))) (id (en-abi-id profile)))
         (when (= (argc) 3)
           (require (= (arg 2) (cat "31_1_90-" id)) "E_ABI: pending ELNs belong to a different bootstrap"))
         (write profile)))
      ((= op "abi") (print (en-abi-id (en-probe (en-target)))))
      ((or (= op "eln") (= op "eln-strict") (= op "eln-preload") (= op "eln-library")
           (= op "emit-eln") (= op "report-eln")) (en-main))
      (else (em-main)))))
(em-cli)
