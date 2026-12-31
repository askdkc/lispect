; Native compilation units for the macOS/arm64 Emacs 31.1.90 build.
; Use the loader's own ABI check, relocation table and GC roots.
; Only emit-eln and the reference tests request a printable C rendering.
(defun en-mode ((f node)) bool (> (size f) 9))
(defun en-blob ((name str) (s str)) str
  (cat4 "struct {long length; char data[" (decimal (+ 1 (bytes s))) (cat3 "];} " name "_blob={")
    (cat4 (decimal (+ 1 (bytes s))) "," (em-string s) "};\n")))
; The first 15 slots are the runtime helpers in src/comp.c. The remaining
; slots follow comp-subr-list. A change to this ABI requires a new target.
; Ask the actual target for its ABI, including the ordered primitive
; signatures. The prefix affects comp-abi-hash, but not the object layout.
; This profile is specific to the audited helper slots and Darwin layout.
; The trusted project driver supplies the complete response from its one
; bootstrap probe over stdin. Each worker still validates every ABI field.
(defun en-probe ((target str)) str
  (if (and (en-captured-mode) (= target "--profile-stdin"))
      (read-file "-")
    (en-query-target target)))
(defun en-query-target ((target str)) str
  (let ((cmd (node target)))
    (put cmd "-Q") (put cmd "--batch") (put cmd "--eval")
    (put cmd "(progn
      (unless (and (boundp 'comp-abi-hash) (boundp 'comp-subr-list)) (require 'comp))
      (let* ((print-length nil) (print-level nil) (print-circle nil)
             (rows (mapcar (lambda (f) (list (subr-name f) (subr-arity f))) comp-subr-list))
             (tail (member '(\"dbus-message-internal\" (4 . many)) rows))
             (cut 0))
        (when tail
          (unless (and (= (length rows) 1492)
                       (equal (take 7 tail)
                         '((\"dbus-message-internal\" (4 . many))
                           (\"dbus--registered-fds\" (0 . 0))
                           (\"dbus--fd-close\" (1 . 1))
                           (\"dbus--fd-open\" (1 . 1))
                           (\"dbus-get-unique-name\" (1 . 1))
                           (\"dbus--init-bus\" (1 . 2))
                           (\"kqueue-valid-p\" (1 . 1)))))
            (error \"Unexpected D-Bus primitive layout\"))
          (setq cut (- (length rows) (length tail))
                rows (append (take cut rows) (nthcdr 6 tail))
                cut (+ 15 cut)))
        (unless (= (length rows) 1486) (error \"Unexpected primitive count\"))
        (unless (and (equal (nth 1233 rows) '(\"compare-strings\" (6 . 7)))
                     (equal (nth 1247 rows) '(\"string-search\" (2 . 3)))
                     (equal (nth 1316 rows) '(\"aref\" (2 . 2)))
                     (equal (nth 1366 rows) '(\"vectorp\" (1 . 1))))
          (error \"Unexpected sequence access ABI\"))
        (prin1 (list emacs-version system-configuration most-positive-fixnum
          (native-comp-available-p) comp-abi-hash
          (secure-hash 'sha256 (prin1-to-string rows))
          (replace-regexp-in-string \"--prefix=[^ ]+\" \"\" system-configuration-options)
          cut))))")
    (let ((reply (run-process cmd "")))
      (require (= (tag reply) "0") (cat4 "E_ABI: cannot probe " target " " (get reply 1)))
      (get reply 0))))
(defun en-project-options () str
  (cat "--with-ns --enable-ns-self-contained --with-native-compilation=yes --with-tree-sitter --with-gnutls --without-mailutils "
       "CFLAGS=-O2 CPPFLAGS=-I/opt/homebrew/include 'LDFLAGS=-L/opt/homebrew/lib -L/opt/homebrew/lib/gcc/current'"))
(defun en-build-options ((options str)) bool
  ; Homebrew puts libgccjit in gcc/current. Configure quotes multi-flag values.
  (let ((base "--with-ns --with-native-compilation=yes --with-tree-sitter --with-gnutls  CFLAGS=-O2 CPPFLAGS=-I/opt/homebrew/include "))
    (or (= options (en-project-options))
        (= options (cat base "LDFLAGS=-L/opt/homebrew/lib"))
        (= options (cat base "'LDFLAGS=-L/opt/homebrew/lib -L/opt/homebrew/lib/gcc/current'")))))
(defun en-system ((machine str)) bool
  (or (= machine "aarch64-apple-darwin27.2.0") (= machine "aarch64-apple-darwin27.3.0")))
(defun en-config-string ((lines node) (name str)) str
  (let ((prefix (cat3 "#define " name " \"")) (value (node "")))
    (each lines (lambda ((line node)) unit
      (let ((text (tag line)))
        (when (begins text prefix)
          (require (and (not (found value)) (> (bytes text) (+ 1 (bytes prefix)))
                        (= (byte-at text (- (bytes text) 1)) 34))
                   (cat "E_ABI: invalid configuration field " name))
          (set-tag! value (slice text (bytes prefix) (- (bytes text) 1)))))))
    (require (found value) (cat "E_ABI: missing configuration field " name))
    (tag value)))
; Fail before importing any C units. The primitive table and loader hash
; are only available later, from the actual bootstrap executable.
(defun en-check-config ((header str)) unit
  (let ((lines (split-lines (cat header "\n"))))
    (require (and (= (en-config-string lines "PACKAGE_VERSION") "31.1.90")
                  (en-system (en-config-string lines "EMACS_CONFIGURATION")))
             "E_ABI: unsupported Emacs version or platform")
    (require (= (en-config-string lines "EMACS_CONFIG_OPTIONS") (en-project-options))
             "E_ABI: unexpected project configure options")
    (each (split-lines "HAVE_NS\nNS_SELF_CONTAINED\nHAVE_NATIVE_COMP\nHAVE_PDUMPER\n")
      (lambda ((key node)) unit
        (require (found (lookup lines (cat3 "#define " (tag key) " 1")))
                 (cat "E_ABI: missing project feature " (tag key)))))))
(defun en-layout ((profile str)) node
  (let* ((rows (read-all profile)) (row (if (= (size rows) 1) (at rows 0) (missing))))
    (require (and (group? row) (= (size row) 8)
                  (fold (i 0 7) (ok true)
                    (and ok (or (= i 2) (= i 3) (= (get row i) "\"")))))
             "E_ABI: invalid Emacs probe response")
    (require (and (= (get (at row 0) 0) "31.1.90")
                  (en-system (get (at row 1) 0))
                  (= (get row 2) "2305843009213693951") (= (get row 3) "t")
                  (= (get (at row 5) 0) "f002cc8024e9e7680ce143369fd93399546b5774f23e1c519f0e74136582f9ea")
                  (en-build-options (get (at row 6) 0)))
             "E_ABI: unsupported Emacs version, layout or primitive table")
    (let ((id (get (at row 4) 0)) (cut (get row 7)))
      (require (and (<= (bytes cut) 4) (integer? cut)
                    (or (= cut "0") (and (>= (integer cut) 15) (<= (integer cut) 1498))))
               "E_ABI: invalid relocation boundary")
      (require (and (= (bytes id) 8)
                    (fold (i 0 8) (ok true) (let ((c (byte-at id i)))
                      (and ok (or (and (>= c 48) (<= c 57)) (and (>= c 97) (<= c 102)))))))
               "E_ABI: invalid Emacs ABI ID")
      (two id (node (decimal (integer cut)))
           (node (if (and (= id "d071bfd0") (= cut "0")
                          (= (get (at row 6) 0) (en-project-options))) "buffer" ""))))))
; The direct buffer reader is specific to the checked NS port. Other
; accepted Emacs profiles keep their regular strict-motion loop.
(defun en-buffer-abi ((abi node)) bool (and (> (size abi) 1) (= (get abi 1) "buffer")))
(defun en-abi-id ((profile str)) str (tag (en-layout profile)))
; All imports, including the editor fast paths, use the same logical slots.
; Keep the actual loader hash and adjust the table index at C compile time.
(defun en-slot-macro ((abi node)) str
  (if (or (= (size abi) 0) (= (get abi 0) "0")) "#define LP_SLOT(i) (i)"
    (cat3 "#define LP_SLOT(i) ((i) + ((i) >= " (get abi 0) " ? 6 : 0))")))
(defun en-target () str
  (let ((chosen (node "")))
    (fold (i (if (or (= (arg 0) "abi") (= (arg 0) "emit-eln"))
                (if (= (arg 0) "abi") 1 2) 3) (argc)) (n 0)
      (let ((s (arg i)))
        (cond ((begins s "--emacs=")
               (require (and (not (found chosen)) (> (bytes s) 8)) "E_USAGE: expected one Emacs executable")
               (set-tag! chosen (slice s 8 (bytes s))))
              ((or (begins s "--deps=") (= s "-O0")
                   (and (= (arg 0) "eln-preload") (begins s "--inline="))) (progn0))
              (else (error (cat "E_USAGE: unknown ELN option " s)))) 0))
    (if (found chosen) (tag chosen) "emacs")))
(defun en-preamble ((abi node)) str
  (cat (en-blob "freloc_hash" (dialect-literal (tag abi)))
    (cat (en-blob "text_optim_qly" "((native-comp-speed . 2) (native-comp-debug . 0) (lispect . t))")
    (cat (en-slot-macro abi) "
#include <stdint.h>
#include <stddef.h>
typedef uint64_t V;
typedef int64_t I;
typedef __int128 Wide;
void *current_thread_reloc, *f_symbols_with_pos_enabled_reloc;
void **freloc_link_table;
V comp_unit;
#define R(i,t) ((t)freloc_link_table[LP_SLOT(i)])
#define F0(i) R(i,V(*)(void))()
#define F1(i,a) R(i,V(*)(V))(a)
#define F2(i,a,b) R(i,V(*)(V,V))(a,b)
#define F3(i,a,b,c) R(i,V(*)(V,V,V))(a,b,c)
#define MANY(i,n,...) R(i,V(*)(I,V*))(n,((V[]){__VA_ARGS__}))
#define FN(n,...) MANY(954,n,__VA_ARGS__)
#define NIL ((V)0)
#define TRUE d_reloc[0]
#define FIX(x) ((((V)(x))<<2)|2)
#define INT(x) (((I)(x))>>2)
#define ISINT(x) (((x)&3)==2)
#define ISCONS(x) (((x)&7)==3)
#define ISSTR(x) (((x)&7)==4)
#define ISVEC(x) (((x)&7)==5 && F1(1381,x)!=NIL)
#define BOOL(x) ((x)?TRUE:NIL)
#define TRUTH(x) ((x)!=NIL)
#define READ(i) F1(1019,d_reloc_eph[i])
#define NARROW(x) (ISINT(x)&&(V)(INT(x)+536870912)<1073741824)
#define SUBR(i,a,b,c,d,e,u) R(i,V(*)(V,V,V,V,V,V,V))(a,b,c,d,NIL,e,u)
#define POLL() do{ R(13,void(*)(void))(); R(14,void(*)(void))(); }while(0)
#define UNBIND(n) R(4,V(*)(V))(FIX(n))
"))))
; Unit fields: literal source strings (ephemeral), definitions, startup
; instructions, documentation, lambda roots, source-level function table.
; Slot 15 requests the ASCII helper only in units which use it.
(defun en-context () node
  (let ((u (node "0")))
    (fold (i 0 9) (k 0) (put u "") 0) (push! u (en-editor-imports)) (push! u (node ""))
    (push! u (node "")) (push! u (node "")) (push! u (node "")) (put u "0") (put u "") u))
; The loader and pdumper populate d_reloc from the GC-rooted data_vec.
; Only ordinary interned symbols can move from top_level_run to that
; earlier reader. Exclude shorthand expansion, numbers and reader syntax.
(defun en-static-symbol ((u node) (s str)) bool
  (and (found (at u 12)) (> (bytes s) 0)
       (fold (i 0 (bytes s)) (ok true)
         (let ((b (byte-at s i)))
           (and ok (or (and (>= b 97) (<= b 122)) (and (>= b 65) (<= b 90)) (= b 95)
                       (and (> i 0) (or (= b 45) (and (>= b 48) (<= b 57))))))))))
(defun en-symbol-ref ((u node) (s str)) str
  (let* ((symbols (at u 12)) (table (at u 13)) (entry (named-lookup table s))
         (id (if (found entry) (get entry 0) (decimal (size symbols)))))
    (unless (found entry)
      (put symbols s) (name-insert table (one s (node id))))
    (cat3 "LP_SYMBOL(" id ")")))
(defun en-text ((u node) (raw str)) str
  (let* ((pool (at u 0)) (id (decimal (size pool))))
    (put pool (dialect-literal raw)) id))
(defun en-read ((u node) (raw str)) str
  (if (en-static-symbol u raw) (en-symbol-ref u raw)
    (cat3 "READ(" (en-text u raw) ")")))
(defun en-string ((u node) (s str)) str (en-read u (dialect-literal s)))
(defun en-start ((u node) (line-text str)) unit (put (at u 2) line-text))
(defun en-constant ((slot i64)) str
  (require (>= slot 0) "E_ELN: negative constant index")
  (cat3 "LP_CONST(" (decimal slot) ")"))
(defun en-finish ((u node) (abi node)) str
  (let* ((pool (at u 0)) (n (pos u)) (lambdas (size (at u 4))) (out (node ""))
         (symbols (at u 12)) (slots (node "")) (reserved (node "")))
    (fold (i 0 n) (k 0) (put slots "nil") 0)
    (fold (i 0 lambdas) (k 0) (put reserved "nil") 0)
    ; Lambda slot numbers are part of the dump ABI. Append symbols after
    ; them, once the final number of closures is known.
    (each symbols (lambda ((s node)) unit (put reserved (tag s))))
    (put out (en-preamble abi))
    (put out (cat "#define LP_SLOTS " (decimal n)))
    (put out (cat "#define LP_SYMBOL_BASE " (decimal (+ 2 lambdas))))
    (put out (cat "#define LP_SYMBOLS " (decimal (size symbols))))
    (put out (cat3 "static unsigned char dynamic_slot[" (decimal (+ 1 (pos (at u 14)))) "];"))
    (put out (cat4 "V d_reloc[" (decimal (+ 2 (size reserved))) "],d_reloc_eph["
                        (cat (decimal (+ 1 (size pool))) "];")))
    (put out (en-operations))
    (when (found (at u 15)) (put out (en-ascii-reference)) (put out (en-ascii-helper (en-buffer-abi abi))))
    (put out (en-blob "text_data_reloc" (cat4 "[t [" (join slots " ") "] " (cat (join reserved " ") "]"))))
    (put out (en-blob "text_data_reloc_eph" (cat3 "[" (join pool " ") "]")))
    (put out (en-blob "text_data_fdoc" (cat3 "[" (join (at u 3) " ") "]")))
    (put out (join (at u 1) "\n"))
    (put out "V top_level_run(V unit){")
    (put out (join (at u 2) "\n"))
    (put out "return TRUE;}")
    (join out "\n")))
(defun en-register ((u node) (sym str) (label str) (ps node) (idx i64)) str
  (let* ((docs (at u 3)) (slot (decimal (size docs))) (args (node ""))
         (modes (if (or (< (size ps) 5) (= (get ps 4) "")) "nil" (get ps 4)))
         (meta (if (> (size ps) 5)
                   ; Register (interactive (funcall THUNK)) as data. The
                   ; thunk is GC-visible and is never run at load time.
                   (cat4 "MANY(1125,3,FIX(" slot "),MANY(1125,2,"
                     (cat4 (en-read u "interactive") ",MANY(1125,2," (en-read u "funcall")
                       (cat4 "," (get ps 5) "))," (cat (en-read u modes) ")"))))
                   (en-read u (cat4 "(" slot " "
                     (cat4 (if (= (get ps 2) "") "nil" (cat3 "(interactive " (get ps 2) ")"))
                           " " modes ")"))))))
    (put docs (get ps 3))
    (put args (if (< idx 0) "1039" "1040"))
    (put args (if (< idx 0) (en-read u sym) (cat3 "FIX(" (decimal idx) ")")))
    (put args (en-string u label))
    (put args (cat3 "FIX(" (get ps 0) ")"))
    (put args (if (= (get ps 1) "emacs_variadic_function") "NIL" (cat3 "FIX(" (get ps 1) ")")))
    (put args meta) (put args "unit")
    (cat3 "SUBR(" (join args ",") ")")))
(defun en-many ((ps node)) bool (or (= (get ps 1) "emacs_variadic_function") (> (pos (at ps 1)) 8)))
(defun en-compile ((source str) (output str) (u node) (abi node)) unit
  (require (and (/= source output) (dialect-suffix output ".eln")) "expected a distinct .eln output")
  (mo-write (ma-eln u abi) output))

(defun en-small ((i i64)) bool
  (and (>= i -2305843009213693952) (<= i 2305843009213693951)))
(defun en-attach ((f node) (u node) (base str)) unit
  (push! f u) (put f base) (push! f (node "")) (push! f (node ""))
  (put f "0") (put f "0") (push! f (node "")))
; Binding flags are per definition even for symbols shared by the unit.
; Slot 15 is the smaller pool of values constructed at load time.
(defun en-flag-index ((f node) (id str)) str
  (decimal (+ (pos (at (at f 9) 14)) (integer id))))
(defun en-pool-index ((f node) (s str)) i64
  (+ (integer (get f 10)) (integer (em-entry (at f 15) s))))
; Keep the peak for the array size and the cumulative allocation count
; for stable helper labels. Only the temporary cursor can move backwards.
(defun en-reclaim ((f node) (mark i64)) unit
  (when (and (en-mode f) (en-captured-mode) (> (pos f) mark))
    (when (> (pos f) (pos (at f 13))) (move (at f 13) (pos f)))
    (em-advance (at f 14) (- (pos f) mark))
    (move f mark)))
(defun en-position ((f node)) str
  (if (en-mode f) (decimal (+ (pos f) (pos (at f 14)))) (tag f)))
; Capture the original compiler's special variables in the generated
; code. A mutable flag set by top_level_run is lost on dump relocation.
(defun en-declaration ((f node) (form node)) unit
  (fold (i 1 (size form)) (n 0)
    (let ((clause (at form i)))
      (when (= (head clause) "lispect-special")
        (fold (j 1 (size clause)) (k 0)
          (let ((name (get clause j)))
            (require (and (or (em-name? name) (em-escaped-symbol f name)) (not (found (lookup (at f 3) name))))
                     "invalid dynamic local declaration")
            (put (at f 12) name) 0))) 0))
  (progn0))
(defun en-special ((f node) (name str)) bool
  (found (lookup (at f 12) name)))
(defun en-label ((f node)) str (cat "lp_" (get f 8)))
(defun en-function ((f node) (ps node)) str
  (let ((names (node "")) (values (node "")) (out (node "")))
    (unless (en-many ps)
      (fold (i 0 (pos (at ps 1))) (j 0)
        (put names (cat "V t" (decimal i))) (put values (cat "t" (decimal i))) 0))
    (put out (cat4 "V " (en-label f) "(" (if (en-many ps) "I n,V*a" (if (= (size names) 0) "void" (join names ",")))))
    (put out "){unsigned ticks=0;")
    (unless (en-many ps)
      (put out (cat4 "const I n=" (get ps 1) ";V a[]={" (if (= (size values) 0) "0" (join values ","))))
      (put out "};"))
    (put out (cat3 "V v[" (decimal (+ 1 (dt-max (pos f) (pos (at f 13))))) "];"))
    (put out "lp_entry:;")
    (put out (join (at f 0) "\n"))
    (put out "}") (join out "\n")))
; Emacs 31 dispatches a finite maximum above eight via aMANY. Keep
; the real maximum for func-arity. funcall_subr checks only the minimum
; on this path, so reject excess arguments before evaluating any body.
(defun en-wide-fixed ((ps node)) bool
  (and (/= (get ps 1) "emacs_variadic_function") (> (pos (at ps 1)) 8)))
(defun en-limit-arguments ((f node) (ps node) (callee str)) unit
  (let* ((signal (em-ref f "signal")) (wrong (em-ref f "wrong-number-of-arguments"))
         (check (cat4 "if(n>" (get ps 1) "){FN(3,"
                 (cat4 signal "," wrong (cat3 ",MANY(1125,2," callee ",FIX(n)));return NIL;}"))))
         (lines (one "" (node check))))
    (each (at f 0) (lambda ((line node)) unit (push! lines line)))
    (set-at! f 0 lines)))
(defun en-lambda ((child node) (ps node)) str
  (let* ((u (at child 9)) (idx (+ 2 (size (at u 4)))))
    (when (= (size ps) 2) (put ps ""))
    (when (= (size ps) 3) (put ps "nil") (put ps ""))
    (put (at u 4) (en-label child))
    (when (en-wide-fixed ps)
      (en-limit-arguments child ps (cat3 "d_reloc[" (decimal idx) "]")))
    (put (at u 1) (en-function child ps))
    (en-start u (cat (en-register u "" (en-label child) ps idx) ";"))
    (when (en-captured-mode)
      (en-start u (cat4 "FN(2," (en-read u "lispect--collect-inner") ",d_reloc[" (cat (decimal idx) "]);"))))
    (cat3 "d_reloc[" (decimal idx) "]")))
(defun en-interactive ((f node) (expr node)) str
  ; Interactive arguments are computed before binding command parameters.
  ; Share the relocation pool but start with an empty lexical environment.
  (let ((child (em-frame (cat (get f 8) "_args"))))
    (fold (i 1 5) (k 0) (set-at! child i (at f i)) 0)
    (en-attach child (at f 9) (get f 10))
    (set-at! child 15 (at f 15))
    (set-at! child 12 (at f 12))
    (when (found (at f 6)) (set-tag! (at child 6) "cells"))
    (let ((arg-value (em-expr child (node "") expr)))
      (em-line child (cat3 "return " arg-value ";")))
    (en-lambda child (two "" (node "0") (node "0")))))
(defun en-slow ((f node) (op str) (args node)) str
  (em-entry (at f 2) op)
  (let ((args2 (one "" (node (em-ref f op)))))
    (each args (lambda ((a node)) unit (push! args2 a)))
    (cat4 "FN(" (decimal (size args2)) "," (cat (join args2 ",") ")"))))
(defun en-unary ((f node) (op str) (a str) (slow str)) str
  (cond
    ((or (= op "not") (= op "null")) (cat3 "BOOL(!" a ")"))
    ((= op "consp") (cat3 "BOOL(ISCONS(" a "))"))
    ((= op "listp") (cat4 "BOOL(!" a "||ISCONS(" (cat a "))")))
    ((= op "stringp") (cat3 "BOOL(ISSTR(" a "))"))
    ((= op "vectorp") (cat3 "BOOL(ISVEC(" a "))"))
    ((= op "integerp") (cat4 "ISINT(" a ")?TRUE:F1(1393," (cat a ")")))
    ((= op "symbol-value") (cat3 "F1(1342," a ")"))
    ((= op "symbol-function") (cat3 "F1(1357," a ")"))
    ((= op "symbol-name") (cat3 "F1(1354," a ")"))
    ((= op "1+") (cat3 "lp_inc(" a ")"))
    ((= op "1-") (cat3 "lp_dec(" a ")"))
    ((= op "length") (cat3 "lp_length(" a ")"))
    ((= op "zerop") (cat4 "ISINT(" a (cat3 ")?BOOL(" a "==FIX(0)):") slow))
    ((= op "car") (cat3 "F1(1363," a ")"))
    ((= op "cdr") (cat3 "F1(1362," a ")"))
    ((= op "car-safe") (cat3 "F1(1361," a ")"))
    ((= op "cdr-safe") (cat3 "F1(1360," a ")"))
    (else slow)))
(defun en-bin ((op str) (a str) (b str) (slow str)) str
  (let ((pair (cat3 a "," b)))
    (cond
      ((= op "eq") (cat3 "lp_eq(" pair ")"))
      ((= op "cons") (cat3 "F2(1126," pair ")"))
      ((= op "memq") (cat3 "F2(1224," pair ")"))
      ((= op "set") (cat3 "F2(1341," pair ")"))
      ((= op "setcar") (cat3 "F2(1359," pair ")"))
      ((= op "setcdr") (cat3 "F2(1358," pair ")"))
      ((= op "aref") (cat3 "lp_aref(" pair ")"))
      ((= op "elt") (cat3 "lp_elt(" pair ")"))
      ((= op "string-equal") (cat3 "F2(1249," pair ")"))
      ((= op "substring") (cat3 "F3(1232," pair ",NIL)"))
      ((= op "+") (cat3 "lp_add(" pair ")"))
      ((= op "-") (cat3 "lp_sub(" pair ")"))
      ((= op "*") (cat3 "lp_mul(" pair ")"))
      ((= op "%") (cat3 "lp_rem(" pair ")"))
      ((= op "mod") (cat3 "lp_mod(" pair ")"))
      ((= op "/") (cat3 "lp_div(" pair ")"))
      ((or (iv-compare? op) (= op "=") (= op "/="))
       (cat4 (cat4 "(ISINT(" a ")&&ISINT(" b) "))?BOOL("
         (cat4 "(I)" a (cond ((= op "=") "==") ((= op "/=") "!=") (else op)) (cat "(I)" b))
         (cat "):" slow)))
      (else slow))))
; Direct imports for editing primitives, taken from the target's
; comp-subr-list. Fields: name, relocation index, min and max arity.
(defun en-editor-imports () node
  (let ((rows (read-all "
    (invisible-p 217 1 1) (previous-single-char-property-change 364 2 4)
    (get-char-property 369 2 3) (get-text-property 370 2 3)
    (backward-prefix-chars 459 0 0) (skip-syntax-backward 463 1 2)
    (skip-syntax-forward 464 1 2) (skip-chars-backward 465 1 2)
    (skip-chars-forward 466 1 2) (forward-word 467 0 1) (char-syntax 473 1 1)
    (match-end 569 1 1) (match-beginning 570 1 1) (re-search-forward 575 1 4)
    (search-forward 577 1 4) (set-marker 671 2 3) (current-column 686 0 0)
    (narrow-to-region 703 2 2) (delete-region 706 2 2) (replace-region-contents 709 3 6)
    (char-before 735 0 1) (char-after 736 0 1) (preceding-char 737 0 0)
    (following-char 738 0 0) (eolp 739 0 0) (bolp 740 0 0) (eobp 741 0 0)
    (bobp 742 0 0) (buffer-size 751 0 1) (line-end-position 756 0 1)
    (line-beginning-position 757 0 1) (constrain-to-field 758 2 5)
    (field-end 762 0 3) (field-beginning 763 0 3) (point 766 0 0)
    (point-marker 768 0 0) (goto-char 776 1 1) (end-of-line 807 0 1)
    (beginning-of-line 808 0 1) (forward-line 809 0 1) (backward-char 810 0 1)
    (forward-char 811 0 1) (line-number-at-pos 1260 0 2)")))
    (each rows (lambda ((r node)) unit (set-tag! r (head r))))
    (name-index rows)))
(defun en-import-call ((row node) (args node)) str
  (let ((sig (node "")) (actual (copy args)))
    (fold (i 0 (pos (at row 3))) (j 0)
      (put sig "V") (when (>= i (size args)) (put actual "NIL")) 0)
    (cat4 "R(" (get row 1) ",V(*)("
      (cat4 (if (= (size sig) 0) "void" (join sig ",")) "))(" (join actual ",") ")"))))
(defun en-call ((f node) (op str) (args node)) str
  (let* ((n (size args)) (slow (en-slow f op args)) (g (lookup (at (at f 9) 5) op))
         (builtin (named-lookup (at (at f 9) 9) op))
         (expr (cond
           ((and (found builtin) (>= n (pos (at builtin 2))) (<= n (pos (at builtin 3))))
            (en-import-call builtin args))
           ((and (found g) (= n (if (= (get g 0) "length") 1 2)))
            (en-dispatch f g op args slow))
           ((= op "list") (if (= n 0) "NIL" (cat4 "MANY(1125," (decimal n) "," (cat (join args ",") ")"))))
           ((and (= op "funcall") (> n 0)) (cat4 "FN(" (decimal n) "," (cat (join args ",") ")")))
           ((and (= op "substring") (= n 3)) (cat3 "F3(1232," (join args ",") ")"))
           ((and (= n 0) (= op "point-min")) "F0(749)")
           ((and (= n 0) (= op "point-max")) "F0(750)")
           ((and (= n 0) (= op "buffer-string")) "F0(770)")
           ((and (= n 1) (= op "set-buffer")) (cat3 "F1(885," (get args 0) ")"))
           ((and (= n 1) (= op "insert")) (cat3 "MANY(734,1," (get args 0) ")"))
           ((and (= op "-") (= n 3))
            (cat4 "lp_sub(lp_sub(" (get args 0) "," (cat4 (get args 1) ")," (get args 2) ")")))
           ((= n 1) (en-unary f op (get args 0) slow))
           ((= n 2) (en-bin op (get args 0) (get args 1) slow))
           (else slow))))
    (em-save f expr)))
; Only read vector contents after testing the ordinary vector header and
; the unsigned index. A pseudo-vector, negative index or bignum goes to
; Emacs, as do type errors and all out-of-range integer results.
(defun en-operations () str
  "
#define FITS(z) ((z)>=-((Wide)1<<61)&&(z)<((Wide)1<<61))
// Each generated index is constant. Reject invalid slots at compile time
// and check the live relocation vector before borrowing a single element.
#define LP_CONST(i) ((void)sizeof(char[(V)(i)<LP_SLOTS?1:-1]),lp_constant(i))
#define LP_SYMBOL(i) ((void)sizeof(char[(V)(i)<LP_SYMBOLS?1:-1]),d_reloc[LP_SYMBOL_BASE+(i)])
static inline V lp_constant(V i){
  V pool=d_reloc[1];
  if(!ISVEC(pool)||F1(1257,pool)!=FIX(LP_SLOTS)||i>=LP_SLOTS)__builtin_trap();
  return F2(1331,pool,FIX(i));
}
extern V internal_catch(V,V(*)(V),V);
static V lp_catch_body(V closure){return FN(1,closure);}
extern V internal_condition_case_n(V(*)(I,V*),I,V*,V,V(*)(V,I,V*));
// Position-bearing symbols are pseudovectors. Only those comparisons
// can require Emacs's dynamic symbols-with-pos-enabled handling.
static inline V lp_eq(V a,V b){
  if(a==b)return TRUE;
  return ((a&7)==5 || (b&7)==5) ? F2(1401,a,b) : NIL;
}
static inline V lp_inc(V a){return ISINT(a)&&a!=FIX(2305843009213693951L)?a+4:F1(1308,a);}
static inline V lp_dec(V a){return ISINT(a)&&a!=FIX(-2305843009213693952L)?a-4:F1(1307,a);}
static inline V lp_add(V a,V b){
  if(ISINT(a)&&ISINT(b)){I z=INT(a)+INT(b);if(FITS(z))return FIX(z);}
  return MANY(1321,2,a,b);
}
static inline V lp_sub(V a,V b){
  if(ISINT(a)&&ISINT(b)){I z=INT(a)-INT(b);if(FITS(z))return FIX(z);}
  return MANY(1320,2,a,b);
}
static inline V lp_mul(V a,V b){
  if(ISINT(a)&&ISINT(b)){Wide z=(Wide)INT(a)*INT(b);if(FITS(z))return FIX(z);}
  return MANY(1319,2,a,b);
}
static inline V lp_div(V a,V b){
  if(ISINT(a)&&ISINT(b)&&INT(b)){I z=INT(a)/INT(b);if(FITS(z))return FIX(z);}
  return MANY(1318,2,a,b);
}
static inline V lp_rem(V a,V b){
  if(ISINT(a)&&ISINT(b)&&INT(b))return FIX(INT(a)%INT(b));
  return F2(1317,a,b);
}
static inline V lp_mod(V a,V b){
  if(ISINT(a)&&ISINT(b)&&INT(b)){I z=INT(a)%INT(b);return FIX(z&&((z<0)!=(INT(b)<0))?z+INT(b):z);}
  return F2(1316,a,b);
}
static inline V lp_cell(V x){return F1(1363,x);}
static inline V lp_length(V a){return F1(1257,a);}
static inline V lp_aref(V a,V b){return F2(1331,a,b);}
static inline V lp_elt(V a,V b){return F2(1226,a,b);}
static void lp_cache(V sym,V property,I j){
  V g=F2(1212,sym,property);
  if(!F1(1380,g)||F1(1257,g)!=FIX(6))return;
  V m=F2(1331,g,FIX(3)), fn=F1(1357,sym);
  if(!ISCONS(m)||F1(1362,m)||!fn||fn!=F2(1331,g,FIX(5)))return;
  F3(1330,d_reloc[1],FIX(j),fn);
  F3(1330,d_reloc[1],FIX(j+1),g);
  F3(1330,d_reloc[1],FIX(j+2),m);
}
static inline int lp_current(V sym,V fn,V generic,V methods){
  return fn && fn==F1(1357,sym) && methods==F2(1331,generic,FIX(3));
}
// Keep strings tagged across calls. The imported string-search handles
// both byte encodings without changing match data.
static int lp_positive(V regex,V slash,V star,V question){
  if(!ISSTR(regex)||F1(1257,regex)==FIX(0))return 0;
  I c=INT(F2(1331,regex,FIX(0)));
  if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')))return 0;
  return !F3(1262,slash,regex,NIL)&&!F3(1262,star,regex,NIL)&&!F3(1262,question,regex,NIL);
}
static int lp_preloaded(V sym,V unit_file,V needle){
  V fn=F1(1357,sym);
  if(!F1(1372,fn))return 0;
  V unit=F1(1299,fn);
  if(!unit||!F2(1249,F1(1303,fn),F1(1354,sym)))return 0;
  V file=FN(2,unit_file,unit);
  return ISSTR(file)&&F3(1262,needle,file,NIL)!=NIL;
}
")
; Protect the current buffer and its cleanup using the same specpdl
; helpers as Emacs. Errors and throws then unwind via the host.
(defun en-thunk ((f node) (env node) (body node) (from i64) (var str)) str
  (let* ((params (if (= var "") (node "(") (one "(" (node var))))
         (fn (fold (i from (size body)) (d (two "(" (node "lambda") params)) (add d (at body i)))))
    (when (= (size fn) 2) (put fn "nil"))
    (em-lambda f env fn)))
(defun en-form ((f node) (env node) (x node) (from i64) (name str)) str
  (let* ((thunk (en-thunk f env x from name)) (args (one "" (node (em-ref f "funcall")))))
    (put args (em-two f "list" (em-ref f "quote") thunk))
    (when (/= name "") (put args (em-ref f name)))
    (em-call f "list" args)))
(defun en-handled ((f node) (env node) (x node)) str
  (let* ((catching (= (head x) "catch")) (var (if catching "" (get x 1)))
         (arg1 (if catching (em-two f "list" (em-ref f "quote") (em-expr f env (at x 1)))
                         (em-ref f var)))
         (body (if catching (en-form f env x 2 "")
                 (en-form f env (one "(" (at x 2)) 0 "")))
         (args (two "" (node (em-ref f (head x))) (node arg1))))
    (put args body)
    (unless catching
      (fold (i 3 (size x)) (n 0)
        (let ((cl (at x i)))
          (if (or (not (group? cl)) (= (size cl) 0) (= (head cl) ":success"))
            (progn (em-reject f "condition-clause") (progn0))
            (put args (em-two f "list" (em-ref f (iv-text (at cl 0)))
                         (en-form f env cl 1 (if (= var "nil") "" var))))) 0)))
    (em-save f (cat3 "F2(956," (em-call f "list" args) ",TRUE)"))))
(defun en-protect ((f node) (env node) (x node)) str
  (let ((op (head x)))
    (cond ((en-single-handler x) (en-condition f env x))
          ((= op "catch")
           (let* ((tag-value (em-save f (em-expr f env (at x 1))))
                  (closure (en-thunk f env x 2 "")))
             (em-save f (cat4 "internal_catch(" tag-value ",lp_catch_body," (cat closure ")")))))
          ((= op "condition-case") (if (en-captured-mode) (en-multiple f env x) (en-handled f env x)))
          (else
      (let ((tmp (= op "with-temp-buffer")) (current (= op "with-current-buffer"))
            (unwind (= op "unwind-protect")))
        (cond
          ((= op "save-excursion") (em-line f "R(3,void(*)(void))();"))
          ((= op "save-restriction") (em-line f "R(5,void(*)(void))();"))
          (unwind
            ; cconv emits an already-closed function for the cleanup.
            (let ((cleanup (if (and (en-captured-mode) (= (size x) 4) (= (get x 2) ":fun-body"))
                               (em-expr f env (at x 3)) (en-thunk f env x 2 ""))))
              (em-line f (cat3 "R(11,void(*)(V))(" cleanup ");"))))
          ((= op "save-match-data")
           (let* ((old (em-call f "match-data" (node "")))
                  (quoted (em-two f "list" (em-ref f "quote") old))
                  (action (em-two f "list" (em-ref f "set-match-data") quoted)))
             (em-line f (cat3 "R(11,void(*)(V))(" (em-one f "list" action) ");"))))
          (else
            (em-line f "R(9,void(*)(void))();")
            (when current (em-one f "set-buffer" (em-expr f env (at x 1))))
            (when tmp
              (let* ((b (em-save f (cat3 "F2(907,F2(905," (em-ref f "\" *temp*\"") ",NIL),TRUE)")))
                     (action (em-two f "list" (em-ref f "kill-buffer") b)))
                (em-line f (cat3 "R(11,void(*)(V))(" (em-one f "list" action) ");"))
                (em-one f "set-buffer" b)))))
        (let ((v (if unwind (em-expr f env (at x 1)) (em-seq f env x (if current 2 1)))))
          (em-line f (if tmp "UNBIND(2);" "UNBIND(1);")) v))))))
; Turn a direct recursive tail branch into a back edge. Evaluate actuals
; first. If the symbol was rebound, dispatch through its current function.
(defun en-body ((f node) (env node) (form node) (start i64) (ps node)) str
  (let ((x (if (< start (size form)) (at form start) (missing))) (name (get form 1)))
    (if (and (= (head form) "defun") (not (found (at f 6))) (= (size form) (+ start 1))
             (not (en-many ps)) (= (get ps 0) (get ps 1)) (iv-arity x "if" 3)
             (iv-arity (at x 3) name (pos (at ps 1))))
      (let ((test (em-expr f env (at x 1))) (call (at x 3)) (args (node "")))
        (em-line f (cat3 "if(" test "){"))
        (em-line f (cat3 "return " (em-expr f env (at x 2)) ";}"))
        (fold (i 1 (size call)) (k 0) (put args (em-save f (em-expr f env (at call i)))) 0)
        (set-tag! (at f 11) "self")
        (em-line f (cat4 "if(" (en-constant (- (integer (get f 10)) 1)) "==F1(1357," (cat (em-ref f name) ")){")))
        (fold (i 0 (size args)) (k 0) (em-set f (cat3 "a[" (decimal i) "]") (get args i)) 0)
        (em-poll f)
        (em-line f "goto lp_entry;}")
        (en-slow f name args))
      (em-seq f env form start))))

; Registration only emits fixed identifiers. Source text goes into
; read-only, escaped data, never the instruction stream.
(defun en-host ((u node) (raw str) (lex bool)) str
  (cat4 "F2(956," (en-read u raw) "," (if lex "TRUE);" "NIL);")))
; Literal accessors can only be named functions or closed native
; lambdas. Their relocations exist before the shared cons is constructed.
(defun en-accessor ((f node) (x node)) str
  (cond
    ((and (iv-arity x "function" 1) (em-name? (get x 1)))
     (en-read (at f 9) (get x 1)))
    ((and (= (head x) "internal-make-closure") (>= (size x) 5)
          (or (group? (at x 1)) (= (get x 1) "nil")) (= (get x 2) "nil")
          (or (= (get x 3) "nil") (begins (get x 3) "\"")))
     (em-lambda-body f (node "") x 4 true))
    (else (em-reject f "literal-accessor"))))
(defun en-function-pair ((f node) (x node)) str
  (if (not (and (= (size x) 4) (integer? (get x 1)) (>= (pos (at x 1)) 0)))
      (em-reject f "literal-pair")
    (let* ((key (cat "#:lispect-pair-" (iv-text x))) (ref (em-ref f key))
           (entry (lookup (at f 1) key)))
      (when (= (size entry) 1)
        (let* ((getter (en-accessor f (at x 2))) (setter (en-accessor f (at x 3))))
          (put entry (cat4 "F2(1126," getter "," (cat setter ")")))))
      ref)))
(defun en-guard ((u node) (f node)) str
  (let ((guards (node "")))
    (each (at f 1) (lambda ((entry node)) unit
      (let* ((s (tag entry)) (direct (en-static-symbol u s)) (i (if direct 0 (en-pool-index f s)))
             (v (if direct (en-symbol-ref u s) (en-constant i))))
        (unless direct
          (let ((value (cond
                       ((and (en-captured-mode) (begins s "#:lispect-catch-") (> (size entry) 1))
                        (cat4 "FN(2," (en-read u "make-symbol") "," (cat (en-read u (get entry 1)) ")")))
                       ((and (en-captured-mode) (begins s "#:lispect-pair-") (> (size entry) 1))
                        (get entry 1))
                       (else (en-read u s)))))
            (en-start u (cat4 "F3(1330,d_reloc[1],FIX(" (decimal i) ")," (cat value ");")))))
        ; Library capture has already classified special locals and
        ; ruled out special parameters in the byte compilation environment. A later
        ; defvar in an unrelated package must not change their scope.
        (when (and (not (en-captured-mode)) (> (size entry) 1))
          (en-start u (cat4 "dynamic_slot[" (en-flag-index f (get entry 0)) "]=!!F1(941," (cat v ");"))))
        (when (found (lookup (at f 2) s))
          (put guards (cat3 "!FN(2,macrop," (cat v ")&&!FN(2,specialp,") (cat v ")"))))
        (when (and (not (en-captured-mode)) (found (lookup (at f 3) s))) (put guards (cat3 "!F1(941," v ")"))))))
    (if (= (size guards) 0) "1" (join guards "&&"))))
; Both dump and on-demand units have already passed scope analysis.
; Only on-demand libraries defer their top-level defalias to load time.
(defun en-check-mode () bool
  (or (= (arg 0) "check-preload") (= (arg 0) "check-library")))
(defun en-captured-mode () bool
  (or (en-check-mode) (= (arg 0) "eln-preload") (en-library-mode)))
(defun en-library-mode () bool
  (or (= (arg 0) "check-library") (= (arg 0) "eln-library") (= (arg 0) "eln-library-batch")))
(defun en-install ((u node) (f node) (x node) (ps node)) str
  (cond
    ((em-directive? (head x)) (cat (en-label f) "()"))
    ((en-library-mode)
     ; Keep each subr GC-visible in its own relocation slot. The library
     ; binds it at the original defalias, never while loading this unit.
     (let* ((slot (+ 2 (size (at u 4)))) (v (cat3 "d_reloc[" (decimal slot) "]")))
       (put (at u 4) (en-label f))
       (en-start u (cat (en-register u "" (en-label f) ps slot) ";"))
       (when (= (get f 11) "self")
         (en-start u (cat4 "F3(1330,d_reloc[1],FIX(" (tag u) ")," (cat v ");"))))
       (cat4 "FN(3," (en-read u "lispect--collect") "," (cat4 (en-read u (get x 1)) "," v ")"))))
    ((= (head x) "defmacro")
     (let ((slot (+ 2 (size (at u 4)))))
       (put (at u 4) (en-label f))
       (en-start u (cat (en-register u "" (en-label f) ps slot) ";"))
       (cat4 "F3(1344," (en-read u (get x 1)) ",F2(1126,"
             (cat4 (en-read u "macro") ",d_reloc[" (decimal slot) "]),NIL)"))))
    (else
      (let ((reg (en-register u (get x 1) (en-label f) ps -1)))
        (if (= (get f 11) "self")
          (cat4 "F3(1330,d_reloc[1],FIX(" (tag u) ")," (cat reg ")")) reg)))))
; A rejected body may have produced nested native functions. Roll back
; all five output buffers so they cannot leave stale relocation indices.
(defun en-rollback ((u node) (sizes node)) unit
  (fold (i 0 5) (n 0)
    (let ((keep (pos (at sizes i))) (xs (at u i)))
      (when (> (size xs) keep)
        (set-at! u i (fold (j 0 keep) (ys (node "")) (add ys (at xs j))))) 0))
  (progn0))
(defun en-attempt ((u node) (entry node) (f node) (strict bool)) bool
  (let* ((x (at entry 0)) (base (+ 1 (pos u)))
         (sizes (fold (i 0 5) (ns (node "")) (add ns (iv-num (size (at u i)))))))
    (en-attach f u (decimal base))
    (set-at! u 7 (node ""))
    ; Reserve a GC-visible slot for the guarded self call.
    (when (or (em-captures? x) (en-shared-handler x) (dt-uses x "catch") (dt-uses x "unwind-protect")
              (fold (i 0 (size (at u 6))) (yes false)
                (let ((m (at (at u 6) i)))
                  (or yes (and (= (size m) 2) (em-captures? (at m 1)) (dt-uses x (tag m)))))))
      (set-tag! (at f 6) "cells"))
    (let ((ps (if (em-directive? (head x)) (em-top x f) (em-function x f))))
      (when (and (not (found (at f 4))) (en-wide-fixed ps))
        (en-limit-arguments f ps (em-ref f (get x 1))))
      (if (found (at f 4)) (progn (en-rollback u sizes) false)
        (let* ((guard (en-guard u f)) (install (en-install u f x ps)))
          (move u (+ base (size (at f 15))))
          (em-advance (at u 14) (size (at f 1)))
          (put (at u 1) (en-function f ps))
          (en-start u (cat4 "if(" guard "){" (cat4 install ";}else{" (if strict
                      (cat3 "FN(2," (en-read u "error") (cat3 "," (en-string u "Lispect: runtime guard failed") ");"))
                      (en-host u (tag entry) true)) "}")))
          true)))))
; A defsubst called by a native unit may only exist in the compiler process.
; Compile a private, closed entry so the caller evaluates its arguments
; once, without importing the helper's library or binding its symbol.
(defun en-private-helpers ((u node) (path str)) unit
  (each (em-input-forms (read-file path))
    (lambda ((entry node)) unit
      (let* ((x (at entry 0)) (name (get x 1))
             (start (if (and (> (size x) 4) (begins (get x 3) "\"")) 4 3)))
        (require (and (= (head x) "defun") (group? (at x 2)) (> (size x) start)
                      (not (found (lookup (at u 10) name)))) "invalid preload inline")
        (let ((fn (two "(" (node "internal-make-closure") (at x 2))))
          (put fn "nil") (put fn "nil")
          (fold (j start (size x)) (n 0) (push! fn (at x j)) 0)
          (push! (at u 10) (two name fn (node "0"))))))))
(defun en-private-call ((f node) (env node) (x node) (entry node)) str
  (let* ((saved (at f 12)) (args (node "")))
    (require (= (pos (at entry 1)) 0) "recursive preload inline")
    (move (at entry 1) 1)
    (set-at! f 12 (node ""))
    (put args (em-closure f env (at entry 0)))
    (set-at! f 12 saved)
    (move (at entry 1) 0)
    (fold (i 1 (size x)) (k 0) (put args (em-expr f env (at x i))) 0)
    (em-call f "funcall" args)))
; Binding operations can only unwind entries owned by this initializer.
; Validate the depth on every incoming edge before emitting a native jump.
(defun en-init-builtins ((f node)) node
  (let ((u (at f 9)))
    (when (= (size (at u 11)) 0) (set-at! u 11 (em-init-builtins true)))
    (at u 11)))
(defun en-init-depth ((entry node) (depth i64) (handlers i64)) unit
  (require (and (>= handlers 0) (<= handlers 32)) "E_INIT: handler depth")
  (if (= (size entry) 1)
      (progn (push! entry (iv-num depth)) (push! entry (iv-num handlers)))
    (require (and (= (pos (at entry 1)) depth) (= (pos (at entry 2)) handlers))
             "E_INIT: inconsistent binding depth")))
; A prototype can cross a branch. Match both the actual callee and
; prototype identity at the call, after all arguments have been evaluated.
(defun en-init-construct ((f node) (pool str) (op node) (values node)) str
  (require (and (>= (size op) 4) (group? (at op 1)) (> (size (at op 1)) 0))
           "E_INIT: malformed factory call")
  (let* ((args (fold (i 2 (size op)) (xs (node ""))
                 (add xs (at values (em-init-number (at op i) (size values))))))
         (parts (node "")) (callee (em-ref f "make-closure")))
    (each (at op 1) (lambda ((pair node)) unit
      (require (and (group? pair) (= (size pair) 2)) "E_INIT: factory slots")
      (let* ((src (em-init-number (at pair 0) 65536))
             (dst (em-init-number (at pair 1) 131072))
             (proto (cat4 "lp_aref(" pool ",FIX(" (cat (decimal src) "))")))
             (fn (cat4 "lp_aref(" pool ",FIX(" (cat (decimal dst) "))")))
             (actuals (fold (i 2 (size args)) (xs (one "" (node fn))) (add xs (at args i)))))
        (require (> dst src) "E_INIT: overlapping factory slots")
        (put parts (cat4 "(" (get args 0) "==" (cat callee "&&")))
        (put parts (cat4 (get args 1) "==" proto ")?"))
        (put parts (cat4 "FN(" (decimal (size actuals)) "," (cat (join actuals ",") "):"))))))
    (put parts (cat4 "FN(" (decimal (size args)) "," (cat (join args ",") ")")))
    (em-save f (join parts ""))))

; Each operation names only earlier values. Route pool loads through the
; checked vector access used by ordinary native Elisp and retain call order.
(defun en-init-values ((f node) (pool str) (x node) (params node) (bound i64)) node
  (let ((values (iv-num bound)) (builtins (en-init-builtins f)) (end (- (size x) 1)))
    (fold (i 2 end) (k 0)
      (let* ((op (at x i)) (name (head op)) (args (node "")) (builtin (named-lookup builtins name)))
        (cond
          ((= name "instantiate") (put values (en-init-construct f pool op values)))
          ((iv-arity op "pool" 1)
           (put values (em-save f (cat4 "lp_aref(" pool ",FIX("
                        (cat (decimal (em-init-number (at op 1) 65536)) "))")))))
          ((iv-arity op "bind" 2)
           (let ((sym (get values (em-init-number (at op 1) (size values))))
                 (value (get values (em-init-number (at op 2) (size values)))))
             (em-line f (cat4 "R(12,void(*)(V,V))(" sym "," (cat value ");")))
             (em-advance values 1) (put values "NIL")))
          ((iv-arity op "save-restriction" 0)
           (em-line f "R(5,void(*)(void))();") (em-advance values 1) (put values "NIL"))
          ((iv-arity op "save-position" 0)
           (em-line f "R(3,void(*)(void))();") (em-advance values 1) (put values "NIL"))
          ((iv-arity op "save-buffer" 0)
           (em-line f "R(9,void(*)(void))();") (em-advance values 1) (put values "NIL"))
          ((iv-arity op "protect" 1)
           (let ((cleanup (get values (em-init-number (at op 1) (size values)))))
             (em-line f (cat3 "R(11,void(*)(V))(" cleanup ");"))
             (em-advance values 1) (put values "NIL")))
          ((iv-arity op "unbind" 1)
           (let ((n (em-init-number (at op 1) 65536)))
             (require (<= n (pos values)) "E_INIT: unbind outside initializer")
             (em-line f (cat3 "UNBIND(" (decimal n) ");"))
             (move values (- (pos values) n)) (put values "NIL")))
          ((iv-arity op "param" 1)
           (put values (em-save f (get params (em-init-number (at op 1) (size params))))))
          (else
            (require (or (and (= name "funcall") (> (size op) 1))
                         (and (found builtin) (= (size op) (+ 1 (pos (at builtin 2)))))
                         (= name "insert") (= name "concat") (= name "list")) "E_INIT: invalid operation")
            (fold (j 1 (size op)) (z 0)
              (put args (get values (em-init-number (at op j) (size values)))) 0)
            (put values (em-call f (if (= name "negate") "-" name) args))))
        0))
    values))
(defun en-init ((f node) (env node) (x node)) str
  (require (and (>= (size x) 4) (= (get x 1) "lp-pool")
                (found (lookup env "lp-pool"))) "E_INIT: missing pool")
  (let* ((pool (em-atom f env "lp-pool"))
         (values (en-init-values f pool x (node "") 0))
         (outcome (at x (- (size x) 1))))
    (require (= (pos values) 0) "E_INIT: unbalanced binding")
    (require (iv-arity outcome "result" 1) "E_INIT: expected result")
    (get values (em-init-number (at outcome 1) (size values)))))

(defun en-init-transfer ((f node) (blocks node) (params node) (values node)
                         (edge node) (offset i64) (handlers i64)) str
  (require (and (= (head edge) "jump") (>= (size edge) 2)) "E_INIT: missing jump")
  (let* ((id (em-init-number (at edge 1) 65536)) (dest (lookup blocks (decimal id))))
    (require (and (found dest) (= (size edge) (+ 2 (pos (at dest 0)))))
             "E_INIT: incorrect jump arguments")
    (en-init-depth dest (pos values) handlers)
    ; All sources are snapshots. A permutation on a back edge cannot
    ; clobber a value that a later parameter still needs.
    (fold (i 2 (size edge)) (k 0)
      (em-set f (get params (- i 2)) (get values (em-init-number (at edge i) (size values)))) 0)
    (when (<= id offset) (em-line f "if((++ticks&255)==0)POLL();"))
    (decimal id)))
(defun en-init-jump ((f node) (prefix str) (blocks node) (params node) (values node)
                     (edge node) (offset i64)) unit
  (let ((target (en-init-transfer f blocks params values edge offset (pos blocks))))
    (em-line f (cat4 "goto " prefix target ";"))))

; A protected invocation has its own temporaries and a separate tuple for
; transferred parameters. An error can therefore restore the caller's SSA
; values even when the protected code has taken several branches.
(defun en-init-try ((f node) (prefix str) (blocks node) (params node) (values node)
                    (edge node) (id i64)) unit
  (let* ((idx (em-init-number (at edge 1) (size values))) (test (get values idx))
         (nested (node "")) (width (decimal (+ 2 (size params)))))
    (em-line f (cat3 "{V child[" width "]={NIL,ctx[1]};"))
    (fold (i 0 (size params)) (k 0)
      (put nested (cat3 "child[" (decimal (+ i 2)) "]")) 0)
    (let ((dest (en-init-transfer f blocks nested values (at edge 2) id (+ 1 (pos blocks)))))
      (em-line f (cat3 "child[0]=FIX(" dest ");")))
    (if (= (head edge) "try-tag")
        (em-line f (cat4 "V passed[2]={(V)child,NIL};V err=internal_catch(" test
                         (cat3 "," prefix "catcher,") "(V)passed);if(!passed[1])child[0]=NIL;"))
      (em-line f (cat4 "V err=internal_condition_case_n(" prefix "run,"
                  (cat4 width ",child," test (cat3 "," prefix "error);")))))
    (em-line f "if(!child[0]){")
    (set-at! values idx (node "err"))
    (en-init-jump f prefix blocks params values (at edge 3) id)
    (em-line f "}")
    (fold (i 0 (size params)) (k 0) (em-set f (get params i) (get nested i)) 0)
    (em-line f (cat3 "ctx[0]=child[0];goto " prefix "dispatch;}"))))
(defun en-init-callback ((f node) (prefix str) (blocks node) (dst str)) unit
  (let ((out (at (at f 9) 1)) (lines (node "")))
    (put lines (cat3 "static V " prefix "run(I,V*);"))
    (put lines (cat4 "static V " prefix "catcher(V p){V*state=(V*)p;V val="
                (cat prefix "run(0,(V*)state[0]);state[1]=TRUE;return val;}")))
    (put lines (cat3 "static V " prefix "error(V e,I n,V*ctx){ctx[0]=NIL;return e;}"))
    (put lines (cat3 "static V " prefix "run(I n,V*ctx){unsigned ticks=0;"))
    (put lines (cat3 "V v[" (decimal (+ 1 (dt-max (pos f) (pos (at f 13))))) "];"))
    (put lines (cat prefix "dispatch: switch(INT(ctx[0])){"))
    (each blocks (lambda ((b node)) unit
      (put lines (cat4 "case " (tag b) ":goto " (cat3 prefix (tag b) ";")))))
    (put lines "default:__builtin_trap();}")
    (put lines (join (at f 0) "\n"))
    (put lines (cat3 "return " dst ";}"))
    (put out (join lines "\n"))))

(defun en-init-flow ((f node) (env node) (x node)) str
  (require (and (>= (size x) 3) (= (get x 1) "lp-pool")
                (found (lookup env "lp-pool"))) "E_INIT: missing flow pool")
  (let* ((pool (em-atom f env "lp-pool")) (blocks (node "0")) (params (node ""))
         (dst (em-slot f)) (outer (at f 0)) (protected (or (dt-uses x "try") (dt-uses x "try-tag") (dt-uses x "end-try")))
         (initial (node ""))
         (prefix (cat4 "lp_init_" (get f 8) "_" (cat (en-position f) "_"))))
    (fold (i 2 (size x)) (k 0)
      (let ((b (at x i)))
        (require (and (group? b) (>= (size b) 3)) "E_INIT: malformed block")
        (let ((id (decimal (em-init-number (at b 0) 65536))) (n (em-init-number (at b 1) 4001)))
          (require (and (not (found (lookup blocks id))) (or (> i 2) (and (= id "0") (<= n 128))))
                   "E_INIT: invalid block entry")
          (push! blocks (one id (iv-num n)))
          (while (< (size params) n)
            (put params (if protected (cat3 "ctx[" (decimal (+ 2 (size params))) "]") (em-slot f))))) 0))
    (fold (i 0 (pos (at (lookup blocks "0") 0))) (k 0)
      (let ((name (cat "lp-arg-" (decimal i))))
        (require (found (lookup env name)) "E_INIT: missing closure argument")
        (put initial (em-atom f env name))
        (unless protected (em-set f (get params i) (get initial i))) 0))
    (when protected (set-at! f 0 (node "")))
    (en-init-depth (lookup blocks "0") 0 0)
    (fold (i 2 (size x)) (k 0)
      (let* ((b (at x i)) (id (pos (at b 0))) (entry (lookup blocks (decimal id))) (arity0 (pos (at b 1)))
             (live (fold (j 0 arity0) (args (node "")) (add args (at params j))))
             (mark (pos f)) (edge (at b (- (size b) 1))))
        (em-line f (cat3 prefix (decimal id) ":;"))
        (require (= (size entry) 3) "E_INIT: unreachable block")
        (move blocks (pos (at entry 2)))
        (let ((values (en-init-values f (if protected "ctx[1]" pool) b live (pos (at entry 1)))))
          (cond
            ((or (iv-arity edge "try" 3) (iv-arity edge "try-tag" 3))
             (en-init-try f prefix blocks params values edge id))
            ((iv-arity edge "end-try" 1)
             (let ((dest (en-init-transfer f blocks params values (at edge 1) id (- (pos blocks) 1))))
               (em-line f (cat3 "ctx[0]=FIX(" dest ");return NIL;"))))
            ((iv-arity edge "result" 1)
             (require (and (= (pos blocks) 0) (= (pos values) 0)) "E_INIT: unbalanced binding")
             (em-set f dst (get values (em-init-number (at edge 1) (size values))))
             (em-line f (cat3 "goto " prefix "end;")))
            ((and (= (head edge) "switch") (> (size edge) 4))
             (let* ((key (get values (em-init-number (at edge 1) (size values))))
                    (table (get values (em-init-number (at edge 2) (size values))))
                    (target (em-two f "gethash" key table)))
               (fold (j 4 (size edge)) (z 0)
                 (let ((dest (at edge j)))
                   (require (> (size dest) 1) "E_INIT: missing switch destination")
                   (em-line f (cat4 "if(" target "==FIX(" (cat (decimal (em-init-number (at dest 1) 65536)) ")){")))
                   (en-init-jump f prefix blocks params values dest id)
                   (em-line f "}") 0))
               (en-init-jump f prefix blocks params values (at edge 3) id)))
            ((or (iv-arity edge "if-nil" 3) (iv-arity edge "if-true" 3))
             (em-line f (cat4 (if (= (head edge) "if-nil") "if(!TRUTH(" "if(TRUTH(")
                              (get values (em-init-number (at edge 1) (size values))) ")){" ""))
             (en-init-jump f prefix blocks params values (at edge 2) id)
             (em-line f "}else{")
             (en-init-jump f prefix blocks params values (at edge 3) id)
             (em-line f "}"))
            (else (en-init-jump f prefix blocks params values edge id))))
        (en-reclaim f mark) 0))
    (em-line f (cat prefix "end:;"))
    (when protected
      (en-init-callback f prefix blocks dst)
      (set-at! f 0 outer)
      (let ((width (decimal (+ 2 (size params)))))
        (em-set f dst (cat4 prefix "run(" width (cat4 ",(V[" width "]){FIX(0)," (cat4 pool (if (> (size initial) 0) "," "") (join initial ",") "})"))))))
    dst))

(defun en-lower-unit ((s str) (strict bool) (stats node) (dirs node)) node
  (let* ((u (en-context)) (forms (em-input-forms s)) (source (tag forms))
         (count (node "0")) (native (node "0"))
         (defs (node "0")) (other (node "0")) (pairs (em-shorthand-pairs source)) (lex (em-lexical source)))
    (when (and strict (= pairs ""))
      (set-tag! (at u 12) "symbols") (set-at! u 13 (name-table 256)))
    (when (= (arg 0) "eln-preload")
      (fold (i 3 (argc)) (k 0)
        (when (begins (arg i) "--inline=")
          (en-private-helpers u (slice (arg i) 9 (bytes (arg i))))) 0))
    (when (and (or (en-check-mode) (= (arg 0) "eln-library-batch"))
               (> (size dirs) 0) (begins (get dirs 0) "--inline="))
      (let ((opt (get dirs 0)))
        (en-private-helpers u (slice opt 9 (bytes opt)))))
    (en-start u (cat4 "V macrop=" (en-read u "macrop") ",specialp=" (cat (en-read u "special-form-p") ";")))
    (when (/= pairs "")
      (en-start u (cat4 "R(12,void(*)(V,V))(" (en-read u "read-symbol-shorthands") "," (cat (en-read u pairs) ");"))))
    (each forms (lambda ((entry node)) unit
      (let* ((x (at entry 0)) (op (head x)) (fun (and (= op "defun") (>= (size x) 4)))
             (extra (and (or (= op "defsubst") (= op "defmacro")) (>= (size x) 4)))
             (f (em-frame (tag count))))
        (em-advance count 1)
        (when (en-captured-mode)
          (require (or fun (and extra (= op "defmacro"))) "expected captured definition"))
        (when fun (em-advance defs 1))
        (if (and lex (or fun extra (em-directive? op)) (en-attempt u entry f strict))
          (em-advance (if fun native other) 1)
          (progn
            (when strict
              (if (en-check-mode)
                (print (cat4 "reject\t" (tag count) "\t" (cat3 (get x 1) "\t" (get f 4))))
                (error (cat4 "E_ELN: host form required: " op " " (get f 4)))))
            (when (and (= (arg 0) "report-eln") fun)
              (print (cat4 "host\t" (get x 1) "\t" (if lex (get f 4) "dynamic-scope"))))
            (en-start u (en-host u (tag entry) lex))
            (when lex (en-forward u x))))
        ; Captured bodies already contain the compiler's macro expansions.
        (when (and lex (not (en-captured-mode)))
          (en-template-def u x) (en-struct u x) (en-import u x dirs)))))
    (when (/= pairs "") (en-start u "UNBIND(1);"))
    (put stats (tag count)) (put stats (tag defs)) (put stats (tag native))
    (put stats (decimal (- (pos defs) (pos native))))
    (put stats (decimal (- (- (pos count) (pos defs)) (pos other)))) (put stats (tag other))
    u))
(defun en-unit ((s str) (strict bool) (stats node) (abi node) (dirs node)) str
  (let ((u (en-lower-unit s strict stats dirs)))
    (if (or (and (en-check-mode) (= (tag abi) "")) (= (arg 0) "report-eln"))
        "" (en-finish u abi))))
; Perform the same strict lowering as a captured unit, without loading
; the target, invoking clang or publishing any executable code.
(defun en-check-file ((file str) (opt str) (abi node)) unit
  (let ((stats (node "")) (deps (node "")))
    (unless (= opt "-")
      (require (begins opt "--inline=") "E_ELN: invalid inline file")
      (put deps opt))
    (let ((u (en-lower-unit (read-file file) true stats deps)))
      (require (and (> (pos (at stats 0)) 0) (= (get stats 3) "0") (= (get stats 4) "0"))
               "E_ELN: incomplete captured unit")
      (if (= (tag abi) "")
          (print (cat "checked\t" (get stats 0)))
        (let ((packet (if (= (arg 1) "--emit-arm64") (mo-image (ma-eln u abi)) (en-finish u abi))))
          (print (cat4 "checked\t" (get stats 0) "\t" (decimal (bytes packet))))
          (write packet))))))
; The standalone driver provides one private output per checked input.
; Consume the typed Elisp representation in memory, sharing only the
; validated ABI across a bounded group. Never emit an interpreter fallback.
(defun en-write-files ((manifest str)) unit
  (let* ((rows (split-lines (read-file manifest))) (abi (en-layout (read-file (get rows 0))))
         (record (= (arg 1) "--record-arm64")) (width (if record 5 4)))
    (require (and (> (size rows) 1) (<= (size rows) (+ 1 (* 64 width))) (= (rem (- (size rows) 1) width) 0))
             "E_ELN: invalid file group")
    (fold (i 0 (/ (- (size rows) 1) width)) (k 0)
      (let* ((p (+ 1 (* width i))) (src (get rows p)) (opt (get rows (+ p 1)))
             (out (get rows (+ p 2))) (count (get rows (+ p 3))) (stats (node ""))
             (dirs (node "")) (s (read-file src)))
        (when (/= opt "") (put dirs (cat "--inline=" opt)))
        (let* ((program (if (begins s "(elisp-module 1)\n") s (em-ir-convert s true)))
               (unit0 (en-lower-unit program true stats dirs)))
          (require (and (= (get stats 0) count) (> (pos (at stats 0)) 0)
                        (= (get stats 3) "0") (= (get stats 4) "0"))
                   (cat "E_ELN: incomplete native coverage: " src))
          (en-compile src out unit0 abi)
          ; One log is the journal for the entire batch. Flush each
          ; successful unit so a later failure cannot erase its receipt.
          (when record
            (let ((key (get rows (+ p 4))))
              (require (= (bytes key) 64) "E_ELN: invalid input digest")
              (console "stderr" (cat4 "saved\t" key "\t" (cat (console "file-sha256" out) "\n")))
              (progn0)))) 0))
    (progn0)))
(defun en-check-main () unit
  (if (and (= (argc) 3) (or (= (arg 1) "--write-arm64") (= (arg 1) "--record-arm64")))
    (en-write-files (arg 2))
    (en-check-arguments)))
(defun en-check-arguments () unit
  (if (and (>= (argc) 4) (or (= (arg 1) "--batch") (= (arg 1) "--emit-batch") (= (arg 1) "--emit-arm64")))
      (let ((abi (if (= (arg 1) "--batch") (node "") (en-layout (read-file "-")))))
        (require (and (<= (argc) 130) (= (rem (argc) 2) 0)) "E_ELN: invalid check batch")
        (fold (i 1 (/ (argc) 2)) (k 0)
          (en-check-file (arg (* 2 i)) (arg (+ 1 (* 2 i))) abi) 0)
        (progn0))
    (progn
      (require (or (= (argc) 2) (= (argc) 3))
               "usage: check-library|check-preload FILE.el [--inline=FILE]")
      (en-check-file (arg 1) (if (= (argc) 3) (arg 2) "-") (node "")))))
(defun en-main () unit
  (require (and (>= (argc) 2) (or (= (arg 0) "report-eln") (= (arg 0) "emit-eln") (>= (argc) 3)))
           "usage: lispect-emacs eln|eln-strict FILE.el OUT.eln [--emacs=EXECUTABLE] [--deps=DIR]")
  (let* ((report (= (arg 0) "report-eln")) (emit (= (arg 0) "emit-eln"))
         (dirs (node "")) (stats (node "")))
    (fold (i (if (or report emit) 2 3) (argc)) (n 0)
      (when (begins (arg i) "--deps=") (put dirs (slice (arg i) 7 (bytes (arg i))))) 0)
    (let* ((abi (if report (node "") (en-layout (en-probe (en-target)))))
           (u (en-lower-unit (read-file (arg 1)) (or (= (arg 0) "eln-strict") (en-captured-mode)) stats dirs)))
      (if emit (write (en-finish u abi))
        (progn (unless report (en-compile (arg 1) (arg 2) u abi))
               (print (cat3 (arg 1) "\t" (join stats "\t"))))))))

; Only immutable sibling names and the ABI are shared between units.
(defun en-index-directory ((dirs node) (rows node) (path str)) node
  (let ((known (lookup dirs path)))
    (if (found known) known
      (let ((i (size dirs)))
        (require (and (/= path "") (< i (size rows)) (group? (at rows i)))
                 "E_ELN: missing dependency index")
        (let ((dir (one path (name-index (at rows i)))))
          (push! dirs dir) (at dirs i))))))
(defun en-batch-file ((abi node) (src str) (out str) (dir node)) unit
  (let* ((stats (node "")) (u (en-lower-unit (read-file src) (en-captured-mode) stats (one "" dir))))
    (en-compile src out u abi)
    (print (cat3 src "\t" (join stats "\t")))))
(defun en-batch-files () unit
  (require (and (>= (argc) 5) (<= (argc) 98) (= (rem (- (argc) 2) 3) 0))
           "usage: eln-batch EMACS (FILE.el OUT.eln DEPDIR)... (1-32 units)")
  (let* ((indexed (and (= (arg 0) "eln-batch") (= (arg 1) "--indexed-stdin")))
         (packet (if indexed (read-file "-") ""))
         (end (scan packet 0 true))
         (abi (en-layout (if indexed (slice packet 0 end) (en-probe (arg 1)))))
         (rows (read-all (slice packet end (bytes packet)))) (dirs (node "")))
    (fold (i 0 (/ (- (argc) 2) 3)) (n 0)
      (let* ((j (+ 2 (* i 3))) (path (arg (+ j 2))))
        (en-batch-file abi (arg j) (arg (+ j 1))
                       (if indexed (en-index-directory dirs rows path) (node path))) 0))
    (require (= (size dirs) (size rows)) "E_ELN: unexpected dependency index")))

; Guarded scalar regions: use the standalone dialect interval inference with
; an explicit entry range. No allocation, calls, or effects enter a region.
(defun en-scalar-op ((op str)) bool
  (or (iv-math? op) (iv-compare? op) (= op "=") (= op "/=") (= op "1+") (= op "1-")))
(defun en-scalar-inputs ((x node) (env node) (types node) (guards node)) bool
  (let ((s (tag x)) (op (head x)))
    (cond ((group? x)
           (and (en-scalar-op op)
                (or (and (or (= op "1+") (= op "1-")) (= (size x) 2))
                    (and (not (or (= op "1+") (= op "1-"))) (= (size x) 3)))
                (fold (i 1 (size x)) (ok true)
                  (and ok (en-scalar-inputs (at x i) env types guards)))))
          ((integer? s) (en-small (integer s)))
          ((found (lookup types s)) true)
          ((and (found (lookup env s)) (= (size (lookup env s)) 1))
           (let ((a (get (lookup env s) 0)))
             (push! types (one s (dt-int (node (cat3 "INT(" a ")")) -536870912 536870911)))
             (put guards (cat3 "NARROW(" a ")")) true))
          (else false))))
(defun en-typed-expr ((x node)) str
  (if (not (group? x)) (if (integer? (tag x)) (cat3 "((I)" (tag x) ")") (tag x))
    (let ((op (head x)))
      (cat4 "(" (en-typed-expr (at x 1))
            (cond ((= op "=") "==") ((= op "/=") "!=") (else op))
            (cat (en-typed-expr (at x 2)) ")")))))
(defun en-scalar ((f node) (env node) (x node)) node
  (let ((types (node "")) (guards (node "")))
    (if (and (not (found (at f 6))) (en-scalar-inputs x env types guards))
      (let ((v (dt-infer (dt-context (node "") (node "") "elisp") types x)))
        (if (or (= (tag v) "bool") (and (= (tag v) "i64") (en-small (dt-lo v)) (en-small (dt-hi v))))
          (let ((expr (cat3 (if (= (tag v) "bool") "BOOL(" "FIX(") (en-typed-expr (at v 0)) ")")))
            (one (if (= (size guards) 0) "1" (join guards "&&")) (node expr)))
          (missing))) (missing))))
(defun en-inline ((f node) (env node) (x node)) str
  (let ((v (en-scalar f env x)))
    (cond ((not (found v)) (em-plain f env x))
          ((= (tag v) "1") (get v 0))
          (else
           (let ((dst (em-slot f)))
             (em-line f (cat3 "if(" (tag v) "){"))
             (em-set f dst (get v 0)) (em-line f "}else{")
             (em-set f dst (em-plain f env x)) (em-line f "}") dst)))))
; A zero-based, fixed-length substring compared to ASCII can be tested
; in-place. Keep substring's out-of-range and non-string behavior.
(defun en-prefix? ((x node)) bool
  (and (or (iv-arity x "equal" 2) (iv-arity x "string-equal" 2))
       (iv-arity (at x 1) "substring" 3) (= (get (at x 1) 2) "0")
       (let ((s (get x 2)))
         (and (begins s "\"") (>= (bytes s) 2)
              (= (get (at x 1) 3) (decimal (- (bytes s) 2)))
              (fold (i 1 (- (bytes s) 1)) (ok true)
                (and ok (>= (byte-at s i) 32) (< (byte-at s i) 127) (/= (byte-at s i) 92)))))))
(defun en-prefix ((f node) (env node) (x node)) str
  (let* ((sub (at x 1)) (v (em-save f (em-expr f env (at sub 1)))) (s (get x 2))
         (n (decimal (- (bytes s) 2))) (constant (em-ref f s)) (dst (em-slot f)))
    ; compare-strings clamps the end, whereas substring must signal on a
    ; short input. Preserve that distinction and compare by character.
    (em-line f (cat4 "if(ISSTR(" v (cat3 ")&&INT(F1(1257," v "))>=") (cat n "){")))
    (em-set f dst (cat4 "BOOL(R(1248,V(*)(V,V,V,V,V,V,V))(" v ",FIX(0),FIX("
                        (cat4 n ")," constant ",FIX(0),NIL,NIL)==TRUE)")))
    (em-line f "}else{")
    (let ((piece (em-save f (cat4 "F3(1232," v ",FIX(0),FIX(" (cat n "))")))))
      (em-set f dst (em-two f (head x) piece constant)))
    (em-line f "}") dst))

; Discover generic functions whose sole default method forwards its
; arguments unchanged. Cache the dispatch function and the method-table
; identity, both rooted. New methods, advice or rebinding disable the path.
(defun en-forward ((u node) (x node)) unit
  (when (and (= (head x) "cl-defgeneric") (>= (size x) 4) (group? (at x 2)))
    (let* ((name (get x 1)) (ps (at x 2)) (body (at x (- (size x) 1))) (op (head body)))
      (when (and (em-name? name) (or (iv-arity body "elt" 2) (iv-arity body "length" 1) (iv-arity body "aref" 2))
                 (= (size body) (+ 1 (size ps)))
                 (fold (i 0 (size ps)) (ok true)
                   (and ok (em-name? (get ps i)) (= (get ps i) (get body (+ 1 i)))) ))
        (let ((j (tag u)) (sym (en-read u name)))
          (push! (at u 5) (two name (node op) (node j)))
          (move u (+ 3 (pos u)))
          (en-start u (cat4 "lp_cache(" sym (cat3 "," (en-read u "cl--generic") ",") (cat j ");"))))))))
(defun en-dispatch ((f node) (fn node) (op str) (args node) (slow str)) str
  (let* ((a (get args 0)) (name (get fn 0)) (j (pos (at fn 1)))
         (cache (cat4 (en-constant j) "," (en-constant (+ j 1)) (cat "," (en-constant (+ j 2)))))
         (fast (if (= name "length") (cat3 "lp_length(" a ")")
                 (cat4 (if (= name "elt") "lp_elt(" "lp_aref(") a "," (cat (get args 1) ")")))))
    (cat4 (cat4 "ISVEC(" a ")&&lp_current(" (em-ref f op))
          (cat3 "," cache ")?") fast (cat ":" slow))))

; A single condition clause maps directly to the runtime's protected call.
; Shared slots allow assignments made before a signal to survive unwinding.
(defun en-single-handler ((x node)) bool
  (and (iv-arity x "condition-case" 3) (group? (at x 3)) (> (size (at x 3)) 0)
       (/= (head (at x 3)) ":success") (/= (head (at x 3)) ":fastsuccess")))
(defun en-shared-handler ((x node)) bool
  (and (group? x)
       (or (and (= (head x) "condition-case") (not (en-single-handler x)))
           (fold (i 0 (size x)) (yes false) (or yes (en-shared-handler (at x i)))))))
(defun en-protected-code ((f node) (env node) (id str) (x node) (handler bool)) unit
  (let ((outer (at f 0)) (inner (copy env)))
    (set-at! f 0 (node ""))
    (when (and handler (/= (get x 1) "nil")) (em-bind f inner (get x 1) "err"))
    (let* ((value (if handler (em-seq f inner (at x 3) 1) (em-expr f inner (at x 2))))
           (header (cat4 "static V " id (if handler "(V err," "(") "I n,V*ctx){"))
           (vars "unsigned ticks=0; V*v=(V*)ctx[0],*a=(V*)ctx[1];"))
      (put (at (at f 9) 1) (cat4 header vars (join (at f 0) "\n") (cat3 "return " value ";}"))))
    (set-at! f 0 outer)))
(defun en-condition ((f node) (env node) (x node)) str
  (let* ((name (cat4 "protected_" (get f 8) "_" (en-position f)))
         (cl (at (at x 3) 0)) (condition (if (group? cl) cl (one "(" cl))))
    (em-slot f)
    (en-protected-code f env name x false)
    (en-protected-code f env (cat name "_err") x true)
    (em-save f (cat4 "internal_condition_case_n(" name ",2,(V[]){(V)v,(V)a},"
              (cat4 (em-ref f (iv-text condition)) "," name "_err)")))))

; Nest the runtime catchers in reverse order so the first source clause
; wins. The callback records the chosen clause and returns the signal.
; Run the handler only after all sibling catchers have been popped.
(defun en-multiple ((f node) (env node) (x node)) str
  (let* ((name (cat4 "protected_" (get f 8) "_" (en-position f)))
         (dst (em-slot f)) (ctx (em-save f "(V)v")) (args (em-save f "(V)a"))
         (which (em-save f "FIX(0)")) (index (node "0")) (success (node ""))
         (labels (node "")))
    (when (> (size x) 67) (em-reject f "condition-count"))
    (fold (i 3 (size x)) (k 0)
      (let* ((cl (at x i)) (key (at cl 0)))
        (cond
          ((or (not (group? cl)) (= (size cl) 0) (= (head cl) ":fastsuccess"))
           (em-reject f "condition-clause") (progn0))
          ((= (head cl) ":success")
           (when (found success) (em-reject f "condition-success"))
           (set-tag! success "yes")
           (put labels "0"))
          (else
            (em-advance index 1)
            (put labels (tag index))
            (em-save f (em-ref f (iv-text (if (group? key) key (one "(" key)))))
            (progn0)))) 0)
    (if (found (at f 4)) "NIL"
      (progn
        (en-protected-code f env name x false)
        (let ((out (at (at f 9) 1)))
          (put out (cat3 "static V " name "_err(V err,I n,V*ctx){ctx[2]=FIX(n+1);return err;}"))
          (put out (cat4 "static V " name "_try(I n,V*ctx){if(!n)return "
                     (cat4 name "(0,ctx);return internal_condition_case_n(" name
                        (cat3 "_try,n-1,ctx,ctx[n+2]," name "_err);}")))))
        (em-set f dst (cat4 name "_try(" (tag index) (cat3 ",&" ctx ")")))
        (em-line f (cat3 "switch(INT(" which ")){"))
        (fold (i 3 (size x)) (k 0)
          (let ((inner (copy env)))
            (em-line f (cat3 "case " (get labels (- i 3)) ":{"))
            (unless (= (get x 1) "nil") (em-bind f inner (get x 1) dst))
            (em-set f dst (em-seq f inner (at x i) 1))
            (em-line f "break;}")) 0)
        (em-line f "}") dst))))

; Dynamic lets use specbind/unbind on the current Emacs thread. Each flag
; is determined when its definition loads, after preceding defvars. The
; constant pool remains the only owner of Lisp objects across calls.
(defun en-local-bind ((f node) (env node) (name str) (value str) (counter str) (dynamic bool)) unit
  (if (not (or (em-name? name) (em-escaped-symbol f name))) (progn (em-reject f "binding") (progn0))
    (let* ((sym (em-ref f name)) (entry (lookup (at f 1) name))
           (flag (cond ((or dynamic (en-special f name)) "1")
                       ((en-captured-mode) "0")
                       (else (cat3 "dynamic_slot[" (en-flag-index f (get entry 0)) "]"))))
           (local (em-slot f)))
      (unless (or (en-special f name) (en-captured-mode)) (put entry "dynamic"))
      (em-line f (cat4 "if(" flag "){R(12,void(*)(V,V))(" (cat4 sym "," value ");")))
      (em-line f (cat4 "++" counter ";" (cat local "=NIL;}else{")))
      (em-set f local (if (found (at f 6)) (em-two f "cons" value "NIL") value))
      (em-line f "}")
      (push! env (add (two name (node local) (node flag)) (node sym))))))
(defun en-local-read ((f node) (binding node)) str
  (let ((slot (get binding 0)))
    (em-save f (cat4 (get binding 1) "?F1(1342," (get binding 2)
                (cat "):" (if (found (at f 6)) (cat3 "lp_cell(" slot ")") slot))))))
(defun en-local-store ((f node) (binding node) (value str)) str
  (em-line f (cat4 "if(" (get binding 1) "){F2(1341,"
              (cat4 (get binding 2) "," value ");}else{")))
  (if (found (at f 6)) (progn (em-two f "setcar" (get binding 0) value) (progn0))
      (em-set f (get binding 0) value))
  (em-line f "}") value)
(defun en-locals ((f node) (env node) (x node)) str
  (let* ((serial (or (= (head x) "let*") (= (head x) ":lispect-dlet*")))
         (dynamic (or (= (head x) ":lispect-dlet") (= (head x) ":lispect-dlet*")))
         (inner (copy env)) (pending (node ""))
         (count (em-save f "0")))
    (each (at x 1) (lambda ((p node)) unit
      (let* ((scoped (and (en-captured-mode) (= (size p) 3) (= (get p 2) ":lispect-dynamic")))
             (s (if (group? p) (head p) (tag p))))
        (when (and (group? p) (or (= (size p) 0) (and (> (size p) 2) (not scoped))))
          (em-reject f "let"))
        (let ((rhs (if (>= (size p) 2) (em-expr f (if serial inner env) (at p 1)) "NIL")))
          (if serial (en-local-bind f inner s rhs count (or dynamic scoped))
            (push! pending (two s (node rhs) (node (if scoped "1" "0")))))))))
    (each pending (lambda ((p node)) unit
      (en-local-bind f inner (tag p) (get p 0) count (or dynamic (= (get p 1) "1")))))
    (let ((v (em-seq f inner x 2)))
      (em-line f (cat4 "if(" count ")UNBIND(" (cat count ");"))) v)))
(defun en-ignore ((f node) (env node) (x node)) str
  (let* ((all (= (head x) "ignore-errors"))
         (body (fold (i (if all 1 2) (size x)) (p (one "(" (node "progn"))) (add p (at x i))))
         (cl (if all (node "error") (if (> (size x) 1) (at x 1) (node "error")))))
    (en-condition f env (add (iv-bin "condition-case" (node "nil") body) (two "(" cl (node "nil"))))))

; Import only inert, single-template macros. No evaluation of the source
; or arbitrary macro code is required during compilation.
(defun en-template-def ((u node) (x node)) unit
  (when (and (= (head x) "defmacro") (>= (size x) 4) (group? (at x 2)))
    (let* ((last (- (size x) 1)) (s (get x last)) (name (get x 1))
           (literal (and (or (= (peek s 0) 96) (= (peek s 0) 39))
                         (fold (i 3 last) (ok true)
                           (and ok (or (begins (get x i) "\"") (= (head (at x i)) "declare")))))))
      (push! (at u 6) (if literal (two name (at x 2) (em-prefixed s 1)) (node name))))))
(defun en-import ((u node) (x node) (dirs node)) unit
  (when (and (> (size dirs) 0) (= (head x) "require") (= (size x) 2)
             (begins (get x 1) "'"))
    (let ((name (slice (get x 1) 1 (bytes (get x 1)))))
      (when (and (> (bytes name) 0)
                 (fold (i 0 (bytes name)) (ok true)
                   (let ((b (byte-at name i))) (and ok (or (= b 45) (= b 95) (and (>= b 97) (<= b 122))
                                                         (and (>= b 48) (<= b 57)))))))
        (each dirs (lambda ((dir node)) unit
          (let ((file (cat4 (tag dir) "/" name ".el")))
            (when (if (> (size dir) 0) (found (named-lookup (at dir 0) name))
                    (= (tag (run-process (two "/bin/test" (node "-f") (node file)) "")) "0"))
              (each (em-forms (read-file file)) (lambda ((e node)) unit
                (en-template-def u (at e 0)) (en-struct u (at e 0))))))))))))
(defun en-substitution ((args node) (expr node)) node
  (let* ((op (head expr)) (p (if (and (group? expr) (= (size expr) 2))
                               (lookup args (get expr 1)) (lookup args (tag expr)))))
    (cond ((not (found p)) (missing))
          ((not (group? expr)) (at p 0))
          ((and (= op "car") (group? (at p 0)) (> (size (at p 0)) 0)) (at (at p 0) 0))
          ((and (= op "cadr") (group? (at p 0)) (> (size (at p 0)) 1)) (at (at p 0) 1))
          (else (missing)))))
(defun en-substitute ((args node) (x node)) node
  (cond
    ((group? x)
     (let ((out (node "(")))
       (each x (lambda ((part node)) unit
         (let* ((splice (begins (tag part) ",@"))
                (v (if splice (en-substitution args (em-prefixed (tag part) 2)) (en-substitute args part))))
           (cond ((or (not (found v)) (and splice (not (group? v)))) (set-tag! out ""))
                 (splice (each v (lambda ((elem node)) unit (push! out elem))))
                 (else (push! out v))))))
       out))
    ((begins (tag x) ",") (en-substitution args (em-prefixed (tag x) 1)))
    ((begins (tag x) "',")
     (let ((v (en-substitution args (em-prefixed (tag x) 2))))
       (if (found v) (iv-binding "quote" v) (missing))))
    ((or (= (peek (tag x) 0) 96) (repl-contains (tag x) ",") (= (tag x) ".")) (missing))
    (else x)))
(defun en-expand ((m node) (x node)) node
  (let* ((ps (at m 0)) (n (size ps)) (rest (and (>= n 2) (= (get ps (- n 2)) "&rest")))
         (fixed (if rest (- n 2) n)) (args (node "")) (posn (node "1")) (optional (node ""))
         (ok (fold (i 0 fixed) (valid true)
           (let ((s (get ps i)))
             (cond ((= s "&optional") (set-tag! optional "yes") valid)
                   ((or (not (em-name? s)) (begins s "&")) false)
                   ((< (pos posn) (size x)) (push! args (one s (at x (pos posn)))) (em-advance posn 1) valid)
                   ((found optional) (push! args (one s (node "nil"))) valid)
                   (else false))))))
    (when rest (push! args (one (get ps (- n 1)) (fold (i (pos posn) (size x)) (tail (node "(")) (add tail (at x i))))))
    (if (and ok (or rest (= (size x) (pos posn)))) (en-substitute args (at m 1)) (missing))))
(defun en-expanded ((f node) (env node) (x node) (m node)) str
  (let ((budget (at (at f 9) 7)) (expr (en-expand m x)))
    (if (and (found expr) (< (size budget) 32) (iv-fits expr (node "5000")))
      (progn (put budget "expanded") (em-expr f env expr))
      (em-reject f "macro-template"))))

; Destructuring in pcase-let is non-signalling for short input lists.
; Compute the original RHSs before introducing any parallel bindings.
(defun en-pattern-bind ((f node) (inner node) (pat node) (v str) (plain bool)) unit
  (let ((s (tag pat)))
    (cond
      ((and plain (= (peek s 0) 96)) (en-pattern-bind f inner (em-prefixed s 1) v false))
      ((and (not plain) (group? pat))
       (let ((cursor (node v)) (tail (node "")))
         (fold (i 0 (size pat)) (j 0)
           (let ((piece (at pat i)))
             (cond ((= (tag piece) ".")
                    (unless (= (+ i 2) (size pat)) (em-reject f "pattern-dot"))
                    (set-tag! tail "yes"))
                   ((found tail) (en-pattern-bind f inner piece (tag cursor) false))
                   (else (en-pattern-bind f inner piece (em-one f "car-safe" (tag cursor)) false)
                         (set-tag! cursor (em-one f "cdr-safe" (tag cursor))))) 0))
         (progn0)))
      ((or (= s "_") (= s ",_")) (progn0))
      ((and plain (em-name? s)) (em-bind f inner s v))
      ((and (not plain) (begins s ",") (em-name? (slice s 1 (bytes s))))
       (em-bind f inner (slice s 1 (bytes s)) v))
      (else (em-reject f "pcase-binding") (progn0)))))
(defun en-pcase-let ((f node) (env node) (x node)) str
  (let ((serial (= (head x) "pcase-let*")) (inner (copy env)) (pending (node "")))
    (each (at x 1) (lambda ((binding node)) unit
      (if (and (group? binding) (= (size binding) 2))
        (let ((v (em-expr f (if serial inner env) (at binding 1))))
          (if serial (en-pattern-bind f inner (at binding 0) v true)
            (push! pending (one v (at binding 0)))))
        (progn (em-reject f "pcase-let") (progn0)))))
    (each pending (lambda ((b node)) unit (en-pattern-bind f inner (at b 0) (tag b) true)))
    (em-seq f inner x 2)))
(defun en-loop ((f node) (env node) (x node)) str
  (let* ((m (get x 3)) (list-mode (= m "in")) (from (= m "from"))
         (end (if from 7 5)) (inner (copy env)))
    (if (not (and (= (get x 1) "for") (em-name? (get x 2)) (> (size x) (+ end 1))
                  (or list-mode (= m "below") (= m "to")
                      (and from (or (= (get x 5) "below") (= (get x 5) "to"))))))
        (em-reject f "cl-loop-driver")
      (let* ((init (if (or list-mode from) (em-expr f env (at x 4)) "FIX(0)"))
             (cursor (em-save f init))
             (limit (if list-mode "" (em-expr f env (at x (- end 1)))))
             (guard (get x end)) (filter (or (= guard "when") (= guard "unless")))
             (start (if filter (+ end 2) end)) (op (if (< start (size x)) (get x start) ""))
             (sum (= op "sum")) (collect (= op "collect")) (result-var (em-save f (if sum "FIX(0)" "NIL"))))
        (em-line f "for(;;){")
        (let ((test (if list-mode (em-one f "consp" cursor)
                      (em-two f (if (= (get x (- end 2)) "to") "<=" "<") cursor limit))))
          (em-line f (cat3 "if(!TRUTH(" test "))break;")))
        (em-poll f)
        (em-bind f inner (get x 2) (if list-mode (em-one f "car" cursor) cursor))
        (when filter (em-line f (cat4 "if(" (if (= guard "when") "" "!") "TRUTH("
                               (cat (em-expr f inner (at x (+ end 1))) ")){"))))
        (cond ((and (= (size x) (+ start 2)) (or collect sum))
               (let ((v (em-expr f inner (at x (+ start 1)))))
                 (em-set f result-var (if sum (em-two f "+" result-var v) (em-two f "cons" v result-var)))))
              ((and (= op "do") (= (size x) (+ start 2))) (em-expr f inner (at x (+ start 1))) (progn0))
              (else (em-reject f "cl-loop-clause") (progn0)))
        (when filter (em-line f "}"))
        (em-set f cursor (em-one f (if list-mode "cdr" "1+") cursor)) (em-line f "}")
        (if collect (em-one f "nreverse" result-var) result-var)))))
(defun en-setf ((f node) (env node) (x node)) str
  (let* ((op (head x)) (push (= op "push")) (p (at x (if push 2 1))) (kind (head p)))
    (if (or (iv-arity p "car" 1) (iv-arity p "cdr" 1) (iv-arity p "aref" 2))
      (let* ((arg0 (if push (em-expr f env (at x 1)) ""))
             (cell (em-expr f env (at p 1))) (array (= kind "aref"))
             (index (if array (em-expr f env (at p 2)) ""))
             (old (if (= op "setf") "" (if array (em-two f kind cell index) (em-one f kind cell))))
             (v (cond ((= op "pop") (em-one f "cdr" old))
                      (push (em-two f "cons" arg0 old))
                      ((= op "setf") (em-expr f env (at x 2)))
                      (else (em-two f (if (= op "cl-incf") "+" "-") old
                              (if (= (size x) 3) (em-expr f env (at x 2)) "FIX(1)"))))))
        (if array (em-call f "aset" (add (two "" (node cell) (node index)) (node v)))
          (em-two f (if (= kind "car") "setcar" "setcdr") cell v))
        (if (= op "pop") (em-one f "car" old) v))
      (cond
        ((and (= op "setf") (em-name? (tag p))) (em-assign f env x))
        ((and (= op "setf") (iv-arity p "symbol-value" 1))
         (em-two f "set" (em-expr f env (at p 1)) (em-expr f env (at x 2))))
        ((and (= op "setf") (or (iv-arity p "get" 2) (iv-arity p "gethash" 2)))
         (let ((a (em-expr f env (at p 1))) (b (em-expr f env (at p 2))) (v (em-expr f env (at x 2))))
           (if (= kind "get") (em-call f "put" (add (two "" (node a) (node b)) (node v)))
             (em-call f "puthash" (add (two "" (node a) (node v)) (node b))))))
        ((and (= op "setf") (= (size p) 2) (found (lookup (at (at f 9) 8) kind)))
         (let* ((info (lookup (at (at f 9) 8) kind)) (object (em-expr f env (at p 1)))
                (offset (em-two f "cl-struct-slot-offset" (em-ref f (get info 0)) (em-ref f (get info 1)))))
           ; Invoke the declared reader for its structure/type checks.
           (em-one f kind object)
           (em-call f "aset" (add (two "" (node object) (node offset)) (node (em-expr f env (at x 2)))))))
        (else (em-reject f "generalized-place"))))))

; Use the host's actual slot layout, including inherited slots. Never
; write a guessed offset, a read-only field or a custom representation.
(defun en-struct ((u node) (x node)) unit
  (when (and (= (head x) "cl-defstruct") (>= (size x) 3))
    (let* ((spec (at x 1)) (name (if (group? spec) (head spec) (tag spec)))
           (prefix (node (cat name "-"))) (skip-type (node "")))
      (when (group? spec)
        (each spec (lambda ((option node)) unit
          (cond ((= (head option) ":type") (set-tag! skip-type "yes"))
                ((iv-arity option ":conc-name" 1) (set-tag! prefix (get option 1)))
                (else (progn0))))))
      (when (and (em-name? name) (not (found skip-type)) (/= (tag prefix) "nil"))
        (fold (i 2 (size x)) (n 0)
          (let* ((slot (at x i)) (key (if (group? slot) (head slot) (tag slot))))
            (when (and (em-name? key) (not (found (lookup slot ":read-only"))))
              (push! (at u 8) (two (cat (tag prefix) key) (node name) (node key)))) 0))))))

; A counter-only traversal can consume a block of matches with one
; primitive call. Keep the original loop for the tail and for all cases
; where a match could be empty, the bound changes, or a binding is special.
(defun en-counter ((env node) (x node)) node
  (let ((s (at x (- (size x) 1))))
    (if (and (iv-arity s "setq" 2) (iv-arity (at s 2) "1+" 1) (= (get s 1) (get (at s 2) 1)))
      (lookup env (get s 1)) (missing))))
(defun en-only-empty ((x node)) bool
  ; Preload extraction expands WHEN into a two-arm IF without an else.
  ; Only the match-empty guard may be skipped by a nonempty search.
  (and (or (and (= (head x) "when") (> (size x) 1)) (iv-arity x "if" 2))
       (let* ((test (at x 1))
              (eqn (if (and (= (head test) "and") (> (size test) 1)) (at test 1) test)))
         (and (iv-arity eqn "=" 2)
              (iv-arity (at eqn 1) "match-beginning" 1) (= (get (at eqn 1) 1) "0")
              (iv-arity (at eqn 2) "match-end" 1) (= (get (at eqn 2) 1) "0")))))
(defun en-ordinary ((b node)) str (if (> (size b) 1) (cat "!" (get b 1)) "1"))
(defun en-batch-search ((f node) (env node) (test node) (counter node)) unit
  (let* ((pair (iv-arity test "and" 2)) (call (if pair (at test 2) (share test))))
    (when (and (iv-arity call "re-search-forward" 3) (= (get call 3) "t")
               (or (not pair) (and (iv-arity (at test 1) "<" 2) (iv-arity (at (at test 1) 1) "point" 0)
                                   (= (get (at test 1) 2) (get call 2)))))
      (let ((pattern (lookup env (get call 1))) (bound (lookup env (get call 2))))
        (when (and (found pattern) (found bound) (/= (tag counter) (tag pattern)) (/= (tag counter) (tag bound)))
          (let ((r (get pattern 0)) (end (get bound 0)) (dst (get counter 0)))
            (em-line f (cat4 "if(" (en-ordinary pattern) "&&" (en-ordinary bound)))
            (em-line f (cat4 "&&ISINT(" end ")&&lp_positive(" (cat r ",")))
            (em-line f (cat4 (em-ref f (dialect-literal "\\")) "," (em-ref f "\"*\"")
                        (cat3 "," (em-ref f "\"?\"") ")")))
            (em-line f (cat4 "&&!F1(1342," (em-ref f "inhibit-changing-match-data")
                            ")&&!F1(1342," (cat (em-ref f "search-spaces-regexp") ")){")))
            (em-line f (cat4 "while((I)F0(766)<(I)" end "&&R(575,V(*)(V,V,V,V))(" r))
            (em-line f (cat4 "," end ",TRUE,FIX(32))){" (cat3 dst "=lp_add(FIX(32)," dst)))
            (em-line f "); POLL();}}")))))))
; The debug C rendering uses checked Emacs accessors. The Darwin ELN
; backend lowers LP_ASCII_RUNS to a bounded, call-free byte scan.
(defun en-ascii-reference () str "
static V LP_ASCII_RUNS(V low,V high,I start_byte,I end_byte){
  V text=F2(771,F0(766),F0(750));
  I n=INT(F1(1257,text)), count=0, prev=0;
  if(n!=end_byte-start_byte)return 0;
  for(I i=0;i<n;++i){
    I c=INT(F2(1331,text,FIX(i)));
    if(c>=128)return 0;
    I word=((c<64?low:high)>>(c&63))&1;
    count+=word&&!prev;
    prev=word;
  }
  return count;
}")
; After a successful strict motion, point is on a word boundary and
; word-move-empty-char-table exists. A transition to word syntax counts
; a word only when no other rule can split two such characters. Check
; the active syntax, script, category and boundary tables on every call.
; For a single separating pair, its first category must never occur.
(defun en-ascii-helper ((enabled bool)) str
  (cat "static V lp_ascii_words(V forward,V properties,V escapes,V boundaries,V scripts,V separating){"
    (if (not enabled) "return 0;}" "
  V start=F0(766),end=F0(750);
  I n=INT(end)-INT(start);
  if(n<4096||n>1048576||F1(1342,properties)||F1(1342,escapes))return 0;
  V fn=F1(1357,forward);
  if(!F1(1372,fn)||F1(1299,fn)||!F2(1249,F1(1303,fn),F1(1354,forward)))return 0;
  V first=F1(744,start),last=F1(744,end);
  if(!ISINT(first)||!ISINT(last)||INT(last)-INT(first)!=n)return 0;
  V table=F1(1342,boundaries),script=F1(1342,scripts),sep=F1(1342,separating);
  if(!F1(1379,table)||!F1(1379,script)||F1(1346,NIL))return 0;
  V category=NIL;
  if(sep){
    if(!ISCONS(sep)||F1(1362,sep)||!ISCONS(F1(1363,sep)))return 0;
    category=F1(1363,F1(1363,sep));
    if(!ISINT(category)||INT(category)<32||INT(category)>126)return 0;
  }
  V low=0,high=0,common=NIL;
  for(I i=0;i<128;){
    V ch=FIX(i);
    if(F1(473,ch)==FIX(119)){
      if(F2(1331,table,ch))return 0;
      V group=F2(1331,script,ch);
      if((low||high)&&group!=common)return 0;
      common=group;
      if(category){
        V set=F1(829,ch);
        if(set&&F2(1331,set,category))return 0;
      }
      if(i<64)low=low|(((V)1)<<i);
      else high=high|(((V)1)<<(i-64));
    }
    ++i;
  }
  return LP_ASCII_RUNS(low,high,INT(first),INT(last));
}")))
(defun en-count-suffix ((f node) (dst str)) unit
  (let ((args (node "")))
    (set-tag! (at (at f 9) 15) "words")
    (each (read-all "forward-word parse-sexp-lookup-properties words-include-escapes
                     word-move-empty-char-table char-script-table word-separating-categories")
      (lambda ((sym node)) unit (put args (em-ref f (tag sym)))))
    (em-line f (cat3 "if(step==32&&limit==256){V suffix=lp_ascii_words(" (join args ",") ");"))
    (em-line f (cat4 "if(suffix){" dst "=lp_add(FIX(suffix)," (cat dst ");F1(776,F0(750));POLL();break;}}")))))
(defun en-batch-words ((f node) (counter node)) unit
  (let ((sym (em-ref f "forward-word-strictly")) (dst (get counter 0)))
    ; Standalone native-comp and our grouped preload units use different
    ; filenames. Both require a named native subr in the preload directory.
    (let ((file (em-ref f "native-comp-unit-file")))
      (em-line f (cat4 "if(F1(1342," (em-ref f "inhibit-field-text-motion") ")&&(lp_preloaded(" sym))
      (em-line f (cat4 "," file "," (em-ref f "\"/preloaded/subr-\"")))
      (em-line f (cat4 ")||lp_preloaded(" sym "," file))
      (em-line f (cat3 "," (em-ref f "\"/preloaded/lispect-preload-\"") "))){")))
    (em-line f (cat3 "V original=F1(1357," sym ");"))
    ; Start small for short regions. After the first partial large step,
    ; rewind once and finish in small blocks, then the original scalar loop.
    (em-line f (cat3 "for(I step=32,limit=256;original==F1(1357," sym ");){V start=F0(766);"))
    (em-line f "if(!FN(2,original,FIX(step))){F1(776,start);if(step==32)break;step=limit=32;continue;}")
    (em-line f (cat4 dst "=lp_add(FIX(step)," dst ");"))
    (en-count-suffix f dst)
    (em-line f "step=limit;POLL();}}")))
(defun en-batch ((f node) (env node) (x node)) unit
  (when (and (not (found (at f 6))) (or (= (size x) 3) (and (= (size x) 4) (en-only-empty (at x 2)))))
    (let ((counter (en-counter env x)) (test (at x 1)))
      (when (found counter)
        (em-line f (cat4 "if(" (en-ordinary counter) "&&ISINT(" (cat (get counter 0) ")){")))
        (if (and (= (size x) 3) (iv-arity test "forward-word-strictly" 1) (= (get test 1) "1"))
          (en-batch-words f counter)
          (en-batch-search f env test counter))
        (em-line f "}")))))

; A fresh pair can be split into ordinary rooted Lisp values if all uses
; are projections. Never create a tagged pointer to compiler-owned storage.
(defun en-primitive? ((f node) (op str)) bool
  (let ((u (at f 9)))
    (and (not (found (lookup (at u 6) op)))
         (not (found (lookup (at u 5) op)))
         (not (found (named-lookup (at u 9) op))))))
(defun en-projection? ((x node)) bool
  (and (= (size x) 2) (or (= (head x) "car") (= (head x) "cdr")
                           (= (head x) "car-safe") (= (head x) "cdr-safe"))))
(defun en-immediate-pair ((f node) (env node) (x node)) str
  (let* ((p (at x 1)) (a (em-expr f env (at p 1))) (b (em-expr f env (at p 2))))
    ; Keep the same load-time checks as the ordinary primitive calls.
    (en-slow f "cons" (node "")) (en-slow f (head x) (node ""))
    (if (begins (head x) "car") a b)))

; The grammar is closed: no stores, aliases, quoted reader expressions,
; macro expansion, nested scopes or captures of NAME can enter this body.
(defun en-pair-use? ((f node) (x node) (name str)) bool
  (cond ((not (group? x)) (or (integer? (tag x)) (= (tag x) "nil") (= (tag x) "t")))
        ((en-projection? x) (and (= (get x 1) name) (en-primitive? f (head x))))
        (else (and (or (en-scalar-op (head x)) (= (head x) "eq") (= (head x) "list"))
                   (en-primitive? f (head x)) (<= (size x) 160)
                   (fold (i 1 (size x)) (ok true)
                     (and ok (en-pair-use? f (at x i) name)))))))
(defun en-pair-use ((f node) (env node) (x node) (a str) (b str)) str
  (cond ((not (group? x)) (em-expr f env x))
        ((en-projection? x) (if (begins (head x) "car") a b))
        (else (let ((args (node "")))
                (fold (i 1 (size x)) (k 0)
                  (put args (en-pair-use f env (at x i) a b)) 0)
                (em-call f (head x) args)))))

; The list has a single owner. Each iteration consumes its old head
; exactly once and the final length is its only observer. Keep the test,
; poll and induction update, including non-fixnum arithmetic and errors.
(defun en-independent? ((f node) (env node) (x node) (name str)) bool
  (if (group? x)
    (and (en-scalar-op (head x)) (en-primitive? f (head x)) (<= (size x) 3)
         (fold (i 1 (size x)) (ok true)
           (and ok (en-independent? f env (at x i) name))))
    (and (/= (tag x) name)
         (or (integer? (tag x)) (= (tag x) "nil") (= (tag x) "t")
             (found (lookup env (tag x)))))))
(defun en-count-loop? ((f node) (env node) (x node) (name str)) bool
  (and (= (size x) 4) (iv-arity (at x 3) "length" 1) (= (get (at x 3) 1) name)
       (en-primitive? f "length") (en-primitive? f "while") (en-primitive? f "setq")
       (let ((body (at x 2)) (linked (node "")))
         (and (= (head body) "while") (>= (size body) 3)
              (en-independent? f env (at body 1) name)
              (fold (i 2 (size body)) (ok true)
                (let ((step (at body i)))
                  (and ok (iv-arity step "setq" 2)
                       (let ((rhs (at step 2)))
                         (if (= (get step 1) name)
                           (and (iv-arity rhs "cons" 2) (= (get rhs 2) name)
                                (en-independent? f env (at rhs 1) name)
                                (progn (set-tag! linked "yes") true))
                           (and (= (size (lookup env (get step 1))) 1)
                                (en-independent? f env rhs name)))))))
              (found linked)))))
(defun en-count-loop ((f node) (env node) (body node) (name str)) str
  (let ((count (em-save f "FIX(0)")))
    (em-line f "for(;;){")
    (em-line f (cat3 "if(!TRUTH(" (em-expr f env (at body 1)) "))break;"))
    (em-poll f)
    (fold (i 2 (size body)) (k 0)
      (let ((step (at body i)))
        (if (= (get step 1) name)
          (progn
            ; A discarded element expression can still signal an error.
            (em-expr f env (at (at step 2) 1))
            (em-set f count (cat3 "lp_inc(" count ")")))
          (progn (em-expr f env step) (progn0))) 0))
    (em-line f "}") count))

(defun en-owned-let ((f node) (env node) (x node)) str
  (if (not (and (not (found (at f 6))) (or (= (size x) 3) (= (size x) 4))
                (= (size (at x 1)) 1) (= (size (at (at x 1) 0)) 2)
                (em-name? (head (at (at x 1) 0)))
                (not (en-special f (head (at (at x 1) 0)))) (en-primitive? f "cons")))
    (en-locals f env x)
    (let* ((p (at (at x 1) 0)) (name (head p)) (rhs (at p 1))
           (pair (and (= (size x) 3) (iv-arity rhs "cons" 2)
                      (en-independent? f env (at rhs 1) "") (en-independent? f env (at rhs 2) "")
                      (en-pair-use? f (at x 2) name)))
           (count (and (= (tag rhs) "nil") (en-count-loop? f env x name))))
      (if (not (or pair count)) (en-locals f env x)
        (let* ((dst (em-slot f)) (id (em-entry (at f 1) name))
               (slot (en-flag-index f id)))
          ; The fallback also registers the dynamic slot and primitive guards.
          (em-line f (cat3 "if(dynamic_slot[" slot "]){"))
          (em-set f dst (en-locals f env x))
          (em-line f "}else{")
          (em-set f dst (if count (en-count-loop f env (at x 2) name)
                          (let* ((a (em-expr f env (at rhs 1))) (b (em-expr f env (at rhs 2))))
                            (en-pair-use f env (at x 2) a b))))
          (em-line f "}") dst)))))
