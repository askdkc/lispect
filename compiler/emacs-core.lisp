; Scalar C / Objective-C frontend for the Emacs core experiment.
; Parse only an extracted routine. Reject every unrecognized token or
; statement. All ABI bindings are explicit; no inferred pointer offsets.
(defun cc-find ((s str) (needle str) (start i64)) i64
  ; C and Objective-C source offsets stay unboxed. Reject most candidates
  ; at the first and last bytes without constructing a substring.
  (decreases (- (bytes s) start))
  (let ((n (bytes needle)))
    (cond ((or (< start 0) (> start (- (bytes s) n)))
           (error (cat "core: missing source pattern: " needle)) 0)
          ((= n 0) start)
          ((and (= (byte-at s start) (byte-at needle 0))
                (or (= n 1)
                    (and (= (byte-at s (+ start (- n 1))) (byte-at needle (- n 1)))
                         (or (= n 2) (= (slice s start (+ start n)) needle))))) start)
          (else (cc-find s needle (+ start 1))))))
(defun cc-between ((s str) (left str) (right str)) str
  (let ((a (+ (cc-find s left 0) (bytes left)))) (slice s a (cc-find s right a))))
(defun cc-replace ((s str) (from str) (to str)) str
  (let ((a (cc-find s from 0))) (cat3 (slice s 0 a) to (slice s (+ a (bytes from)) (bytes s)))))
(defun cc-word ((b i64)) bool
  (or (= b 95) (and (>= b 48) (<= b 57)) (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))
(defun cc-pair ((s str)) bool
  (or (= s "<<") (= s ">>") (= s "&&") (= s "||") (= s "==") (= s "!=")
      (= s "<=") (= s ">=") (= s "&=") (= s "|=") (= s "+=") (= s "-=")))
(defun cc-tokens ((s str)) node
  (let ((out (node "0")) (p (node "0")))
    (while (< (pos p) (bytes s))
      (let* ((i (pos p)) (b (peek s i)) (pair (if (< (+ i 1) (bytes s)) (slice s i (+ i 2)) "")))
        (cond ((<= b 32) (move p (+ i 1)))
              ((= pair "/*") (move p (+ 2 (cc-find s "*/" (+ i 2)))))
              ((= pair "//") (move p (scan s i true)))
              ((cc-word b)
               (while (cc-word (peek s (pos p))) (move p (+ 1 (pos p))))
               (put out (slice s i (pos p))))
              ((= b 39)
               (require (and (= (peek s (+ i 2)) 39) (/= (peek s (+ i 1)) 92)) "core: character literal")
               (put out (decimal (byte-at s (+ i 1)))) (move p (+ i 3)))
              ((cc-pair pair) (put out pair) (move p (+ i 2)))
              (else (put out (slice s i (+ i 1))) (move p (+ i 1)))))) out))
(defun cc-look ((p node)) str (if (< (pos p) (size p)) (get p (pos p)) ""))
(defun cc-take ((p node)) str
  (let ((s (cc-look p))) (require (/= s "") "core: unexpected end") (move p (+ 1 (pos p))) s))
(defun cc-eat ((p node) (s str)) bool
  (if (= (cc-look p) s) (progn (cc-take p) true) false))
(defun cc-expect ((p node) (s str)) unit
  (require (cc-eat p s) (cat4 "core: expected " s " near " (cc-look p))))
(defun cc-number ((s str)) i64
  (let* ((t (lower s)) (hex (begins t "0x")) (base (if hex 16 (if (begins t "0") 8 10))))
    (fold (i (if hex 2 0) (bytes s)) (v 0)
      (let* ((b (byte-at t i)) (digit (if (and (>= b 48) (<= b 57)) (- b 48)
                    (if (and (>= b 97) (<= b 102)) (- b 87) -1))))
        (require (and (>= digit 0) (< digit base) (<= v (/ (- 9223372036854775807 digit) base))) "core: invalid integer")
        (+ (* v base) digit)))))
(defun cc-rank ((op str)) i64
  (cond ((= op "||") 1) ((= op "&&") 2) ((= op "|") 3) ((= op "^") 4) ((= op "&") 5)
        ((or (= op "==") (= op "!=")) 6) ((iv-compare? op) 7)
        ((or (= op "<<") (= op ">>")) 8) ((or (= op "+") (= op "-")) 9)
        ((or (= op "*") (= op "/") (= op "%")) 10) (else 0)))
(defun cc-op ((op str)) str
  (cond ((= op "|") "logior") ((= op "&") "logand") ((= op "^") "logxor")
        ((= op "<<") "shl") ((= op ">>") "shr") ((= op "==") "=")
        ((= op "!=") "/=") ((= op "%") "rem") (else op)))
(defun cc-truth ((x node)) node (iv-bin "/=" x (iv-num 0)))
(defun cc-int ((test node)) node (iv-if test (iv-num 1) (iv-num 0)))
(defun cc-bin ((op str) (x node) (y node)) node
  (cond ((= op "&&") (cc-int (iv-bin "and" (cc-truth x) (cc-truth y))))
        ((= op "||") (cc-int (iv-bin "or" (cc-truth x) (cc-truth y))))
        ((or (iv-compare? op) (= op "==") (= op "!=")) (cc-int (iv-bin (cc-op op) x y)))
        (else (iv-bin (cc-op op) x y))))
(defun cc-primary ((p node) (env node)) node
  (let* ((s (cc-take p)) (b (peek s 0)))
    (cond
      ((= s "(") (let ((v (cc-expr p env 1))) (cc-expect p ")") v))
      ((= s "~") (iv-bin "logxor" (cc-primary p env) (iv-num -1)))
      ((= s "!") (cc-int (iv-bin "=" (cc-primary p env) (iv-num 0))))
      ((= s "-") (iv-bin "-" (iv-num 0) (cc-primary p env)))
      ((and (>= b 48) (<= b 57)) (iv-num (cc-number s)))
      ((or (= s "nil") (= s "NO") (= s "false")) (iv-num 0))
      ((or (= s "YES") (= s "true")) (iv-num 1))
      ((and (= s "ASCII_CHAR_P") (cc-eat p "("))
       (let ((a (cc-expr p env 1))) (cc-expect p ")") (iv-binding "lp_ascii" a)))
      ((and (= (cc-look p) "(") (found (lookup env (cat ".call." s))))
       (let* ((fn (lookup env (cat ".call." s))) (call (one "(" (at fn 0))))
         (require (not (found (lookup env s))) "core: shadowed callee")
         (cc-expect p "(")
         (unless (cc-eat p ")")
           (push! call (cc-expr p env 1))
           (while (cc-eat p ",") (push! call (cc-expr p env 1)))
           (cc-expect p ")"))
         (arity call (pos (at fn 1)))
         call))
      ((= s "[")
       (let* ((receiver (cc-primary p env)) (selector (cc-take p))
              (binding (lookup env (cat3 (tag receiver) "." selector))))
         (cc-expect p "]")
         (require (found binding) (cat "core: unsupported selector " selector)) (at binding 0)))
      (else
       (let ((ref (lookup env s)))
         (require (found ref) (cat "core: unknown identifier " s))
         (at ref 0))))))
(defun cc-expr ((p node) (env node) (level i64)) node
  (let ((v (one "" (cc-primary p env))))
    (while (>= (cc-rank (cc-look p)) level)
      (let* ((op (cc-take p)) (rhs (cc-expr p env (+ (cc-rank op) 1))))
        (set-at! v 0 (cc-bin op (at v 0) rhs))))
    (if (and (= level 1) (cc-eat p "?"))
      (let ((yes (cc-expr p env 1)))
        (cc-expect p ":") (iv-if (cc-truth (at v 0)) yes (cc-expr p env 1))) (at v 0))))
(defun cc-rhs ((p node) (env node) (name str)) node
  (let ((op (cc-take p)) (v (cc-expr p env 1)))
    (cc-expect p ";")
    (if (= op "=") v
      (let ((prev (lookup env name)))
        (require (and (found prev) (or (= op "|=") (= op "&=") (= op "+=") (= op "-="))) "core: assignment")
        (cc-bin (slice op 0 1) (at prev 0) v)))))
; A statement sequence is a continuation. Each branch gets its own
; immutable environment so a write in one branch cannot affect the other.
(defun cc-stmt ((p node)) node
  (cond
    ((cc-eat p "{")
     (let ((body (node "block")))
       (while (not (cc-eat p "}")) (push! body (cc-stmt p))) body))
    ((cc-eat p "if")
     (cc-expect p "(")
     (let ((test (node "0")) (depth (node "1")))
       (while (> (pos depth) 0)
         (let ((s (cc-take p)))
           (when (= s "(") (move depth (+ 1 (pos depth))))
           (when (= s ")") (move depth (- (pos depth) 1)))
           (when (> (pos depth) 0) (put test s))))
       (let ((yes (cc-stmt p)))
         (add (two "branch" test yes) (if (cc-eat p "else") (cc-stmt p) (node "block"))))))
    (else (let ((line-tokens (node "line")))
            (while (/= (cc-look p) ";") (put line-tokens (cc-take p)))
            (put line-tokens (cc-take p)) line-tokens))))
(defun cc-block ((env node) (body node) (i i64) (after node) (depth i64)) node
  (require (< depth 100) "core: statement nesting")
  (if (>= i (size body))
    (progn (require (> (size after) 0) "core: missing return")
      (cc-block env (at after 0) (pos after) (at after 1) (+ depth 1)))
    (let* ((x (at body i)) (next (two (decimal (+ 1 i)) body after)))
      (cond
        ((= (tag x) "block") (cc-block env x 0 next (+ depth 1)))
        ((= (tag x) "branch")
         (let* ((test (copy (at x 0))) (v (cc-expr test env 1)))
           (require (= (cc-look test) "") "core: trailing condition")
           (iv-if (cc-truth v)
             (cc-block (copy env) (one "block" (at x 1)) 0 next (+ depth 1))
             (cc-block (copy env) (one "block" (at x 2)) 0 next (+ depth 1)))))
        (else
          (let* ((p (copy x)) (reset (move p 0)) (ret (cc-eat p "return"))
                 (decl (and (not ret) (or (cc-eat p "int") (cc-eat p "unsigned") (cc-eat p "BOOL") (cc-eat p "bool") (cc-eat p "EMACS_INT")))))
            (if ret
              (let ((v (if (and (>= (size p) 3) (or (= (get p 2) "|=") (= (get p 2) "&=")))
                           (cc-rhs p env (cc-take p))
                           (let ((val (cc-expr p env 1))) (cc-expect p ";") val))))
                (require (= (cc-look p) "") "core: trailing expression") v)
              (let* ((name (cc-take p)) (expr (cc-rhs p env name))
                     (prior (lookup env name))
                     (ty (if decl (get p 0) (if (> (size prior) 1) (get prior 1) "")))
                     (v (if (= ty "bool") (cc-int (cc-truth expr)) expr)))
                (require (if decl (not (found (lookup env name))) (found (lookup env name)))
                         (cat "core: invalid local " name))
                (cc-block (add (copy env) (two name v (node ty))) body (+ 1 i) after (+ depth 1))))))))))
(defun cc-env ((names str)) node
  (let ((out (node "")) (p (cc-tokens names)))
    (each p (lambda ((s node)) unit (push! out (one (tag s) (node (lower (tag s))))))) out))
(defun cc-def ((name str) (env node) (body node)) node
  (let ((ps (node "(")))
    (each env (lambda ((b node)) unit
      (when (and (not (repl-contains (tag b) ".")) (not (integer? (get b 0))))
        (push! ps (two "(" (at b 0) (node "i64"))))))
    (add (add (add (two "(" (node "defun") (node name)) ps) (node "i64")) body)))
(defun cc-body ((name str) (env node) (code str)) node
  (let* ((p (cc-tokens (cat3 "{" code "}"))) (body (cc-stmt p)))
    (require (= (cc-look p) "") "core: trailing statements")
    (cc-def name env (cc-block env body 0 (node "") 0))))

; For independent scalar translation units the signature supplies all
; inputs. In an Objective-C method only the explicit parameters enter
; this ABI. Runtime dispatch stays in the caller.
(defun cc-type ((p node)) unit
  (let ((ty (cc-take p)))
    (require (or (= ty "int") (= ty "long") (= ty "int64_t") (= ty "ptrdiff_t")
                 (= ty "NSInteger") (= ty "BOOL") (= ty "bool") (= ty "EMACS_INT") (= ty "unsigned"))
             (cat "core: unsupported scalar type " ty))))
(defun cc-ident ((name str)) str
  (require (and (symbol? (lower name))
                (fold (i 0 (bytes name)) (ok true) (and ok (cc-word (byte-at name i)))))
           (cat "core: invalid scalar identifier " name))
  name)
; Ordinary C calls narrow at the callee boundary. The standalone ABI
; carries every argument and result in an i64 slot.
(defun cc-narrow ((ty str) (v node)) node
  (cond ((= ty "bool") (cc-int (cc-truth v)))
        ((= ty "int") (iv-bin "shr" (iv-bin "shl" v (iv-num 32)) (iv-num 32)))
        (else v)))
(defun cc-param ((env node) (p node)) unit
  (let* ((ty (get p (- (pos p) 1))) (s (cc-ident (cc-take p))))
    (push! env (two s (node (lower s)) (node ty)))))
(defun cc-declaration ((p node) (known node)) node
  (let* ((env (node "")) (selector (node "")) (ret (node ""))
         (objc (or (cc-eat p "-") (cc-eat p "+"))))
    (if objc
      (progn
        (cc-expect p "(") (cc-type p) (cc-expect p ")")
        (while (/= (cc-look p) "{")
          (put selector (cc-ident (cc-take p)))
          (when (cc-eat p ":")
            (cc-expect p "(") (cc-type p) (cc-expect p ")") (cc-param env p))))
      (progn
        (cc-eat p "static") (cc-eat p "inline") (set-tag! ret (cc-look p)) (cc-type p)
        (put selector (cc-ident (cc-take p)))
        (cc-expect p "(")
        (unless (or (cc-eat p "void") (= (cc-look p) ")"))
          (cc-type p) (cc-param env p)
          (while (cc-eat p ",") (cc-type p) (cc-param env p)))
        (cc-expect p ")")))
    (require (and (= (cc-look p) "{") (> (size selector) 0)) "core: expected function body")
    (let* ((name (join selector "_")) (label (cat "lp_" (lower name))) (locals (copy env))
           (standalone (and (not objc) (= (tag known) "standalone"))))
      (when standalone
        ; General unsigned arithmetic needs integer promotion rules. The
        ; audited RGB function uses only low bits of shifts and xor.
        (require (/= (tag ret) "unsigned") "core: unsupported unsigned return")
        (each env (lambda ((param node)) unit
          (require (/= (get param 1) "unsigned") "core: unsupported unsigned parameter")
          (push! locals (two (tag param) (cc-narrow (get param 1) (at param 0)) (at param 1))))))
      ; Earlier definitions supply the only callable names. They never
      ; become ABI arguments or permit a reference to an external symbol.
      (each known (lambda ((fn node)) unit (push! locals fn)))
      (let ((v (cc-block locals (cc-stmt p) 0 (node "") 0)))
        (unless objc
          (push! known (two (cat ".call." name) (node label) (iv-num (size env)))))
        (cc-def label env (cond (standalone (cc-narrow (tag ret) v))
                                ((= (tag ret) "bool") (cc-int (cc-truth v)))
                                ((= (tag ret) "unsigned") (iv-bin "logand" v (iv-num 4294967295)))
                                (else v)))))))

(defun cc-convert ((src str)) str
  (let ((p (cc-tokens src)) (defs (node "(")) (known (node "standalone")))
    (while (< (pos p) (size p)) (push! defs (cc-declaration p known)))
    (require (> (size defs) 0) "core: no definitions")
    (let ((text (repl-source defs)))
      (compile-file text defs "check" (compiler-options false)) text)))

(defun cc-source ((dir str) (file str)) str (read-file (cat3 dir "/" file)))
(defun cc-routine ((src str) (signature str)) str
  (let* ((a (cc-find src signature 0)) (b (+ 1 (cc-find src "\n{" a))))
    (slice src (+ b 1) (cc-find src "\n}" b))))
(defun cc-field ((def node) (expr str)) node
  (let* ((p (cc-tokens expr)) (v (cc-expr p def 1)))
    (require (= (cc-look p) "") (cat "core: trailing token " (cc-look p))) v))
(defun cc-glyph ((src str)) node
  (let* ((s (cc-between (cc-routine src "\nrow_hash (struct glyph_row *row)") "hashval = ((" ";"))
         (a (cc-replace (cat "((" s) "row->glyphs[area][k].u.val" "code"))
         (b (cc-replace a "row->glyphs[area][k].face_id" "face"))
         (c (cc-replace b "row->glyphs[area][k].padding_p" "pad"))
         (d (cc-replace c "row->glyphs[area][k].type" "kind"))
         (env (cc-env "hashval code face pad kind")))
    (cc-def "lp_glyph_step" env (iv-bin "logand" (cc-field env d) (iv-num 4294967295)))))
(defun cc-sdk-constant ((headers str) (key str)) i64
  (let* ((start (cc-find headers (cat3 "\n    " key " ") 0))
         (eq (+ 1 (cc-find headers "=" start)))
         (v (cc-field (node "") (slice headers eq (cc-find headers "," eq)))))
    (cond ((integer? (tag v)) (pos v))
          ((iv-arity v "shl" 2) (shl (pos (at v 1)) (pos (at v 2))))
          (else (error (cat "unsupported SDK constant " key)) 0))))
(defun cc-keymap ((src str) (sdk str)) node
  (let* ((table (cc-tokens (cc-between src "static unsigned convert_ns_to_X_keysym[] =" "};")))
         (cases (one "(" (node "cond"))) (keys (node ""))
         (headers (cat (cc-source sdk "NSEvent.h") (cc-source sdk "NSText.h")))
         (mask (cc-sdk-constant headers "NSEventModifierFlagNumericPad"))
         (loop-src (cc-routine src "\nns_convert_key (unsigned code)")))
    (require (and (repl-contains loop-src "code == convert_ns_to_X_keysym[keysym]")
                  (repl-contains loop-src "return 0xFF00 | convert_ns_to_X_keysym[keysym+1];")
                  (repl-contains loop-src "keysym += 2")) "unexpected keysym search")
    (cc-expect table "{")
    (while (found (node (cc-look table)))
      (let* ((s (cc-take table))
             (base (if (begins s "NS") (cc-sdk-constant headers s) (cc-number s)))
             (key (if (cc-eat table "|") (progn (cc-expect table "NSEventModifierFlagNumericPad") (logior base mask)) base)))
        (cc-expect table ",")
        (require (not (found (lookup keys (decimal key)))) "duplicate Cocoa key")
        (put keys (decimal key))
        (push! cases (two "(" (iv-bin "=" (node "code") (iv-num key))
                          (iv-num (logior 65280 (cc-number (cc-take table))))))
        (when (/= (cc-look table) "") (cc-expect table ","))))
    (push! cases (two "(" (node "else") (iv-num 0)))
    (cc-def "lp_ns_key" (cc-env "code") cases)))
(defun cc-screen ((ns str)) node
  (let* ((s (cc-routine ns "- (BOOL)isFullscreen\n"))
         (env (cc-env "fs_is_native nonfs_window style NSWindowStyleMaskFullScreen"))
         (p (cc-tokens (cat4 "{" (cc-between s "BOOL res;" "#if MAC_OS_X_VERSION_MAX_ALLOWED >= 1070")
                          (cc-between s "MAC_OS_X_VERSION_MAX_ALLOWED >= 1070" "#else") "} return res;}")))
         (bindings (copy env)))
    (push! bindings (one "self" (node "self")))
    (push! bindings (one "self.window" (node "window")))
    (push! bindings (one "window.styleMask" (node "style")))
    (push! bindings (one "res" (iv-num 0)))
    (cc-def "lp_fullscreen" env (cc-block bindings (cc-stmt p) 0 (node "") 0))))
; A family is a contiguous group of complete functions. Parse the same
; input to generate Lispect definitions and their C ABI declarations.
(defun cc-family-begin ((file str)) str
  (cond ((= file "syntax.c") "static bool\nSYNTAX_FLAGS_COMSTART_FIRST ")
        ((= file "floatfns.c") "static EMACS_INT\nceiling2 ")
        ((= file "image.c") "static unsigned\nct_hash_rgb ")
        (else (error "core: unknown scalar family") "")))
(defun cc-family-end ((file str)) str
  (cond ((= file "syntax.c") "/* Extract a particular flag for a given character.")
        ((= file "floatfns.c") "static void\nrounddiv_q ")
        (else "/* The color hash table.")))
(defun cc-family-src ((src str) (file str)) str
  (let ((first (cc-family-begin file)))
    (cat first (cc-between src first (cc-family-end file)))))
(defun cc-family ((src str) (file str) (bridge bool)) str
  (let* ((p (cc-tokens (cc-family-src src file))) (known (node "")) (lines (node "")))
    ; rounding_driver supplies nonzero fixnum divisors. This makes both
    ; absolute values representable, even at the negative fixnum limit.
    (when (= file "floatfns.c")
      (push! known (two ".call.eabs" (node "lp_fixnum_abs") (iv-num 1)))
      (unless bridge (put lines "(defun lp_fixnum_abs ((n i64)) i64 (if (< n 0) (- 0 n) n))")))
    (while (< (pos p) (size p))
      (let* ((start (pos p)) (name (get p (+ start 2)))
             (d (cc-declaration p known)) (args (node "")))
        (require (and (= (get p start) "static") (= (get d 1) (cat "lp_" (lower name))))
                 "core: unexpected function family")
        (if bridge
          (let ((signature (node "")) (cursor (iv-num start)))
            ; Keep the C spelling and parameter types at the boundary.
            (while (/= (get p (pos cursor)) "{")
              (put signature (get p (pos cursor)))
              (move cursor (+ 1 (pos cursor))))
            (each (at d 2) (lambda ((b node)) unit (put args (head b))))
            (put lines (cat (join signature " ") " {"))
            (put lines (cat4 "  return " (get d 1) " (" (cat (join args ", ") "); }"))))
          (put lines (iv-text d)))))
    (join lines "\n")))
(defun cc-family-adapt ((src str) (file str)) str
  (cc-edit src (cc-family-begin file) (cc-family-end file)
           (cat (cc-family src file true) "\n\n")))

(defun cc-program ((dir str) (sdk str)) str
  (let* ((defs (node "")) (lh (cc-source dir "lisp.h")) (ns (cc-source dir "nsterm.m"))
         (keys (cc-source dir "keyboard.c")) (ctrl (cc-env "c"))
         (marker (cc-routine ns "- (BOOL)hasMarkedText\n"))
         (scroller (cc-routine ns "- (int) checkSamePosition: (int) position portion: (int) portion")))
    (push! ctrl (one "ctrl_modifier" (iv-num (cc-number (cc-take (cc-tokens (cc-between lh "CHAR_CTL =" ",")))))))
    (push! ctrl (one "shift_modifier" (iv-num (cc-number (cc-take (cc-tokens (cc-between lh "CHAR_SHIFT =" ",")))))))
    (push! defs (cc-body "lp_ascii" (cc-env "c") (cc-routine lh "\nASCII_CHAR_P (intmax_t c)")))
    (push! defs (cc-body "lp_ctrl" ctrl (cc-routine keys "\nmake_ctrl_char (int c)")))
    (push! defs (cc-body "lp_scroller" (cc-env "em_position em_portion em_whole position portion whole") scroller))
    (push! defs (cc-body "lp_marked" (cc-env "workingText") (slice marker (cc-find marker "return " 0) (bytes marker))))
    (push! defs (cc-screen ns))
    (push! defs (cc-keymap ns sdk))
    (push! defs (cc-glyph (cc-source dir "xdisp.c")))
    (let ((parts (node "")))
      (each defs (lambda ((d node)) unit (put parts (iv-text d))))
      (join parts "\n"))))

; For the inline target, arithmetic is modulo 2^64 and comparisons
; are signed, matching Lispect. Darwin's right shift is arithmetic.
(defun cc-sign ((v str)) str (cat3 "((int64_t)(" v "))"))
(defun cc-cop ((op str)) str
  (cond ((= op "logand") "&") ((= op "logior") "|") ((= op "logxor") "^")
        ((= op "and") "&&") ((= op "or") "||") ((= op "/=") "!=") ((= op "=") "==")
        ((or (iv-compare? op) (iv-math? op)) op)
        (else (error (cat "core: unsupported operation " op)) "")))
(defun cc-inline ((x node)) str
  (let ((op (head x)))
    (cond
      ((integer? (tag x)) (cat3 "((uint64_t)(" (tag x) "LL))"))
      ((not (group? x)) (tag x))
      ((= op "if") (cat4 "(" (cc-inline (at x 1)) " ? "
                     (cat4 (cc-inline (at x 2)) " : " (cc-inline (at x 3)) ")")))
      ((begins op "lp_")
       (let ((args (node "")))
         (fold (i 1 (size x)) (k 0) (put args (cc-inline (at x i))) 0)
         (cat4 op "(" (join args ",") ")")))
      ((or (= op "and") (= op "or"))
       (let ((args (node "")))
         (fold (i 1 (size x)) (k 0) (put args (cc-inline (at x i))) 0)
         (cat3 "(" (join args (if (= op "and") " && " " || ")) ")")))
      (else
        (let ((a (cc-inline (at x 1))) (b (cc-inline (at x 2))))
          (arity x 2)
          (cond ((= op "rem") (cat4 "lp_signed_rem (" a ", " (cat b ")")))
                ((= op "/") (cat4 "lp_signed_div (" a ", " (cat b ")")))
                ((or (= op "shr") (= op "shl"))
                 (cat4 "((uint64_t)(" (if (= op "shr") (cc-sign a) a)
                      (if (= op "shr") " >> " " << ") (cat3 "((" b ") & 63)))")))
                ((iv-compare? op) (cat4 "(" (cc-sign a) op (cat (cc-sign b) ")")))
                (else (cat4 "(" a (cat3 " " (cc-cop op) " ") (cat b ")")))))))))
(defun cc-checked ((src str)) node
  (let ((defs (read-all src)))
    (compile-file src defs "check" (compiler-options false))
    (each defs (lambda ((d node)) unit
      (require (and (iv-arity d "defun" 4) (= (get d 3) "i64") (<= (size (at d 2)) 8))
               "core: expected scalar defun with up to eight arguments")
      (cc-ident (get d 1))
      (each (at d 2) (lambda ((a node)) unit
        (cc-ident (head a)) (require (= (get a 1) "i64") "core: expected i64 argument")))))
    defs))
(defun cc-header ((src str)) unit
  (let ((defs (cc-checked src)))
    (print "#pragma once\n#include <stdint.h>
static inline __attribute__((unused)) uint64_t lp_signed_div (int64_t a, int64_t b) {
  if (!b) __builtin_trap ();
  if (a == INT64_MIN && b == -1) return (uint64_t) a;
  return (uint64_t) (a / b);
}
static inline __attribute__((unused)) uint64_t lp_signed_rem (int64_t a, int64_t b) {
  if (!b) __builtin_trap ();
  if (b == -1) return 0;
  return (uint64_t) (a % b);
}")
    (when (repl-contains src "(defun lp_storage_bytes ") (hp-memory-header))
    (each defs (lambda ((d node)) unit
      (let ((name (get d 1)) (args (node "")) (body (at d 4)))
        (each (at d 2) (lambda ((p node)) unit (put args (cat "uint64_t " (head p)))))
        (print (cat4 "static inline __attribute__((unused)) uint64_t " name "(" (cat (join args ",") ") {")))
        (if (and (= name "lp_ns_key") (= (head body) "cond"))
          (progn
            (print "switch (code) {")
            (fold (i 1 (size body)) (k 0)
              (let ((arm (at body i)))
                (print (cat4 (if (= (head arm) "else") "default" (cat "case " (get (at arm 0) 2)))
                             ": return " (get arm 1) ";")) 0))
            (print "}"))
          (print (cat3 "return " (cc-inline body) ";")))
        (print "}"))))))
; A sparse integer dispatch with small nonnegative results becomes a
; directory of 256-entry pages. Unassigned entries and pages return 0.
(defun cc-key-assembly ((d node)) unit
  (let* ((cases (at d 4)) (pages (node "")))
    (require (and (= (head cases) "cond") (= (size (at d 2)) 1)
                  (= (get (at cases (- (size cases) 1)) 1) "0")) "core: expected zero default")
    (fold (i 1 (- (size cases) 1)) (k 0)
      (let* ((arm (at cases i)) (test (at arm 0)) (key (pos (at test 2)))
             (page (decimal (shr key 8))) (existing (lookup pages page)))
        (require (and (iv-arity test "=" 2) (= (get test 1) "code") (>= key 0) (< key 16777216)
                      (>= (pos (at arm 1)) 0) (< (pos (at arm 1)) 65536)) "core: invalid table entry")
        (unless (found existing)
          (push! pages (fold (j 0 256) (row (node page)) (add row (iv-num 0)))))
        (set-at! (lookup pages page) (logand key 255) (at arm 1)) 0))
    (print "_rt_lp_ns_key:\nlsr x1,x0,#8\nand x2,x0,#255")
    (each pages (lambda ((p node)) unit
      (print (cat4 "movz x3,#" (tag p) "\ncmp x1,x3\nb.eq Llp_hit_" (tag p)))))
    (print "mov x0,#0\nret")
    (each pages (lambda ((p node)) unit
      (print (cat4 "Llp_hit_" (tag p) ":\nadr x3,Llp_data_" (tag p)))
      (print "ldrh w0,[x3,x2,lsl #1]\nret")))
    (each pages (lambda ((p node)) unit
      (print (cat4 "Llp_data_" (tag p) ":\n.short " (join p ",")))))))
; Also export the same typed definitions as freestanding Darwin ARM64
; assembly using the existing Lispect runtime compiler.
(defun cc-assembly ((src str)) unit
  (let ((defs (cc-checked src)) (table (node "")))
    (rt-bindings table (node "") (rt-math) "math")
    (each defs (lambda ((d node)) unit
      (push! table (two (get d 1) (iv-num (size (at d 2))) (node (cat "bl _rt_" (get d 1)))))))
    (let ((c (rt-context table 0)))
      (print ".text\n.p2align 2")
      (each defs (lambda ((d node)) unit
        (print (cat ".globl _rt_" (get d 1)))
        (if (and (= (get d 1) "lp_ns_key") (= (head (at d 4)) "cond"))
          (cc-key-assembly d) (rt-function c d))))
      (when (repl-contains src "(defun lp_storage_bytes ") (hp-memory-native (pos c) (hp-project-memory) true false)))))
; The scanner receives one contiguous read-only borrow and never calls back.
; Leave the block containing the target to the original scalar search.
(defun cc-span-code () str
  "#include <arm_neon.h>
#include <stddef.h>
static inline unsigned
lp_high64 (const unsigned char *p)
{
  uint8x16_t n = vshrq_n_u8 (vld1q_u8 (p), 7);
  n = vsraq_n_u8 (n, vld1q_u8 (p + 16), 7);
  n = vsraq_n_u8 (n, vld1q_u8 (p + 32), 7);
  n = vsraq_n_u8 (n, vld1q_u8 (p + 48), 7);
  return vaddvq_u8 (n);
}

static inline ptrdiff_t
lp_ascii_prefix (const unsigned char *p, ptrdiff_t len)
{
  ptrdiff_t i = 0;
  while (len - i >= 64 && !lp_high64 (p + i))
    i += 64;
  return i;
}

static inline unsigned
lp_lf64 (const unsigned char *p)
{
  uint8x16_t lf = vdupq_n_u8 (10);
  uint8x16_t a = vceqq_u8 (vld1q_u8 (p), lf);
  uint8x16_t b = vceqq_u8 (vld1q_u8 (p + 16), lf);
  uint8x16_t c = vceqq_u8 (vld1q_u8 (p + 32), lf);
  uint8x16_t d = vceqq_u8 (vld1q_u8 (p + 48), lf);
  return vaddvq_u8 (vsubq_u8 (vsubq_u8 (vdupq_n_u8 (0), vaddq_u8 (a,b)), vaddq_u8 (c,d)));
}

static inline ptrdiff_t
lp_skip_lines (const unsigned char *p, ptrdiff_t n, ptrdiff_t *remaining)
{
  ptrdiff_t count = *remaining, used = 0;
  while (n - used >= 64 && (count >= 8 || count <= -8))
    {
      unsigned hits = lp_lf64 (p + (count > 0 ? used : n - used - 64));
      if (count > 0 ? count <= hits : count >= -(ptrdiff_t) hits)
        break;
      count += count > 0 ? -(ptrdiff_t) hits : (ptrdiff_t) hits;
      used += 64;
    }
  *remaining = count;
  return used;
}

/* Only the low two tag bits matter. Use memcpy to avoid aliasing
   Lisp_Object through an unrelated integer pointer. */
static inline int
lp_immediate16 (const void *base)
{
  const unsigned char *p = base;
  uint64x2_t mask = vdupq_n_u64 (3), tag = vdupq_n_u64 (2);
  uint64x2_t bad = vdupq_n_u64 (0);
  for (int i = 0; i < 8; ++i)
    {
      uint64x2_t pair;
      __builtin_memcpy (&pair, p + i * sizeof pair, sizeof pair);
      bad = vorrq_u64 (bad, veorq_u64 (pair, tag));
    }
  return vmaxvq_u32 (vreinterpretq_u32_u64 (vandq_u64 (bad, mask))) == 0;
}")
; Forward and backward moves share one exclusive borrow of the gap.
; No allocator, hook or signal processing may run while bytes are in flight.
(defun cc-buffer ((s str)) str
  (let* ((s (cc-replace s "/* Move the gap to a position less"
"_Static_assert (BEG_BYTE == 1 && BUF_BYTES_MAX == 2305843009213693950LL
                && GAP_BYTES_DFL == 2000, \"unexpected gap layout\");
static ptrdiff_t
lp_slide (struct buffer_text *text, ptrdiff_t target, bool growing, bool multibyte)
{
  ptrdiff_t at = text->gpt_byte, gap = text->gap_size;
  /* During growth the old gap is part of the temporary logical text. */
  ptrdiff_t end = growing ? at : text->z_byte;
  if (!lp_gap_valid (at, target, end, gap, BUF_BYTES_MAX))
    emacs_abort ();
  while (at != target && !QUITP)
    {
      bool left = target < at;
      ptrdiff_t n = lp_gap_chunk (at, target);
      ptrdiff_t off = at - BEG_BYTE;
      unsigned char *restrict base = text->beg;
      /* On a quit only complete characters may be exposed. Never
         inspect the old gap during the two-gap resize operation. */
      if (multibyte && !growing && n == 32000
          && (left ? at - target : target - at) > n)
        while (n > 0 && !CHAR_HEAD_P (base[left ? off - n : off + gap + n]))
          --n;
      if (!n) emacs_abort ();
      ptrdiff_t src = lp_gap_source (at, target, gap, n);
      ptrdiff_t dst = lp_gap_dest (at, target, gap, n);
      memmove (base + dst, base + src, n);
      at += left ? -n : n;
    }
  return at;
}

/* Move the gap to a position less"))
         (s (cc-edit s "  unsigned char *to, *from;" "  /* Adjust buffer data structure"
"  if (bytepos > GPT_BYTE) emacs_abort ();
  if (!newgap)
    BUF_COMPUTE_UNCHANGED (current_buffer, charpos, GPT);
  ptrdiff_t reached = lp_slide (current_buffer->text, bytepos, newgap,
                                !NILP (BVAR (current_buffer, enable_multibyte_characters)));
  if (reached != bytepos)
    {
      bytepos = reached;
      /* Count the moved suffix before publishing either gap coordinate. */
      charpos = GPT - chars_in_text (BEG_ADDR + (reached - BEG_BYTE + GAP_SIZE),
                                     GPT_BYTE - reached);
    }

"))
         (s (cc-edit s "  register unsigned char *to, *from;" "  GPT = charpos;"
"  if (bytepos < GPT_BYTE) emacs_abort ();
  BUF_COMPUTE_UNCHANGED (current_buffer, charpos, GPT);
  ptrdiff_t reached = lp_slide (current_buffer->text, bytepos, false,
                                !NILP (BVAR (current_buffer, enable_multibyte_characters)));
  if (reached != bytepos)
    {
      bytepos = reached;
      charpos = GPT + chars_in_text (GPT_ADDR, reached - GPT_BYTE);
    }

"))
         (s (cc-edit s "  ptrdiff_t current_size = Z_BYTE" "  enlarge_buffer_text (current_buffer, nbytes_added);"
"  nbytes_added = (int64_t) lp_gap_growth (Z_BYTE, GAP_SIZE, nbytes_added,
                                             GAP_BYTES_DFL, BUF_BYTES_MAX);
  if (nbytes_added < 0)
    buffer_overflow ();

")))
    (cc-replace s "while (!CHAR_HEAD_P (*p) && p < string + length)"
                   "while (p < string + length && !CHAR_HEAD_P (*p))")))

; Only whole ASCII blocks bypass Emacs's multibyte decoder. Mixed blocks,
; malformed sequences and trailing bytes keep the original semantics.
(defun cc-characters ((s str)) str
  (let* ((s (cc-replace s "  ptrdiff_t chars = 0;\n\n  while (ptr < endp)"
"  ptrdiff_t chars = lp_ascii_prefix (ptr, nbytes);
  ptr += chars;

  while (ptr < endp)"))
         (s (cc-replace s "  ptrdiff_t chars = 0, bytes = 0;"
"  ptrdiff_t chars = lp_ascii_prefix (str, len), bytes = chars;
  str += chars;"))
         (s (cc-edit s "  ptrdiff_t nonascii = 0;" "  ptrdiff_t bytes;\n  if (ckd_add"
"  ptrdiff_t nonascii = 0, i = 0;
  for (; len - i >= 64; i += 64)
    nonascii += lp_high64 (str + i);
  for (; i < len; ++i)
    nonascii += str[i] >> 7;
")))
    s))

(defun cc-search ((s str)) str
  (let* ((s (cc-replace s "for (cursor = base; cursor < 0; cursor = next)"
"ptrdiff_t lp_start = base;
          if (count >= 8)
            while (base <= -64)
              {
                ptrdiff_t span = min (-base, 16384), before = count;
                ptrdiff_t used = lp_skip_lines (lim_addr + base, span, &count);
                if (newline_cache && count == before) break;
                base += used;
                if (used < span || base == 0) break;
                if (allow_quit)
                  {
                    maybe_quit ();
                    lim_addr = BYTE_POS_ADDR (ceiling_byte) + 1;
                  }
              }
          for (cursor = base; cursor < 0; cursor = next)"))
         (s (cc-replace s "for (cursor = base; 0 < cursor; cursor = prev)"
"ptrdiff_t lp_start = base;
          if (count <= -8)
            while (base >= 64)
              {
                ptrdiff_t span = min (base, 16384), before = count;
                ptrdiff_t used = lp_skip_lines (ceiling_addr + (base - span), span, &count);
                if (newline_cache && count == before) break;
                base -= used;
                if (used < span || base == 0) break;
                if (allow_quit)
                  {
                    maybe_quit ();
                    ceiling_addr = BYTE_POS_ADDR (ceiling_byte);
                  }
              }
          for (cursor = base; 0 < cursor; cursor = prev)"))
         ; The first scalar tail can start in the middle of a character.
         ; Cache only spans whose two endpoints are character boundaries.
         (s (cc-replace s "if (newline_cache && cursor != next)"
              "if (newline_cache && cursor != next && (base == lp_start || cursor != base))")))
    (cc-replace s "if (newline_cache && cursor != prev + 1)"
              "if (newline_cache && cursor != prev + 1 && (base == lp_start || cursor != base))")))

(defun cc-extra () str
  "(defun lp_gap_valid ((at_byte i64) (target i64) (end_byte i64) (gap i64) (limit i64)) i64
     (if (and (>= end_byte 1) (>= gap 0) (<= gap limit)
              (<= (- end_byte 1) (- limit gap))
              (>= at_byte 1) (<= at_byte end_byte) (>= target 1) (<= target end_byte)) 1 0))
   (defun lp_gap_growth ((end_byte i64) (gap i64) (need i64) (reserve i64) (limit i64)) i64
     (if (and (= (lp_gap_valid 1 1 end_byte gap limit) 1) (>= need 0) (>= reserve 0)
              (<= need (- (- limit gap) (- end_byte 1))))
       (if (<= reserve (- (- (- limit gap) (- end_byte 1)) need))
         (+ need reserve) (- (- limit gap) (- end_byte 1))) -1))
   (defun lp_gap_chunk ((at_byte i64) (target i64)) i64
     (if (< target at_byte)
       (if (> (- at_byte target) 32000) 32000 (- at_byte target))
       (if (> (- target at_byte) 32000) 32000 (- target at_byte))))
   (defun lp_gap_source ((at_byte i64) (target i64) (gap i64) (n i64)) i64
     (if (< target at_byte) (- (- at_byte 1) n) (+ (- at_byte 1) gap)))
   (defun lp_gap_dest ((at_byte i64) (target i64) (gap i64) (n i64)) i64
     (if (< target at_byte) (+ (- (- at_byte 1) n) gap) (- at_byte 1)))
   (defun lp_extent ((offset i64) (length0 i64) (capacity i64)) i64
     (if (and (>= offset 0) (>= length0 0) (>= capacity offset)
              (<= length0 (- capacity offset))) 1 0))
   (defun lp_block_end ((offset i64) (width i64) (capacity i64)) i64
     (if (and (> width 0) (= (logand (logior offset width) 7) 0)
              (= (lp_extent offset width capacity) 1))
       (+ offset width) -1))
   (defun lp_bucket_bytes ((bits i64) (width i64)) i64
     (if (and (>= bits 0) (<= bits 31) (or (= width 4) (= width 8)))
       (shl width bits) -1))
   (defun lp_storage_owner ((addr i64) (base i64) (stop i64) (n i64) (budget i64)) i64
     (if (and (> addr 0) (= addr base) (> stop base)
              (= (- stop base) n) (<= n budget)) 1 0))
   (defun lp_region_side ((lo i64) (hi i64) (base i64) (stop i64)) i64
     (if (and (> lo 0) (> hi lo) (> base 0) (> stop base))
       (if (<= hi base) -1 (if (>= lo stop) 1 0)) 0))
   (defun lp_can_release ((addr i64) (base i64) (owner i64) (expected i64)) i64
     (if (and (> addr 0) (= addr base) (= owner expected)
              (>= owner 0) (< owner 3)) 1 0))
   (defun lp_cell_index ((delta i64) (width i64) (slots i64) (used i64)) i64
     (if (and (>= delta 0) (> width 0) (> used 0) (<= used slots)
              (< (/ delta width) used)) (/ delta width) -1))
   (defun lp_weak_slot ((idx i64) (capacity i64) (probes i64)) i64
     (if (and (>= idx 0) (< idx capacity) (<= capacity 2147483647)
              (> probes 0) (<= probes capacity)) 1 0))
   (defun lp_cons_step ((index i64) (limit i64)) i64
     (if (and (>= index 0) (< (logior index 63) limit))
       (if (= (logand index 63) 0) 1 (if (= (logand index 63) 63) -1 0)) 0))
   (defun lp_list_batch ((left i64) (used i64) (capacity i64)) i64
     (if (and (> left 0) (>= used 0) (< used capacity))
       (if (< (- capacity used) (logand left 65535))
         (- capacity used) (logand left 65535)) 0))
   (defun lp_storage_bytes ((requested i64)) i64 (if (= requested 0) 1 requested))
   (defun lp_claim ((mask i64) (slot i64)) i64
     (if (and (>= mask 0) (< mask 65536) (>= slot 0) (< slot 16)
              (= (logand mask (shl 1 slot)) 0))
       (logior mask (shl 1 slot)) -1))
   (defun lp_drop ((mask i64) (slot i64)) i64
     (if (and (>= mask 0) (< mask 65536) (>= slot 0) (< slot 16)
              (/= (logand mask (shl 1 slot)) 0))
       (logxor mask (shl 1 slot)) -1))
   (defun lp_array_bytes ((n i64) (width i64)) i64
     (if (and (>= n 0) (> width 0) (<= n (/ 9223372036854775807 width))) (* n width) -1))
   (defun lp_min_size ((a i64) (b i64)) i64 (if (< a b) a b))
   (defun lp_max_size ((a i64) (b i64)) i64 (if (> a b) a b))
   (defun lp_capacity_limit ((cap i64) (width i64)) i64
     (if (> width 0) (lp_min_size (if (= cap -1) 9223372036854775807 cap) (/ 9223372036854775807 width)) -1))
   (defun lp_capacity_fit ((old i64) (inc i64) (limit i64) (width i64)) i64
     (if (or (<= width 0) (> inc (- limit old))) -1
       (lp_max_size (+ old inc)
         (lp_min_size limit (lp_max_size (/ 128 width) (+ old (lp_min_size (shr old 1) (- limit old))))))))
   (defun lp_capacity ((old i64) (inc i64) (cap i64) (width i64)) i64
     (if (and (>= old 0) (> inc 0) (>= cap -1) (> width 0))
       (lp_capacity_fit old inc (lp_capacity_limit cap width) width) -1))
   (defun lp_vector_bytes ((n i64) (maximum i64) (header i64) (width i64)) i64
     (if (and (> n 0) (<= n maximum) (>= header 0) (> width 0)
              (<= n (/ (- 9223372036854775807 header) width))) (+ header (* n width)) -1))
   (defun lp_short_run ((length0 i64)) i64 (if (and (> length0 0) (<= length0 64)) 1 0))
   (defun lp_dimensions ((w i64) (h i64) (actual_w i64) (actual_h i64)) i64
     (if (and (= actual_w w) (= actual_h h)) 1 0))
   (defun lp_valid_bits ((n i64)) i64 (if (>= n 64) -1 (- (shl 1 n) 1)))
   (defun lp_dead ((marks i64) (n i64)) i64
     (logand (logxor marks -1) (lp_valid_bits n)))
   (defun lp_mask_tail ((bits i64) (skip i64)) i64 (logand bits (shl -1 skip)))
   (defun lp_fd_active ((rd i64) (wr i64) (n i64)) i64
     (logand (logior rd wr) (lp_valid_bits n)))
   (defun lp_fixnums ((a i64) (b i64) (c i64) (d i64)) i64
     (if (= 0 (logand 3 (logior (logior (logxor a 2) (logxor b 2))
                                 (logior (logxor c 2) (logxor d 2))))) 1 0))")
(defun cc-with-header ((s str)) str
  (cc-replace s "#include <config.h>" "#include <config.h>\n#include \"lispect-core.h\""))
(defun cc-edit-body ((s str) (signature str) (replacement str)) str
  (let* ((a (cc-find s signature 0)) (left (+ 2 (cc-find s "\n{" a))) (right (cc-find s "\n}" left)))
    (cat4 (slice s 0 left) "\n" replacement (slice s right (bytes s)))))
(defun cc-edit ((s str) (left str) (right str) (replacement str)) str
  (let* ((a (cc-find s left 0)) (b (cc-find s right (+ a (bytes left)))))
    (cat3 (slice s 0 a) replacement (slice s b (bytes s)))))
(defun cc-ns ((s str)) str
  (let* ((s (cc-edit-body s "\nns_convert_key (unsigned code)"
             "  extern uint64_t rt_lp_ns_key (uint64_t);
  return (unsigned) rt_lp_ns_key (code);"))
         (s (cc-replace s "static unsigned convert_ns_to_X_keysym[]" "static unsigned __attribute__((unused)) convert_ns_to_X_keysym[]"))
         (s (cc-edit-body s "- (int) checkSamePosition: (int) position portion: (int) portion"
             "  return lp_scroller (em_position, em_portion, em_whole, position, portion, whole);"))
         (s (cc-replace s "return workingText != nil;" "return lp_marked ((uintptr_t) workingText);"))
         (s (cc-edit s "  BOOL res;\n\n  if (! fs_is_native)" "  NSTRACE (\"[EmacsView isFullscreen]"
             "  extern uint64_t rt_lp_fullscreen (uint64_t, uint64_t, uint64_t, uint64_t);
  BOOL res = rt_lp_fullscreen (fs_is_native, (uintptr_t) nonfs_window,
                             fs_is_native ? [[self window] styleMask] : 0,
                             NSWindowStyleMaskFullScreen);\n"))
         (s (cc-edit s "  int width = NSWidth ([self bounds]) * [self contentsScale];" "\n}\n\n\n/* Return a CGContextRef"
             "  IOSurfaceRef s = currentSurface ? currentSurface : (IOSurfaceRef)[cache firstObject];
  if (!s) return YES;
  CGRect bounds = [self bounds];
  CGFloat scale = [self contentsScale];
  return lp_dimensions ((int)(NSWidth (bounds)*scale), (int)(NSHeight (bounds)*scale),
                        IOSurfaceGetWidth (s), IOSurfaceGetHeight (s));"))
         (s (cc-edit s "      code = ([[theEvent charactersIgnoringModifiers] length]" "      /* Is it a \"function key\"?"
            "      NSString *lp_chars = [theEvent charactersIgnoringModifiers];
      code = [lp_chars length] ? [lp_chars characterAtIndex:0] : 0;\n\n"))
         (s (cc-replace s "  int t, k, nr = 0;" "  int t, nr = 0;"))
         (s (cc-edit s "  for (k = 0; k < nfds; k++)" "  if (NSApp == nil" ""))
         (s (cc-replace s "  send_appdefined = YES;\n  if (nr > 0)"
             "  /* nr is observed solely as a boolean. Skip the scan on poll-only calls. */
  _Static_assert (sizeof readfds->fds_bits[0] == 4, \"unexpected Darwin fd_set\");
  for (int i = 0; i < nfds; i += 32)
    if (lp_fd_active (readfds ? (uint32_t)readfds->fds_bits[i/32] : 0,
                      writefds ? (uint32_t)writefds->fds_bits[i/32] : 0,
                      nfds - i))
      { nr = 1; break; }
  send_appdefined = YES;
  if (nr > 0)")))
    s))
(defun cc-char-font ((s str)) str
  (cc-replace s
"  face_id = FACE_FOR_CHAR (f, FACE_FROM_ID (f, face_id), c, pos, Qnil);
  struct face *face = FACE_FROM_ID (f, face_id);
  if (! face->font)
    return Qnil;
  unsigned code = face->font->driver->encode_char (face->font, c);
  if (code == FONT_INVALID_CODE)
    return Qnil;
  Lisp_Object font_object;
  XSETFONT (font_object, face->font);"
"  struct face *face = FACE_FROM_ID_OR_NULL (f, face_id);
  if (!face)
    return Qnil;

  struct font *font;
  if (NILP (position))
    {
      /* A character query needs a font and glyph, not a cached display
         face.  Do not keep a live face pointer across font discovery or
         pass it to face_for_font after the face cache may have changed.  */
      if (face->ascii_face != face)
        return Qnil;
      struct face query = *face;
      query.ascii_face = &query;
      font = query.font;
      if (!ASCII_CHAR_P (c) && !CHAR_BYTE8_P (c))
        {
          /* Preserve face_for_char's preference for the ASCII font for
             symbols, but honor script-specific fontsets otherwise.  */
          if (font && use_default_font_for_symbols
              && EQ (CHAR_TABLE_REF (Vchar_script_table, c), Qsymbol))
            {
              Lisp_Object ascii;
              XSETFONT (ascii, font);
              if (!font_has_char (f, ascii, c))
                font = NULL;
            }
          else
            font = NULL;
          if (!font && query.fontset >= 0)
            {
              Lisp_Object selected = font_for_char (&query, c, -1, Qnil);
              if (!NILP (selected))
                font = XFONT_OBJECT (selected);
            }
        }
    }
  else
    {
      face_id = FACE_FOR_CHAR (f, face, c, pos, Qnil);
      face = FACE_FROM_ID_OR_NULL (f, face_id);
      font = face ? face->font : NULL;
    }
  if (!font)
    return Qnil;
  unsigned code = font->driver->encode_char (font, c);
  if (code == FONT_INVALID_CODE)
    return Qnil;
  Lisp_Object font_object;
  XSETFONT (font_object, font);"))
(defun cc-font ((s str)) str
  (let* ((s (cc-replace s "  glyphs = xmalloc (sizeof (CGGlyph) * len);"
             "  CGGlyph lp_glyphs[64];
  CGPoint lp_positions[64];
  bool local_run = lp_short_run (len);
  glyphs = local_run ? lp_glyphs : xmalloc (sizeof (CGGlyph) * len);"))
         (s (cc-replace s "    positions = xmalloc (sizeof (CGPoint) * len);"
             "    positions = local_run ? lp_positions : xmalloc (sizeof (CGPoint) * len);")))
    (cc-replace s "  xfree (glyphs);\n  xfree (positions);"
      "  if (!local_run) { xfree (glyphs); xfree (positions); }")))
(defun cc-frame-parameter ((s str)) str
  ; mode-line-client asks for this on every redraw. Neither frame-parameters
  ; nor gui_report_frame_params synthesizes client in the pinned source.
  ; Match the name to avoid interning during display. Fassq still uses the
  ; actual symbol, including for uninterned symbols with the same name.
  (cc-replace s "else if (EQ (parameter, Qdisplay_type)"
"else if ((FRAME_NS_P (f) && SBYTES (SYMBOL_NAME (parameter)) == 6
                && !memcmp (SDATA (SYMBOL_NAME (parameter)), \"client\", 6))
               || EQ (parameter, Qdisplay_type)"))

(defun cc-font-lock ((s str)) str
  ; Anchored matchers can edit the buffer. Ordinary highlights never use POS.
  (let* ((s (cc-replace s "(pos (make-marker))" "(pos nil)"))
         (s (cc-replace s "(set-marker pos (point))"
            "(unless pos (setq pos (make-marker)))\n            (set-marker pos (point))")))
    (cc-replace s "(set-marker pos nil)))" "(when pos (set-marker pos nil))))")))

(defun cc-repeat-edit ((s str) (from str) (to str) (n i64)) str
  (if (= n 0) s (cc-repeat-edit (cc-replace s from to) from to (- n 1))))

; In a level-zero run the sentinel is discarded immediately after a
; strong L. Reuse upstream history maintenance so the next slow step
; sees the same saved state, including bracket and number lookahead.
(defun cc-bidi-run ((s str)) str
  (let* ((history (cc-between s "  /* Record the info about the previous character.  */"
                                "  /* If reseat()'ed, don't advance"))
         (anchor "  /* Prepare the sentinel iterator state, and cache it.")
         (step (cat4
"  /* No level edge or reverse scan can be needed for L at level 0.
     Use the live Unicode table and stay strictly before display runs. */
  if (bidi_cache_idx == bidi_cache_start && !bidi_it->first_elt
      && bidi_it->scan_dir == 1 && bidi_it->stack_idx == 0
      && bidi_it->resolved_level == 0 && bidi_it->level_stack[0].level == 0
      && OVERRIDE (bidi_it, 0) == NEUTRAL_DIR
      && bidi_it->type == STRONG_L && bidi_it->nchars == 1
      && (bidi_it->orig_type == STRONG_L || bidi_it->orig_type == WEAK_EN
          || bidi_it->orig_type == NEUTRAL_WS)
      && bidi_it->type_after_wn == bidi_it->orig_type
      && bidi_it->bytepos >= BEGV_BYTE && bidi_it->ch_len > 0
      && bidi_it->ch_len < ZV_BYTE - bidi_it->bytepos
      && !bidi_it->string.s && !STRINGP (bidi_it->string.lstring)
      && bidi_it->charpos >= BEGV && bidi_it->charpos < ZV - 1
      && bidi_it->charpos + 1 < bidi_it->disp_pos)
    {
      ptrdiff_t bp = bidi_it->bytepos + bidi_it->ch_len;
      int len;
      int ch = string_char_and_length (BYTE_POS_ADDR (bp), &len);
      bidi_type_t next = bidi_get_type (ch, NEUTRAL_DIR);
      /* W7 turns EN into L after a strong L. Keep EN for the
         next character's weak-type rules. */
      if (ch != 10 && (next == STRONG_L
          || (next == WEAK_EN && (bidi_it->type == bidi_it->type_after_wn
                                  || bidi_it->last_strong.type == STRONG_L))))
        {
          ptrdiff_t eob = ZV;
" history "
          ++bidi_it->charpos;
          bidi_it->bytepos = bp;
          bidi_it->ch = ch;
          bidi_it->ch_len = len;
          bidi_it->orig_type = bidi_it->type_after_wn = next;
          return;
        }
    }

" anchor)))
    (cc-replace s anchor step)))

(defun cc-bidi ((s str)) str
  ; FSI is rewritten to LRI/RLI. All three are isolates, never explicit
  ; embedding controls. Overrides also preserve the five controls.
  (let* ((s (cc-edit s "bidi_explicit_dir_char (int ch)" "  return (ch_type == LRE"
                "lp_explicit_type (bidi_type_t ch_type)\n{\n"))
         (s (cc-repeat-edit s "bidi_explicit_dir_char (next_char)" "lp_explicit_type (type_of_next)" 2))
         (s (cc-replace s "bidi_explicit_dir_char (ch)" "lp_explicit_type (chtype)")))
    (cc-repeat-edit s "bidi_explicit_dir_char (bidi_it->ch)" "lp_explicit_type (bidi_it->orig_type)" 4)))

(defun cc-rows ((s str)) str
  ; Reuse the already compared suffix like the prefix. Never swap rows
  ; across indices or through an overlap or a periodic fringe.
  (cc-replace s "    --i, --j;\n  last_new = i;"
"    {
      --i, --j;
      struct glyph_row *c = MATRIX_ROW (current_matrix, j);
      struct glyph_row *d = MATRIX_ROW (desired_matrix, i);
      if (i == j && !c->overlapped_p && !d->overlapped_p
          && !d->fringe_bitmap_periodic_p && !c->redraw_fringe_bitmaps_p)
        {
          assign_row (c, d);
          d->enabled_p = false;
        }
    }
  last_new = i;"))

(defun cc-display ((s str)) str
  (let* ((s (cc-replace s "/* Move IT to the next line start."
"/* The visible prefix alone cannot rule out directional controls or a
   composition later in the row. Bound both scans, including long lines
   without a newline, and defer all unfamiliar characters to Emacs. */
static bool
lp_plain_line (ptrdiff_t pos)
{
  ptrdiff_t start = pos;
  while (start > BEGV_BYTE && FETCH_BYTE (start - 1) != 10)
    if (pos - --start > 1024) return false;
  for (ptrdiff_t p = start; p < ZV_BYTE && p - start < 4096; )
    {
      int c = FETCH_CHAR (p);
      if (c == 10) return true;
      if (32 <= c && c <= 126) ++p;
      else if ((0x3041 <= c && c <= 0x3096) || (0x30a1 <= c && c <= 0x30fa)
               || (0x4e00 <= c && c <= 0x9fff) || c == 0x3001 || c == 0x3002)
        p += 3;
      else return false;
    }
  return false;
}

/* Move IT to the next line start."))
         (s (cc-replace s "  const int MAX_NEWLINE_DISTANCE = 500;"
"  /* For a plain truncated buffer, enter the existing newline shortcut
     immediately. A caller requesting the previous bidi state must walk.
     Keep the original iterator for strings, display substitutions, text
     properties, overlays, selective display and non-base direction. */
  const int MAX_NEWLINE_DISTANCE =
    (!bidi_it_prev && it->line_wrap == TRUNCATE && !it->selective
     && it->method == GET_FROM_BUFFER && !it->sp && !it->dp && !it->dpvec
     && NILP (it->string) && !it->s && !buffer_has_overlays ()
     && !buffer_intervals (current_buffer)
     && (!it->bidi_p || (it->bidi_it.scan_dir == 1
                         && it->bidi_it.paragraph_dir == L2R
                         && BIDI_AT_BASE_LEVEL (it->bidi_it)))
     && lp_plain_line (IT_BYTEPOS (*it)))
    ? 0 : 500;"))
         (s (cc-replace s "base = (cursor = BYTE_POS_ADDR (start_byte));"
"base = (cursor = BYTE_POS_ADDR (start_byte));
          if (!selective_display && count >= 8)
            cursor += lp_skip_lines (cursor, ceiling_addr - cursor, &count);"))
         (s (cc-replace s "base = (cursor = BYTE_POS_ADDR (start_byte - 1) + 1);"
"base = (cursor = BYTE_POS_ADDR (start_byte - 1) + 1);
          if (!selective_display && count <= -8)
            cursor -= lp_skip_lines (ceiling_addr, cursor - ceiling_addr, &count);")))
    (cc-edit s "      hashval = ((((hashval << 4)" "\n\n  return hashval;"
     "      {
        struct glyph const *g = &row->glyphs[area][k];
        hashval = lp_glyph_step (hashval, g->u.val, g->face_id, g->padding_p, g->type);
      }")))

(defun cc-sweep-limit ((s str)) node
  (let ((v (cc-between (cc-routine s "\nsweep_conses (void)") "start = i * BITS_PER_BITS_WORD;" "for (pos = start;")))
    (cc-body "lp_sweep_end" (cc-env "lim start BITS_PER_BITS_WORD")
      (cat3 "int stop = 0;" v "return stop;"))))
(defun cc-async-test ((s str)) str
  (cc-between (cc-routine s "\ncompute_non_keyboard_wait_mask (fd_set *mask)")
              "waiting_thread != current_thread)\n\tcontinue;\n      if (" ")\n\t{"))
(defun cc-async-predicate ((s str)) node
  (let* ((env (cc-env "flags FOR_READ KEYBOARD_FD"))
         (a (cc-replace (cc-async-test s) "fd_callback_info[fd].flags" "flags"))
         (b (cc-replace a "fd_callback_info[fd].flags" "flags")))
    (cc-def "lp_process_readable" env (cc-field env b))))
(defun cc-process ((s str)) str
  (let* ((s (cc-replace s (cc-async-test s)
          "lp_process_readable (fd_callback_info[fd].flags, FOR_READ, KEYBOARD_FD)"))
         (s (cc-replace s "static Lisp_Object chan_process[FD_SETSIZE];"
          "static Lisp_Object chan_process[FD_SETSIZE];

#ifdef HAVE_GNUTLS
/* Darwin stores the lowest descriptor in bit zero of the first word.
   Advance monotonically, rereading each word to preserve mask updates. */
static inline int
lp_next_ready (const fd_set *set, int start)
{
  _Static_assert (sizeof set->fds_bits[0] == 4, \"unexpected Darwin fd_set\");
  for (int i = start; i < FD_SETSIZE; i = (i | 31) + 1)
    {
      uint32_t word = lp_mask_tail ((uint32_t)set->fds_bits[i/32], i & 31);
      if (word)
        {
          int fd = (i & ~31) + __builtin_ctz (word);
          return fd < FD_SETSIZE ? fd : FD_SETSIZE;
        }
    }
  return FD_SETSIZE;
}
#endif"))
         (s (cc-edit s "for (channel = 0; channel < FD_SETSIZE; ++channel)" "struct Lisp_Process *p = XPROCESS (chan_process[channel]);"
          "for (channel = lp_next_ready (&Available, 0); channel < FD_SETSIZE;
               channel = lp_next_ready (&Available, channel + 1))
            if (! NILP (chan_process[channel]))
              {
                ")))
    s))
(defun cc-gc ((s str)) str
  (let ((s (cc-replace s "/* Pop and return a value from the mark stack"
           "#if USE_LSB_TAG
void lp_host_skip (struct mark_entry *);
NO_INLINE void
lp_host_skip (struct mark_entry *lp_entry)
{
      _Static_assert (Lisp_Int0 == 2 && Lisp_Int1 == 6 && GCTYPEBITS == 3, \"unexpected tag layout\");
          const Lisp_Object *p = lp_entry->u.values;
          _Static_assert (sizeof *p == 8 && Lisp_Float == 7, \"unexpected Lisp_Object layout\");
          ptrdiff_t count = 0;
          /* The empty hash slot is the null float sentinel. Nil is a
             symbol and must be visited normally until marked this cycle. */
          if (NILP (p[0]) || hash_unused_entry_key_p (p[0]))
            {
              bool skip_nil = symbol_marked_p (XBARE_SYMBOL (Qnil));
              while (count < lp_entry->n - 1
                     && ((skip_nil && NILP (p[count]))
                         || hash_unused_entry_key_p (p[count])
                         || FIXNUMP (p[count])))
                ++count;
            }
          else
            {
              if (!lp_fixnums (XLI (p[0]), XLI (p[1]), XLI (p[2]), XLI (p[3])))
                return;
              count = 4;
              while (lp_entry->n - count > 16 && lp_immediate16 (p + count))
                count += 16;
              while (lp_entry->n - count > 4
                     && lp_fixnums (XLI (p[count]), XLI (p[count+1]),
                                    XLI (p[count+2]), XLI (p[count+3])))
                count += 4;
              while (lp_entry->n - count > 1 && FIXNUMP (p[count]))
                ++count;
            }
          if (count)
            {
#if GC_REMEMBER_LAST_MARKED
              /* Keep exactly the final ring contents of scalar marking. */
              int keep = count < LAST_MARKED_SIZE ? count : LAST_MARKED_SIZE;
              int end = (last_marked_index + (count & (LAST_MARKED_SIZE-1))) & (LAST_MARKED_SIZE-1);
              int first = (end + LAST_MARKED_SIZE - keep) & (LAST_MARKED_SIZE-1);
              int part = keep < LAST_MARKED_SIZE-first ? keep : LAST_MARKED_SIZE-first;
              memcpy (last_marked + first, p + count - keep, part * sizeof *p);
              if (part < keep)
                memcpy (last_marked, p + count - keep + part, (keep - part) * sizeof *p);
              last_marked_index = end;
#endif
              lp_entry->u.values += count;
              lp_entry->n -= count;
            }
}
#endif

/* Pop and return a value from the mark stack")))
    (hp-adapt s)))
(defun cc-adapt ((dir str) (file str)) str
  (cc-adapt-into dir file (dp-context) (node "")))
(defun cc-adapt-into ((dir str) (file str) (ctx node) (out node)) str
  (let* ((src (cc-source dir file)) (s (dp-adapt-into src file ctx out)))
    (cc-with-header
      (cond ((= file "keyboard.c")
             (cc-edit-body s "\nmake_ctrl_char (int c)"
               "  _Static_assert (ctrl_modifier == 67108864 && shift_modifier == 33554432, \"unexpected key modifiers\");
  return (int) lp_ctrl (c);"))
            ((or (= file "syntax.c") (= file "floatfns.c") (= file "image.c"))
             (cc-family-adapt s file))
            ((= file "fns.c") (ts-host s))
            ((= file "insdel.c") (cc-buffer s))
            ((= file "character.c") (cc-characters s))
            ((= file "search.c") (cc-search s))
            ((= file "frame.c") (cc-frame-parameter s))
            ((= file "dispnew.c") (cc-rows s))
            ((= file "bidi.c") (cc-bidi-run (cc-bidi s)))
            ((= file "xdisp.c") (cc-display s))
            ((= file "nsterm.m") (cc-ns s))
            ((= file "font.c") (cc-char-font s))
            ((= file "macfont.m") (cc-font s))
            ((= file "process.c") (cc-process s))
            ((= file "alloc.c") (cc-gc s))
            ((dp-selected-in file (at ctx 0)) s)
            (else (error "unsupported translation unit") "")))))
(defun cc-packet ((file str) (text str)) unit
  (print (cat3 file "\t" (decimal (bytes text)))) (write text))
(defun cc-adapt-batch ((dir str) (files node)) unit
  (let* ((header (cc-source dir "lisp.h")) (out (dp-prefix header)) (ctx (dp-context)))
    (cc-packet "lisp.h" (dp-chartab-header header))
    ; Preserve the primitive registration order, independent of link order.
    (each (at ctx 0) (lambda ((row node)) unit
      (let* ((file (head row)) (text (cc-adapt-into dir file ctx out)))
        (cc-packet file (if (= file "alloc.c") (cat (flow-header) text) text)))))
    (cc-packet "primitives.lisp" (cat (join out "\n") "\n"))
    (each files (lambda ((entry node)) unit
      (let ((file (tag entry)))
        (unless (or (= file "lisp.h") (dp-selected-in file (at ctx 0)))
          (cc-packet file (cc-adapt-into dir file ctx (node "")))))))))
(defun cc-build-object ((source str) (dest str)) unit
  (require (and (/= source dest) (dialect-suffix dest ".o")) "core: expected a distinct .o path")
  (let* ((text (cc-convert (read-file source)))
         (ir (run-process (two "" (node "assembly") (node "-")) text))
         (assembler (two "as" (node "-arch") (node "arm64"))))
    (require (= (tag ir) "0") (get ir 1))
    (put assembler "-o") (put assembler dest) (put assembler "-")
    (let ((r (run-process assembler (get ir 0))))
      (require (= (tag r) "0") (get r 1)))))
(defun cc-main () unit
  (require (>= (argc) 2)
           "lispect-core convert FILE | build FILE -o OBJ | function FILE SIGNATURE NAME INPUTS | assembly LISPECT")
  (let ((op (arg 0)) (file (arg 1)))
    (cond
      ((= op "convert") (print (cc-convert (read-file file))))
      ((= op "build")
       (require (and (= (argc) 4) (= (arg 2) "-o")) "core: build FILE -o OUTPUT.o")
       (cc-build-object file (arg 3)))
      ((= op "translate")
       (print (cc-program file (arg 2)))
       (each (read-all "syntax.c floatfns.c image.c") (lambda ((unit-name node)) unit
         (print (cc-family (cc-source file (tag unit-name)) (tag unit-name) false))))
       (print (iv-text (cc-sweep-limit (cc-source file "alloc.c"))))
       (print (iv-text (cc-async-predicate (cc-source file "process.c"))))
       (print (cc-extra)))
      ((= op "function")
       (let* ((src (read-file file)) (sig (arg 2)) (env (cc-env (arg 4)))
              (def (cc-body (arg 3) env (cc-routine src sig))) (text (iv-text def)))
         (compile-file text (read-all text) "check" (compiler-options false))
         (print text)))
      ((= op "posix") (px-translate file))
      ((= op "posix-assembly") (px-assembly (read-file file)))
      ((= op "heap-ir") (write (cat (flow-header) (cc-adapt file "alloc.c"))))
      ((= op "defuns") (print (dp-source file)))
      ((= op "defun-ir") (dp-ir (read-file file)))
      ((= op "sort-ir") (ts-ir (read-file file)))
      ((= op "mark-ir") (ml-mark))
      ((or (= op "emacs-object") (= op "emacs-base")) (hp-emacs-object))
      ((= op "check-memory") (hp-memory-native 0 (read-file file) false false))
      ((= op "header") (cc-header (read-file file)) (print (cc-span-code)))
      ((= op "assembly") (cc-assembly (read-file file)))
      ((= op "font-lock") (write (cc-font-lock (read-file file))))
      ((= op "adapt-batch")
       (cc-adapt-batch file (fold (i 2 (argc)) (files (node "")) (add files (node (arg i))))))
      ((= op "adapt")
       (write (if (= (arg 2) "lisp.h") (dp-chartab-header (cc-source file "lisp.h"))
                (cc-adapt file (arg 2)))))
      (else (error "expected convert, build, translate, function, header, assembly or adapt")))))
(cc-main)
