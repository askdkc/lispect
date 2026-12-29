; Native blocks for configured Emacs translation units. Values are typed
; SSA slots. Each incoming edge passes a tuple to its target. Construct
; the LLVM phi nodes only after checking all predecessors and arguments.
; The input is generated from a trusted checkout, not a safe Lisp dialect.
(defun eu-text ((x node)) str
  (require (= (tag x) "\"") "unit: expected foreign spelling")
  (get x 0))
(defun eu-num ((x node)) i64
  (require (integer? (tag x)) "unit: expected index")
  (pos x))
(defun eu-ty ((x node)) str
  (if (= (tag x) "\"") (eu-text x) (tag x)))
(defun eu-type ((t str)) str
  (require (or (= t "ptr") (and (begins t "i") (> (bytes t) 1) (integer? (slice t 1 (bytes t))))
               (= t "double") (= t "float") (begins t "[") (begins t "%")
               (begins t "{") (begins t "<")) "unit: unknown scalar type")
  t)
(defun eu-slot ((f node) (id node)) node
  (let ((i (eu-num id)) (slots (at f 4)))
    (require (and (>= i 0) (< i (size slots))) "unit: unknown slot")
    (at slots i)))
(defun eu-value ((f node) (t str) (v node)) str
  (eu-type t)
  (if (= (tag v) "\"") (eu-text v)
    (let ((slot (eu-slot f v)))
      (require (= t (eu-ty (at slot 0))) "unit: operand type mismatch")
      (eu-text (at slot 1)))))
(defun eu-typed ((f node) (t str) (v node)) str
  (cat3 t " " (eu-value f t v)))
(defun eu-align ((x node)) str
  (let ((n (eu-num x)))
    (require (and (> n 0) (= (logand n (- n 1)) 0)) "unit: invalid alignment")
    (cat ", align " (tag x))))
(defun eu-call ((f node) (ty str) (expr node)) str
  (let ((args (node "")) (fn (eu-value f "ptr" (at expr 4))))
    (fold (i 6 (size expr)) (k 0)
      (let ((a (at expr i)))
        (put args (if (= (head a) "metadata") (cat "metadata " (eu-text (at a 1)))
                    (cat4 (eu-ty (at a 0)) " " (eu-text (at a 1)) (eu-value f (eu-ty (at a 0)) (at a 2))))) 0))
    (cat4 (eu-text (at expr 1)) "call " (eu-text (at expr 2))
      (cat4 ty " " (eu-text (at expr 3)) (cat4 fn "(" (join args ", ") (cat ")" (eu-text (at expr 5))))))))
(defun eu-rhs ((f node) (ty str) (x node)) str
  (let ((op (head x)))
    (cond
      ((= op "binary")
       (arity x 4)
       (require (/= ty "ptr") "unit: arithmetic on a pointer")
       (cat4 (get x 1) " " (eu-text (at x 2))
             (cat3 (eu-typed f ty (at x 3)) ", " (eu-value f ty (at x 4)))))
      ((= op "compare")
       (arity x 5)
       (require (or (= ty "i1") (begins ty "<")) "unit: comparison must produce a bit")
       (let ((t (eu-ty (at x 3))))
         (cat4 (get x 1) " " (eu-text (at x 2))
               (cat4 " " (eu-typed f t (at x 4)) ", " (eu-value f t (at x 5))))))
      ((= op "cast")
       (arity x 4)
       (cat4 (get x 1) " " (eu-text (at x 2))
             (cat3 (eu-typed f (eu-ty (at x 3)) (at x 4)) " to " ty)))
      ((= op "choose")
       (arity x 4)
       (cat4 "select " (eu-typed f (eu-ty (at x 1)) (at x 2)) ", "
         (cat3 (eu-typed f ty (at x 3)) ", " (eu-typed f ty (at x 4)))))
      ((= op "next-argument") (arity x 1) (cat4 "va_arg ptr " (eu-value f "ptr" (at x 1)) ", " ty))
      ((= op "landing")
       (let ((clauses (node "")))
         (fold (i 1 (size x)) (k 0)
           (let ((a (at x i)))
             (put clauses (if (= (head a) "cleanup") "cleanup"
                            (cat "catch " (eu-typed f "ptr" (at a 1))))) 0))
         (cat4 "landingpad " ty "\n          " (join clauses "\n          "))))
      ((= op "offset")
       (require (and (or (= ty "ptr") (begins ty "<")) (>= (size x) 6)) "unit: invalid address result")
       (let ((indices (node "")))
         (fold (i 5 (size x)) (k 0)
           (let ((a (at x i)))
             (require (or (begins (eu-ty (at a 0)) "<") (= (eu-ty (at a 0)) "i32") (= (eu-ty (at a 0)) "i64")) "unit: expected integer index")
             (put indices (eu-typed f (eu-ty (at a 0)) (at a 1))) 0))
         (cat4 "getelementptr " (eu-text (at x 1)) (eu-text (at x 2))
               (cat4 ", " (eu-typed f (eu-ty (at x 3)) (at x 4)) ", " (join indices ", ")))))
      ((= op "read")
       (arity x 3)
       (cat4 "load " (eu-text (at x 1)) ty
             (cat3 ", " (eu-typed f "ptr" (at x 2)) (eu-align (at x 3)))))
      ((= op "stack")
       (require (and (= ty "ptr") (or (= (size x) 3) (= (size x) 5))) "unit: stack shape")
       (cat4 "alloca " (eu-text (at x 1))
             (if (= (size x) 3) "" (cat ", " (eu-typed f (get x 3) (at x 4))))
             (eu-align (at x 2))))
      ((or (= op "extractvalue") (= op "insertvalue") (= op "extractelement")
           (= op "insertelement") (= op "shufflevector"))
       (let ((args (one "" (node (eu-typed f (eu-ty (at x 1)) (at x 2))))))
         (fold (i 3 (size x)) (k 0)
           (let ((a (at x i)))
             (put args (if (group? a) (eu-typed f (eu-ty (at a 0)) (at a 1)) (decimal (eu-num a)))) 0))
         (cat3 op " " (join args ", "))))
      ((or (= op "freeze") (= op "fneg")) (arity x 1) (cat3 op " " (eu-typed f ty (at x 1))))
      ((= op "invoke") (eu-call f ty x))
      (else (error (cat "unit: unsupported expression " op)) ""))))

(defun eu-edge ((f node) (incoming node) (src str) (edge node)) str
  (let ((i (integer (head edge))))
    (require (and (> i 0) (< i (size incoming))) "unit: invalid branch destination")
    (let* ((target (at f (+ 5 i))) (params (at target 2)) (values (at incoming i)))
      (arity edge (size params))
      (fold (j 0 (size params)) (k 0)
        (let* ((slot (eu-slot f (at params j))) (arg0 (eu-value f (eu-ty (at slot 0)) (at edge (+ j 1)))))
          (put (at values j) (cat4 "[ " arg0 ", %" (cat src " ]"))) 0))
      (cat "label %" (eu-text (at target 1))))))
(defun eu-term ((f node) (incoming node) (label str) (x node)) str
  (let ((op (head x)))
    (cond
      ((= op "resume") (arity x 2) (cat "resume " (eu-typed f (eu-ty (at x 1)) (at x 2))))
      ((= op "dispatch")
       (let ((labels (node "")))
         (fold (i 2 (size x)) (k 0)
           (put labels (eu-edge f incoming label (at x i))) 0)
         (cat4 "indirectbr ptr " (eu-value f "ptr" (at x 1)) ", [" (cat (join labels ", ") "]"))))
      ((= op "try")
       (let* ((a (eu-edge f incoming label (at x 2))) (b (eu-edge f incoming label (at x 3))))
         (cat4 "          to " a " unwind " b)))
      ((= op "jump") (arity x 1) (cat "br " (eu-edge f incoming label (at x 1))))
      ((= op "branch")
       (arity x 3)
       (let* ((a (eu-edge f incoming label (at x 2))) (b (eu-edge f incoming label (at x 3))))
         (cat4 "br " (eu-typed f "i1" (at x 1)) ", " (cat3 a ", " b))))
      ((= op "case")
       (let* ((t (get x 1)) (dest (eu-edge f incoming label (at x 3))) (lines (node "")))
         (put lines (cat4 "switch " (eu-typed f t (at x 2)) ", " (cat dest " [")))
         (fold (i 4 (size x)) (k 0)
           (let ((a (at x i)))
             (put lines (cat4 "    " (eu-typed f t (at a 0)) ", " (eu-edge f incoming label (at a 1)))) 0))
         (put lines "  ]") (join lines "\n")))
      ((= op "return")
       (if (= (eu-ty (at f 2)) "void") (progn (arity x 0) "ret void")
         (progn (arity x 1) (cat "ret " (eu-typed f (eu-ty (at f 2)) (at x 1))))))
      ((= op "unreachable") (arity x 0) "unreachable")
      (else (error "unit: block must end in control transfer") ""))))

(defun eu-define ((f node) (next node) (id node)) node
  (require (= (pos next) (eu-num id)) "unit: duplicate or missing definition")
  (move next (+ (pos next) 1))
  (eu-slot f id))
(defun eu-statement ((f node) (next node) (x node)) str
  (cond ((= (head x) "bind")
         (arity x 2)
         (let ((slot (eu-define f next (at x 1))))
           (cat3 (eu-text (at slot 1)) " = " (eu-rhs f (eu-type (eu-ty (at slot 0))) (at x 2)))))
        ((= (head x) "write")
         (arity x 5)
         (cat4 "store " (eu-text (at x 1)) (eu-typed f (eu-ty (at x 2)) (at x 3))
               (cat3 ", " (eu-typed f "ptr" (at x 4)) (eu-align (at x 5)))))
        ((= (head x) "do")
         (arity x 1)
         (require (= (head (at x 1)) "invoke") "unit: expected effectful call")
         (eu-call f "void" (at x 1)))
        (else (error "unit: unexpected statement") "")))
; Ownership for imported native blocks. ARM64 ABI byte sizes only.
; A negative extent means an unknown layout, not an unbounded allocation.
(defun eu-width ((s str)) i64
  (cond ((or (= s "ptr") (= s "i64") (= s "double")) 8)
        ((or (= s "i32") (= s "float")) 4)
        ((= s "i16") 2) ((or (= s "i8") (= s "i1")) 1)
        ((= s "i128") 16)
        ((or (begins s "[") (begins s "<"))
         (let ((p (node "1")))
           (while (and (< (pos p) (bytes s)) (>= (peek s (pos p)) 48) (<= (peek s (pos p)) 57))
             (move p (+ 1 (pos p))))
           (if (and (> (pos p) 1) (<= (pos p) 10) (< (+ (pos p) 4) (bytes s))
                    (= (slice s (pos p) (+ (pos p) 3)) " x "))
             (let ((w (eu-width (slice s (+ (pos p) 3) (- (bytes s) 1)))))
               (if (and (> w 0) (<= w 1000000000))
                 (* w (integer (slice s 1 (pos p)))) -1)) -1)))
        (else -1)))
(defun eu-literal ((x node)) str
  (if (and (= (tag x) "\"") (dialect-digits? (get x 0)) (<= (bytes (get x 0)) 16))
    (get x 0) "?"))
(defun eu-count ((w i64) (count str)) i64
  (if (or (< w 0) (> w 1000000000) (= count "?") (> (bytes count) 9) (< (integer count) 0))
    -1 (* w (integer count))))
(defun eu-callee ((x node)) str
  (if (and (= (head x) "invoke") (= (get x 4) "\"")) (eu-text (at x 4)) ""))
; Slot -> (allocation record, signed byte offset). Lifetimes belong to
; allocations, so ending one also invalidates all derived addresses.
(defun eu-address ((slots node) (v node)) node
  (if (= (tag v) "\"") (missing) (at slots (eu-num v))))
; Named LLVM types in the module header retain the ABI layout of C records.
; Resolve by-value dependencies lazily. Pointers never recurse into the
; pointee. Unsupported, cyclic or opaque records have no inferred extent.
(defun eu-records ((text str)) node
  (let ((records (node "")) (darwin (node "")))
    (each (split-lines (cat text "\n")) (lambda ((line node)) unit
      (let ((s (tag line)))
        (when (= s "target datalayout = \"e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32\"")
          (set-tag! darwin "yes"))
        (when (begins s "%")
          (let ((p (node "1")))
            (while (and (< (pos p) (bytes s)) (/= (peek s (pos p)) 32)) (tick p))
            (when (and (< (+ (pos p) 8) (bytes s)) (= (slice s (pos p) (+ (pos p) 8)) " = type "))
              (push! records (one (slice s 0 (pos p)) (node (slice s (+ (pos p) 8) (bytes s)))))))))))
    (if (found darwin) records (node ""))))
(defun eu-pad ((n i64) (align i64)) i64
  (logand (+ n (- align 1)) (- 0 align)))
; Layout = size, alignment, followed by (field-type byte-offset) pairs.
(defun eu-layout ((records node) (ty str) (depth i64)) node
  (cond
    ((> depth 64) (missing))
    ((begins ty "%")
     (let ((decl (lookup records ty)))
       (when (and (found decl) (= (size decl) 1))
         (push! decl (missing))
         (let* ((body (get decl 0)) (packed (begins body "<{ "))
                (start (if packed 3 2)) (end (- (bytes body) start))
                (layout (one "0" (node "1"))) (cursor (iv-num start)))
           (when (and (or packed (begins body "{ ")) (> end start)
                      (= (slice body end (bytes body)) (if packed " }>" " }")))
             (while (and (found layout) (< (pos cursor) end))
               (let ((begin (pos cursor)))
                 (while (and (< (pos cursor) end) (/= (peek body (pos cursor)) 44)) (tick cursor))
                 (let* ((field (slice body begin (pos cursor))) (child (eu-layout records field (+ depth 1))))
                   (if (and (found child) (<= (pos layout) 1000000000))
                     (let* ((align (if packed 1 (pos (at child 0)))) (off (eu-pad (pos layout) align)))
                       (when (> align (pos (at layout 0))) (move (at layout 0) align))
                       (push! layout (one field (iv-num off)))
                       (move layout (+ off (pos child))))
                     (set-tag! layout "")))
                 (move cursor (+ (pos cursor) 2))))
             (when (and (found layout) (<= (pos layout) 1000000000))
               (move layout (eu-pad (pos layout) (pos (at layout 0))))
               (set-at! decl 1 layout)))))
       (if (found decl) (at decl 1) (missing))))
    ((begins ty "[")
     (let ((p (node "1")))
       (while (and (< (pos p) (bytes ty)) (>= (peek ty (pos p)) 48) (<= (peek ty (pos p)) 57)) (tick p))
       (if (and (> (pos p) 1) (<= (pos p) 10) (< (+ (pos p) 4) (bytes ty))
                (= (slice ty (pos p) (+ (pos p) 3)) " x "))
         (let* ((elem (slice ty (+ (pos p) 3) (- (bytes ty) 1))) (child (eu-layout records elem (+ depth 1))))
           (if (and (found child) (<= (pos child) 1000000000))
             (two (decimal (* (integer (slice ty 1 (pos p))) (pos child))) (at child 0) (node elem))
             (missing))) (missing))))
    ((begins ty "<") (missing))
    (else (let ((w (eu-width ty)))
            (if (> w 0) (one (decimal w) (iv-num w)) (missing))))))
(defun eu-stride ((records node) (ty str)) i64
  (if (or (begins ty "%") (begins ty "["))
    (let ((layout (eu-layout records ty 0))) (if (found layout) (pos layout) -1))
    (eu-width ty)))
(defun eu-offset ((records node) (base node) (x node)) node
  (let ((ty (node (eu-text (at x 2)))) (offset (node (get base 1))))
    (fold (i 5 (size x)) (k 0)
      (unless (= (tag offset) "?")
        (let ((delta (eu-literal (at (at x i) 1))))
          (cond
            ((or (= delta "?") (> (bytes delta) 9) (> (bytes (tag offset)) 17)) (set-tag! offset "?"))
            ((and (> i 5) (begins (tag ty) "%"))
             (let ((layout (eu-layout records (tag ty) 0)) (idx (integer delta)))
               (if (found layout)
                 (progn
                   (require (and (>= idx 0) (< (+ idx 1) (size layout))) "unit: invalid record field")
                   (let ((field (at layout (+ idx 1))))
                     (set-tag! ty (tag field))
                     (move offset (+ (pos offset) (pos (at field 0))))))
                 (set-tag! offset "?"))))
            (else
              (when (> i 5)
                (let ((array (eu-layout records (tag ty) 0)))
                  (if (and (begins (tag ty) "[") (found array)) (set-tag! ty (get array 1))
                    (set-tag! ty "?"))))
              (unless (= delta "0")
                (let ((w (eu-stride records (tag ty))))
                  (if (and (> w 0) (<= w 1000000000))
                    (move offset (+ (pos offset) (* w (integer delta))))
                    (set-tag! offset "?")))))))) 0)
    (two (tag base) (at base 0) offset)))
; Normalize one-origin i64 arithmetic for both propagation and loop analysis.
; Never infer a scalar from a missing owner: it may be another address
; whose provenance has not reached this instruction yet.
(defun eu-delta ((scalars node) (v node)) bool
  (if (= (tag v) "\"") (/= (eu-literal v) "?") (found (at scalars (eu-num v)))))
(defun eu-shift ((scalars node) (x node)) node
  (let* ((op (get x 1))
         (swap (and (/= op "sub") (eu-delta scalars (at x 3))))
         (base (at x (if swap 4 3))) (step (at x (if swap 3 4)))
         (n (eu-literal step)))
    (cond
      ((or (= (tag base) "\"") (not (eu-delta scalars step))) (missing))
      ((or (= op "add") (= op "sub"))
       (add (two "(" (node "shift") base)
            (node (if (and (= op "sub") (/= n "?")) (decimal (- 0 (integer n))) n))))
      ; Check the actual address after tagging or untagging. Neither the
      ; base nor an interior address is assumed to have zero low bits.
      ((or (and (= op "or") (/= n "?") (>= (integer n) 0) (< (integer n) 8))
           (and (= op "and") (= n "-8")))
       (add (two "(" (node "shift") base) (node "?")))
      (else (missing)))))
(defun eu-derive ((records node) (slots node) (x node)) node
  (let ((op (head x)))
    (cond
      ((= op "shift")
       (let ((a (eu-address slots (at x 1))) (delta (get x 2)))
         (if (found a)
           (two (tag a) (at a 0)
             (if (or (= delta "?") (= (get a 1) "?") (> (bytes (get a 1)) 17))
               (node "?") (iv-num (+ (pos (at a 1)) (integer delta)))))
           (missing))))
      ((= op "offset")
       (let ((base (eu-address slots (at x 4))))
         (if (found base) (eu-offset records base x) (missing))))
      ((and (= op "cast") (= (get x 1) "ptrtoint")) (eu-address slots (at x 4)))
      ((and (= op "cast") (= (get x 1) "inttoptr"))
       ; A narrowed integer may have lost high address bits. Retain
       ; ownership, but never reuse the source's static offset.
       (let ((a (eu-address slots (at x 4))))
         (if (and (found a) (/= (eu-ty (at x 3)) "i64"))
           (two (tag a) (at a 0) (node "?")) a)))
      ((= op "freeze") (eu-address slots (at x 1)))
      (else (missing)))))
(defun eu-event ((address node) (block i64) (action str)) unit
  (let* ((events (at (at address 0) 1)) (key (decimal block))
         (last (if (> (size events) 0) (at events (- (size events) 1)) (missing))))
    (if (= (tag last) key) (put last action)
      (push! events (one key (node action))))))
(defun eu-access ((slots node) (block i64) (pointer node) (width i64)) unit
  (let ((address (eu-address slots pointer)))
    (when (and (= (tag pointer) "\"") (> width 0))
      (require (/= (get pointer 0) "null") "unit: null memory access"))
    (when (and (found address) (/= width 0))
      (let ((extent (pos (at (at address 0) 0))))
        (when (/= (get address 1) "?")
          (let ((offset (pos (at address 1))))
            (require (and (>= offset 0) (or (< extent 0)
                          (if (< width 0) (<= offset extent) (and (< offset extent) (<= width (- extent offset))))))
                     "unit: memory access outside allocation")))
        (eu-event address block "use")))))
(defun eu-free-call ((fn str)) bool
  (or (= fn "@free") (= fn "@xfree") (= fn "@rpl_free") (= fn "@lisp_free")))
(defun eu-resize ((fn str)) bool
  (or (= fn "@xrealloc") (= fn "@xnrealloc") (= fn "@xpalloc") (= fn "@realloc")))
(defun eu-array-alloc ((fn str)) bool
  (or (= fn "@calloc") (= fn "@xcalloc") (= fn "@xnmalloc") (= fn "@xnrealloc")))
; Index in the invoke node of the byte count, not the character count.
; Signatures are those of the Darwin Emacs and gnulib translation units.
(defun eu-byte-count ((fn str)) i64
  (cond
    ((or (= fn "@make_string") (= fn "@make_unibyte_string")
         (= fn "@bzero") (= fn "@explicit_bzero")) 7)
    ((or (= fn "@make_multibyte_string") (= fn "@make_string_from_bytes")
         (= fn "@memchr") (= fn "@memrchr") (= fn "@memset")
         (= fn "@memcmp") (= fn "@bcmp") (= fn "@memcpy") (= fn "@memmove")
         (begins fn "@llvm.memcpy.") (begins fn "@llvm.memmove.") (begins fn "@llvm.memset.")) 8)
    (else 0)))
(defun eu-two-ranges ((fn str)) bool
  (or (= fn "@memcmp") (= fn "@bcmp") (= fn "@memcpy") (= fn "@memmove")
      (begins fn "@llvm.memcpy.") (begins fn "@llvm.memmove.")))
; Older Clang emits (i64 extent, ptr object), newer LLVM emits (ptr object).
; Both change the same ownership state and invalidate the same spill facts.
(defun eu-lifetime-address ((slots node) (x node)) node
  (require (or (= (size x) 7)
               (and (= (size x) 8) (= (head (at x 6)) "i64") (= (size (at x 6)) 3)))
           "unit: invalid lifetime signature")
  (let ((addr (at x (- (size x) 1))))
    (require (and (= (head addr) "ptr") (= (size addr) 3)) "unit: invalid lifetime pointer")
    (eu-address slots (at addr 2))))
(defun eu-call-memory ((slots node) (block i64) (x node)) unit
  (let ((fn (eu-callee x)))
    (cond
      ((or (= fn "@llvm.lifetime.start.p0") (= fn "@llvm.lifetime.end.p0"))
       (let ((a (eu-lifetime-address slots x)))
         (when (found a)
           (require (= (tag (at a 0)) "stack") "unit: lifetime on non-stack allocation")
           ; An opaque struct may have no local layout. LLVM records the
           ; byte extent of the live object on its lifetime marker.
           (let ((extent (at (at a 0) 0)) (n (if (= (size x) 8) (eu-literal (at (at x 6) 2)) "?")))
             (when (and (= (get a 1) "0") (/= n "?") (>= (integer n) 0))
               (if (< (pos extent) 0) (move extent (integer n))
                 (require (<= (integer n) (pos extent)) "unit: lifetime exceeds allocation"))))
           (eu-event a block (if (= fn "@llvm.lifetime.start.p0") "start" "end")))))
      ((or (eu-free-call fn) (eu-resize fn))
       (require (and (> (size x) 6) (= (head (at x 6)) "ptr")) "unit: invalid release arguments")
       (when (= fn "@xpalloc")
         (require (and (= (size x) 11) (= (head (at x 7)) "ptr")) "unit: invalid xpalloc arguments")
         (let ((old (eu-address slots (at (at x 6) 2))) (count (eu-address slots (at (at x 7) 2))))
           (require (or (not (found old)) (/= (tag old) (tag count))) "unit: xpalloc count aliases owner"))
         (eu-access slots block (at (at x 7) 2) 8))
       (let ((a (eu-address slots (at (at x 6) 2))))
         (when (found a)
           (require (/= (tag (at a 0)) "stack") "unit: free of stack allocation")
           (require (or (= (get a 1) "?") (= (get a 1) "0")) "unit: free of interior address")
           (let ((kind (tag (at a 0))))
             (require (and (/= kind "families") (= (= kind "managed") (= fn "@lisp_free")))
                      "unit: wrong allocator family"))
           ; Emacs x-resizers signal on failure. A nullable libc realloc
           ; leaves the original allocation live on failure.
           (eu-event a block (if (and (= fn "@realloc")
                                      (not (repl-contains (eu-text (at x 2)) "nonnull ")))
                                 "use" "free")))))
      ((> (eu-byte-count fn) 0)
       (require (and (> (size x) (eu-byte-count fn)) (= (head (at x 6)) "ptr")
                     (or (not (eu-two-ranges fn)) (= (head (at x 7)) "ptr")))
                "unit: invalid byte range arguments")
       (let* ((n (eu-literal (at (at x (eu-byte-count fn)) 2))) (w (if (= n "?") -1 (integer n))))
         (eu-access slots block (at (at x 6) 2) w)
         (when (eu-two-ranges fn) (eu-access slots block (at (at x 7) 2) w))))
      (else (progn0)))))
; A direct null test of libc realloc selects which owner survives.
; Attach the transition to the outgoing edge, never to the successor
; itself: the successor may be reachable without this call.
(defun eu-resize-edge ((slots node) (block i64) (b node) (id node) (x node)) unit
  (let* ((term (at b (- (size b) 1))) (old (eu-address slots (at (at x 6) 2)))
         (fresh (eu-address slots id)))
    (when (and (= (head term) "branch") (found fresh)
               (not (repl-contains (eu-text (at x 2)) "nonnull ")))
      (fold (j 3 (- (size b) 1)) (k 0)
        (let* ((s (at b j)) (c (if (= (head s) "bind") (at s 2) (missing))))
          (when (and (= (head c) "compare") (= (get s 1) (get term 1))
                     (= (get c 1) "icmp") (= (get c 3) "ptr")
                     (or (and (= (get c 4) (tag id)) (and (= (get c 5) "\"") (= (get (at c 5) 0) "null")))
                         (and (= (get c 5) (tag id)) (and (= (get c 4) "\"") (= (get (at c 4) 0) "null")))))
            (let ((pred (eu-text (at c 2))))
              (when (or (= pred "eq") (= pred "ne"))
                (when (found old)
                  (eu-event old block (cat "retire:" (head (at term (if (= pred "eq") 3 2))))))))) 0)))
    (progn0)))
; Walk both possible lifetime states independently through joins and
; back edges. A later allocation or lifetime.start begins a new lifetime.
(defun eu-lifetime ((graph node) (owner node)) unit
  (let* ((events (at owner 1)) (initial (node "live")) (needed (node ""))
         (work (node "")) (visited (node "")))
    (each events (lambda ((row node)) unit
      (each row (lambda ((event node)) unit
        (when (= (tag event) "start") (set-tag! initial "dead"))
        (when (or (begins (tag event) "retire:") (= (tag event) "end") (= (tag event) "free") (= (tag event) "start"))
          (set-tag! needed "yes"))))))
    (when (found needed)
      (each graph (lambda ((edges node)) unit (push! visited (node ""))))
      (push! work (one "0" (node (tag initial))))
      (let ((cursor (node "0")))
        (while (< (pos cursor) (size work))
          (let* ((task (at work (pos cursor))) (i (pos task)) (seen (at visited i))
                 (state (node (get task 0))) (retire (node "")))
            (move cursor (+ (pos cursor) 1))
            (unless (found (lookup seen (tag state)))
              (put seen (tag state))
              (each (lookup events (tag task)) (lambda ((event node)) unit
                (let ((op (tag event)))
                  (cond ((= op "allocate") (set-tag! state (tag initial)))
                        ((= op "start") (set-tag! state "live"))
                        ((= op "end") (set-tag! state "dead"))
                        ((begins op "retire:") (set-tag! retire (slice op 7 (bytes op))))
                        (else
                          (require (= (tag state) "live") "unit: access outside allocation lifetime")
                          (when (= op "free") (set-tag! state "dead")))))))
              (each (at graph i) (lambda ((dest node)) unit
                (push! work (one (tag dest) (if (= (tag dest) (tag retire)) (node "dead") state))))))))))))
(defun eu-successors ((f node) (term node) (joins node) (src str)) node
  (let ((op (head term)) (edges (node "")))
    (fold (j (cond ((= op "jump") 1) ((= op "case") 3)
                   ((or (= op "try") (= op "branch") (= op "dispatch")) 2)
                   (else (size term))) (size term)) (k 0)
      (let* ((item (at term j)) (edge (if (and (= op "case") (> j 3)) (at item 1) item))
             (dest (head edge)) (params (at (at f (+ 5 (integer dest))) 2)))
        (let ((transfer (node dest)))
          (fold (i 0 (size params)) (n 0)
            (let ((id (at params i)) (v (at edge (+ i 1))))
              (push! (at joins (pos id)) (one src v))
              (push! transfer (two "" id v)) 0))
          (push! edges transfer)) 0))
    edges))
(defun eu-allocation ((records node) (x node)) node
  (let ((fn (eu-callee x)))
    (cond ((= (head x) "stack")
           (let ((w (eu-stride records (eu-text (at x 1)))))
             (two "stack" (iv-num (if (= (size x) 3) w (eu-count w (eu-literal (at x 4))))) (node ""))))
          ((= fn "@xpalloc")
           (require (and (= (size x) 11) (= (head (at x 7)) "ptr") (= (head (at x 10)) "i64"))
                    "unit: invalid xpalloc arguments")
           (two "heap" (iv-num -1) (node "")))
          ((eu-array-alloc fn)
           (let ((i (if (= fn "@xnrealloc") 7 6)))
             (require (and (= (size x) (+ i 2)) (= (head (at x i)) "i64")
                           (= (head (at x (+ i 1))) "i64")) "unit: invalid array allocation")
             (let ((n (eu-literal (at (at x i) 2))) (w (eu-literal (at (at x (+ i 1)) 2))))
               (two "heap" (iv-num (if (= w "?") -1 (eu-count (integer w) n))) (node "")))))
          ((or (= fn "@malloc") (= fn "@xmalloc") (= fn "@xzalloc") (= fn "@lisp_malloc")
               (= fn "@realloc") (= fn "@xrealloc"))
           (let ((i (if (eu-resize fn) 7 6)))
             (require (and (> (size x) i) (= (head (at x i)) "i64")) "unit: invalid byte allocation")
             (let ((n (eu-literal (at (at x i) 2))))
               (two (if (= fn "@lisp_malloc") "managed" "heap")
                    (iv-num (if (= n "?") -1 (integer n))) (node "")))))
          (else (missing)))))
; Carry the allocation base, count and element size through the same
; edge as the pointer. A branch-local allocation need not dominate the
; join, so none of its operands may be read in the successor directly.
(defun eu-base ((f node) (a node)) str
  (if (= (get (at a 0) 2) "merged") (cat "%lp.base." (tag a)) (eu-value f "ptr" a)))
(defun eu-heap-flag ((a node)) str
  (let ((kind (tag (at a 0))))
    (cond ((or (= kind "mixed") (= kind "families")) (cat "%lp.heap." (tag a)))
          ((= kind "stack") "0") (else "1"))))
(defun eu-shadow ((id str) (condition str) (inputs node) (rows node)
                  (part i64) (name str) (ty str)) str
  (let ((fields (node "")))
    (fold (j 0 (size rows)) (n 0)
      (let ((v (get (at rows j) part)))
        (put fields (if (= condition "")
          (cat4 "[ " v ", %" (cat (tag (at inputs j)) " ]"))
          (cat3 ty " " v))) 0))
    (cat4 "  %lp." name (cat3 "." id " = ")
      (cat (if (= condition "") (cat3 "phi " ty " ") (cat3 "select i1 " condition ", "))
           (join fields ", ")))))
(defun eu-address-width ((f node) (id node)) bool
  (let ((ty (eu-ty (at (eu-slot f id) 0))))
    (or (= ty "ptr") (= ty "i64"))))
(defun eu-combine ((f node) (slots node) (id node) (inputs node) (condition str)) node
  (let ((rows (node "")) (kind (node "")) (first (node "")) (same (node "yes"))
        (offset (node "")) (common (node "")) (known (node "yes")))
    (each inputs (lambda ((item node)) unit
      (let ((a (eu-address slots (at item 0))))
        (if (not (found a)) (set-tag! known "")
          (let* ((owner (at a 0)) (dims (eu-dimensions f owner)))
            (unless (found kind) (set-tag! kind (tag owner)))
            (unless (= (tag owner) (tag kind))
              (set-tag! kind (if (or (= (tag owner) "managed") (= (tag kind) "managed")
                                     (= (tag owner) "families") (= (tag kind) "families"))
                                 "families" "mixed")))
            (unless (found first)
              (set-tag! first (tag a)) (set-tag! offset (get a 1)) (push! common owner))
            (unless (= (tag a) (tag first)) (set-tag! same ""))
            (unless (= (get a 1) (tag offset)) (set-tag! offset "?"))
            (when (found dims)
              (let ((row (add (two "" (node (eu-base f a)) (node (tag dims))) (at dims 0))))
                (put row (eu-heap-flag a))
                (push! rows row))))))))
    (cond
      ((not (found known)) (missing))
      ((found same) (two (tag first) (at common 0) offset))
      ((or (/= (size rows) (size inputs)) (not (eu-address-width f id))) (missing))
      (else
        (let ((owner (two (tag kind) (node "-1") (node ""))) (defs (node "")))
          (put defs (eu-shadow (tag id) condition inputs rows 0 "base" "ptr"))
          (put defs (eu-shadow (tag id) condition inputs rows 1 "count" "i64"))
          (put defs (eu-shadow (tag id) condition inputs rows 2 "stride" "i64"))
          (put defs (eu-shadow (tag id) condition inputs rows 3 "heap" "i64"))
          (put owner "merged") (put owner (join defs "\n")) (put owner (tag id))
          (two (tag id) owner (node "?")))))))
(defun eu-choice ((f node) (slots node) (id node) (x node)) node
  (if (or (/= (eu-ty (at x 1)) "i1") (= (get x 2) "\"")) (missing)
    (eu-combine f slots id (two "" (one "" (at x 3)) (one "" (at x 4)))
                (eu-value f "i1" (at x 2)))))
; Check the source lifetime before forwarding a pointer. Phi operands
; live on the incoming edges, where branch-local allocations are valid.
(defun eu-transfer ((slots node) (block i64) (id node) (v node)) unit
  (let ((a (at slots (pos id))))
    (when (and (= (tag a) (tag id)) (= (get (at a 0) 2) "merged"))
      (eu-event (eu-address slots v) block "use"))))
; A loop-carried address may depend on its own next value. After ordinary
; propagation stalls, walk the pointer dependencies back to every entry.
; A cycle alone proves nothing. Require at least one resolved address,
; the same owner on every entry and no opaque source. The offset varies
; across iterations, so check the actual address at each access.
(defun eu-loop-address ((f node) (slots node) (joins node) (defs node) (id i64)) node
  (let ((work (one "" (iv-num id))) (seen (node "")) (cursor (node "0"))
        (base (node "")) (valid (node "yes")))
    (while (and (found valid) (< (pos cursor) (size work)))
      (let ((v (at work (pos cursor))))
        (move cursor (+ 1 (pos cursor)))
        (cond
          ((= (tag v) "\"") (set-tag! valid ""))
          ((not (found (lookup seen (tag v))))
           (put seen (tag v))
           (let* ((i (eu-num v)) (a (at slots i)) (x (at defs i)) (edges (at joins i)))
             (cond
               ((not (eu-address-width f v)) (set-tag! valid ""))
               ((found a)
                (if (found base)
                  (unless (= (tag base) (tag a)) (set-tag! valid ""))
                  (progn (set-tag! base (tag a)) (push! base (at a 0)))))
               ((> (size edges) 0)
                (each edges (lambda ((edge node)) unit (push! work (at edge 0)))))
               ((or (= (head x) "offset")
                    (and (= (head x) "cast")
                         (or (= (get x 1) "ptrtoint") (= (get x 1) "inttoptr"))))
                (push! work (at x 4)))
               ((or (= (head x) "freeze") (= (head x) "shift")) (push! work (at x 1)))
               ((= (head x) "choose") (push! work (at x 3)) (push! work (at x 4)))
               (else (set-tag! valid "")))))
          (else (progn0)))))
    (if (and (found valid) (found base)) (two (tag base) (at base 0) (node "?")) (missing))))
(defun eu-loops ((f node) (slots node) (joins node) (pending node) (changed node)) unit
  (let ((defs (node "")))
    (fold (i 0 (size joins)) (k 0)
      (let ((edges (at joins i)))
        (when (and (> (size edges) 1) (not (found (at slots i)))
                   (eu-address-width f (iv-num i))
                   (fold (j 0 (size edges)) (seed false)
                     (or seed (found (eu-address slots (at (at edges j) 0))))))
          (when (= (size defs) 0)
            (each slots (lambda ((a node)) unit (push! defs (missing))))
            (each pending (lambda ((s node)) unit (set-at! defs (pos (at s 1)) (at s 2)))))
          (let ((a (eu-loop-address f slots joins defs i)))
            (when (found a) (set-at! slots i a) (set-tag! changed "yes"))))) 0))
  (progn0))
; A spill is an eight-byte store of a tracked pointer or its intact
; integer representation. Address the cell by allocation and byte offset,
; not by spelling: distinct GEPs can refer to the same slot.
(defun eu-cell-key ((a node)) str (cat3 (tag a) ":" (get a 1)))
(defun eu-cell-known ((a node)) bool
  (and (found a) (/= (get a 1) "?") (/= (get (at a 0) 2) "merged")))

; Keep a fact only when the write provably misses its entire eight bytes.
; A lifetime transition kills every stored value in the affected object.
(defun eu-clobber ((facts node) (dest node) (width i64)) node
  (let ((keep (node "")))
    (when (and (found dest) (/= (get (at dest 0) 2) "merged"))
      (each facts (lambda ((fact node)) unit
        (let* ((cell (at fact 0)) (start (pos (at cell 1))))
          (when (or (/= (tag cell) (tag dest))
                    (and (> width 0) (/= (get dest 1) "?")
                         (let ((offset (pos (at dest 1))))
                           (or (>= offset (+ start 8))
                               (and (<= offset start) (<= width (- start offset)))))))
            (push! keep fact))))))
    keep))

(defun eu-spill-write ((slots node) (facts node) (s node)) node
  (let* ((cell (eu-address slots (at s 4))) (ty (eu-ty (at s 2)))
         (value (eu-address slots (at s 3))) (keep (eu-clobber facts cell (eu-width ty))))
    (when (and (or (= ty "ptr") (= ty "i64")) (found value) (eu-cell-known cell))
      (push! keep (two (eu-cell-key cell) cell value)))
    keep))

; Move only complete eight-byte fields. Read facts from the snapshot
; before invalidating the destination, including overlapping memmove.
(defun eu-spill-copy ((slots node) (facts node) (x node)) node
  (let* ((len (eu-literal (at (at x 8) 2)))
         (count (if (or (= len "?") (> (bytes len) 9)) -1 (integer len)))
         (dest (eu-address slots (at (at x 6) 2))))
    (cond
      ((or (/= (size x) 10) (/= (get (at x 9) 2) "\"")
           (/= (eu-text (at (at x 9) 2)) "false")) (node ""))
      ((= count 0) facts)
      (else
        (let ((keep (eu-clobber facts dest count)))
          (when (and (>= count 8) (eu-cell-known dest) (eu-two-ranges (eu-callee x)))
            (let ((src (eu-address slots (at (at x 7) 2))))
              (when (eu-cell-known src)
                (each facts (lambda ((fact node)) unit
                  (let* ((cell (at fact 0)) (delta (- (pos (at cell 1)) (pos (at src 1)))))
                    (when (and (= (tag cell) (tag src)) (>= delta 0) (<= delta (- count 8)))
                      (let* ((offset (iv-num (+ (pos (at dest 1)) delta)))
                             (new (two (tag dest) (at dest 0) offset)))
                        (push! keep (two (eu-cell-key new) new (at fact 1)))))))))))
          keep)))))

(defun eu-spill-call ((slots node) (facts node) (x node)) node
  (let ((fn (eu-callee x)))
    (cond
      ((= (size facts) 0) facts)
      ((or (= fn "@llvm.memcpy.p0.p0.i64") (= fn "@llvm.memmove.p0.p0.i64")
           (= fn "@llvm.memset.p0.i64"))
       (eu-spill-copy slots facts x))
      ((or (= fn "@llvm.lifetime.start.p0") (= fn "@llvm.lifetime.end.p0"))
       (eu-clobber facts (eu-lifetime-address slots x) -1))
      ((or (eu-free-call fn) (eu-resize fn))
       ; free cannot modify stack cells. Their payload may now be dead,
       ; so retain its owner to diagnose subsequent uses.
       (let ((keep (node "")))
         (each facts (lambda ((fact node)) unit
           (when (= (tag (at (at fact 0) 0)) "stack") (push! keep fact))))
         (if (= fn "@xpalloc") (eu-clobber keep (eu-address slots (at (at x 7) 2)) 8) keep)))
      ; Unknown callees may change output arguments, including pointers
      ; to buffers which have just been resized.
      (else (node "")))))

; Facts at a join must agree on all predecessor paths. An unseen edge
; (in particular a loop back edge) supplies no evidence.
(defun eu-spill-entry ((incoming node) (states node)) node
  (let ((out (node "")))
    (when (and (> (size incoming) 0) (< (pos (at incoming 0)) (size states)))
      (each (at states (pos (at incoming 0))) (lambda ((fact node)) unit
        (when (fold (i 1 (size incoming)) (ok true)
                (let ((p (pos (at incoming i))))
                  (and ok (< p (size states))
                       (let ((other (lookup (at states p) (tag fact))))
                         (and (found other) (same-node? (at fact 1) (at other 1)))))))
          (push! out fact)))))
    out))

(defun eu-reloads ((f node) (graph node) (slots node) (changed node)) unit
  (let ((preds (node "")) (states (node "")))
    (each graph (lambda ((edges node)) unit (push! preds (node ""))))
    (fold (i 0 (size graph)) (k 0)
      (each (at graph i) (lambda ((edge node)) unit (push! (at preds (pos edge)) (iv-num i)))) 0)
    (fold (i 0 (size graph)) (k 0)
      (let ((b (at f (+ i 5))))
        (push! states
          (fold (j 3 (size b)) (facts (eu-spill-entry (at preds i) states))
            (let* ((raw (at b j)) (s (if (= (head raw) "try") (at raw 1) raw))
                   (op (head s)) (x (if (= op "bind") (at s 2) (if (= op "do") (at s 1) (missing)))))
              (cond
                ((= op "write")
                 (if (= (eu-text (at s 1)) "") (eu-spill-write slots facts s) (node "")))
                ((= (head x) "invoke") (eu-spill-call slots facts x))
                ((or (= (head x) "next-argument")
                     (and (= (head x) "read") (/= (eu-text (at x 1)) ""))) (node ""))
                (else
                  (when (and (> (size facts) 0) (= (head x) "read")
                             (eu-address-width f (at s 1)) (not (found (at slots (pos (at s 1))))))
                    (let ((cell (eu-address slots (at x 2))))
                      (when (eu-cell-known cell)
                        (let ((fact (lookup facts (eu-cell-key cell))))
                          (when (found fact)
                            (set-at! slots (pos (at s 1)) (at fact 1))
                            (set-tag! changed "yes"))))))
                  facts))))) 0))
    (progn0)))

(defun eu-memory ((records node) (f node)) node
  (let ((scalars (node "")) (math (node "")) (slots (node "")) (owners (node ""))
        (joins (node "")) (graph (node "")) (pending (node "")))
    (each (at f 4) (lambda ((s node)) unit (push! scalars (missing)) (push! slots (missing)) (push! joins (node ""))))
    (fold (i 5 (size f)) (k 0)
      (let* ((b (at f i)) (term (at b (- (size b) 1))))
        (push! graph (eu-successors f term joins (eu-text (at b 1))))
        (fold (j 3 (size b)) (n 0)
          (let* ((raw (at b j)) (s (if (= (head raw) "try") (at raw 1) raw)))
            (when (= (head s) "bind")
              (let* ((id (at s 1)) (x (at s 2)) (owner (eu-allocation records x)))
                (when (and (= (head x) "cast") (or (= (get x 1) "zext") (= (get x 1) "sext"))
                           (= (eu-ty (at (eu-slot f id) 0)) "i64")
                           (let ((w (eu-width (eu-ty (at x 3))))) (and (> w 0) (< w 8))))
                  (set-at! scalars (pos id) (node "yes")))
                (cond ((found owner)
                       (when (= (eu-callee x) "@xpalloc")
                         (require (/= (head (at b j)) "try") "unit: exceptional xpalloc")
                         (require (not (= (eu-text (at x 1)) "musttail ")) "unit: tail-only xpalloc"))
                       (push! owner x)
                       (when (= (tag owner) "stack")
                         (put owner (decimal (eu-stride records (eu-text (at (at owner 2) 1))))))
                       (when (= (eu-callee (at owner 2)) "@xpalloc") (put owner (tag id)))
                       (push! owners (copy owner))
                       (set-at! slots (pos id) (two (tag id) owner (node "0"))))
                      ((and (= (head x) "binary") (= (eu-ty (at (eu-slot f id) 0)) "i64")
                            (or (= (get x 1) "add") (= (get x 1) "sub")
                                (= (get x 1) "or") (= (get x 1) "and")))
                       (push! math s))
                      ((or (= (head x) "offset") (= (head x) "cast") (= (head x) "choose")
                           (= (head x) "freeze")) (push! pending s)) (else (progn0))))) 0)) 0))
    (when (> (size owners) 0)
      (each math (lambda ((s node)) unit
        (let ((shift (eu-shift scalars (at s 2))))
          (when (found shift) (push! pending (add (two "(" (node "bind") (at s 1)) shift))))))
      (let ((changed (node "yes")))
        (while (found changed)
          (set-tag! changed "")
          (fold (i 0 (size joins)) (n 0)
            (when (and (> (size (at joins i)) 0) (not (found (at slots i))))
              (let ((a (eu-combine f slots (iv-num i) (at joins i) "")))
                (when (found a) (set-at! slots i a) (set-tag! changed "yes")))) 0)
          (each pending (lambda ((s node)) unit
            (let ((id (pos (at s 1))))
              (unless (found (at slots id))
                (let ((derived (if (= (head (at s 2)) "choose")
                                   (eu-choice f slots (at s 1) (at s 2))
                                   (eu-derive records slots (at s 2)))))
                  (when (found derived)
                    (set-at! slots id derived)
                    (set-tag! changed "yes")))))))
          (unless (found changed) (eu-loops f slots joins pending changed))
          (unless (found changed) (eu-reloads f graph slots changed)))))
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)) (block (- i 5)))
        (each (at b 2) (lambda ((id node)) unit
          (let ((a (at slots (pos id))))
            (when (= (tag a) (tag id)) (eu-event a block "allocate")))))
        (fold (j 3 (size b)) (n 0)
          (let* ((raw (at b j)) (s (if (= (head raw) "try") (at raw 1) raw)) (op (head s)))
            (cond
              ((= op "bind")
               (let ((x (at s 2)) (id (at s 1)))
                 (let ((a (at slots (pos id))))
                   (when (= (tag a) (tag id)) (eu-event a block "allocate")))
                 (when (= (head x) "choose")
                   (eu-transfer slots block id (at x 3))
                   (eu-transfer slots block id (at x 4)))
                 (cond ((= (head x) "read")
                        (eu-access slots block (at x 2) (eu-stride records (eu-ty (at (eu-slot f id) 0)))))
                       ((= (head x) "invoke")
                        (eu-call-memory slots block x)
                        (when (= (eu-callee x) "@realloc") (eu-resize-edge slots block b id x)))
                       (else (progn0)))))
              ((= op "do") (eu-call-memory slots block (at s 1)))
              ((= op "write") (eu-access slots block (at s 4) (eu-stride records (eu-ty (at s 2)))))
              ((and (= op "return") (= (eu-ty (at f 2)) "ptr"))
               (let ((a (eu-address slots (at s 1))))
                 (when (found a)
                   (require (or (= (tag (at a 0)) "heap") (= (tag (at a 0)) "managed"))
                            "unit: returning stack address")
                   (eu-event a block "use"))))
              (else (progn0))) 0))
        (each (at graph block) (lambda ((edge node)) unit
          (each edge (lambda ((arg0 node)) unit
            (eu-transfer slots block (at arg0 0) (at arg0 1)))))) 0))
    (each owners (lambda ((owner node)) unit (eu-lifetime graph owner)))
    (fold (i 0 (size slots)) (k 0)
      (let ((a (at slots i)))
        (when (and (found a) (= (pos a) i) (= (get (at a 0) 2) "merged"))
          (eu-lifetime graph (at a 0))) 0))
    slots))

; Guards use the actual accessed address. Do not assert inbounds/nuw
; on derived addresses before the guard: an out-of-range GEP would
; otherwise produce poison and LLVM could discard the check.
(defun eu-runtime () str
  "
declare void @llvm.ubsantrap(i8 immarg)
define private void @__lispect_span(ptr %base, ptr %address, i64 %count, i64 %stride, i64 %bytes) alwaysinline nounwind {
entry:
  %b = ptrtoint ptr %base to i64
  %p = ptrtoint ptr %address to i64
  %offset = sub i64 %p, %b
  %n = zext i64 %count to i128
  %s = zext i64 %stride to i128
  %total = mul i128 %n, %s
  %fits = icmp ule i128 %total, 18446744073709551615
  %size = trunc i128 %total to i64
  %nonnull = icmp ne ptr %base, null
  %ordered = icmp uge i64 %p, %b
  %inside = icmp ule i64 %offset, %size
  %remaining = sub i64 %size, %offset
  %short = icmp ule i64 %bytes, %remaining
  %a = and i1 %fits, %nonnull
  %c = and i1 %ordered, %inside
  %d = and i1 %a, %c
  %valid = and i1 %d, %short
  %empty = icmp eq i64 %bytes, 0
  %ok = or i1 %valid, %empty
  br i1 %ok, label %done, label %fail
fail:
  call void @llvm.ubsantrap(i8 18)
  unreachable
done:
  ret void
}
")
; Check LLVM's disjoint contract before applying the tag. This checks
; exactly the bits being set, even for an unaligned interior pointer.
(defun eu-tag-check () str
  "
define private void @__lispect_tag(i64 %address, i64 %bits) alwaysinline nounwind {
entry:
  %overlap = and i64 %address, %bits
  %ok = icmp eq i64 %overlap, 0
  br i1 %ok, label %done, label %fail
fail:
  call void @llvm.ubsantrap(i8 18)
  unreachable
done:
  ret void
}
")
; free(NULL) is a no-op. Only nonnull deallocation requires a live
; heap base. Reuse the span check with a zero width for null.
(defun eu-nullable-drop () str
  "
define private void @__lispect_drop(ptr %base, ptr %address, i64 %heap) alwaysinline nounwind {
entry:
  %nonnull = icmp ne ptr %address, null
  %width = zext i1 %nonnull to i64
  call void @__lispect_span(ptr %base, ptr %address, i64 %heap, i64 1, i64 %width)
  ret void
}
")
(defun eu-size-arg ((f node) (x node) (i i64)) str
  (let ((a (at x i)))
    (if (= (head a) "i64") (eu-value f "i64" (at a 2)) "")))
(defun eu-dimensions ((f node) (owner node)) node
  (let* ((n (get owner 0)) (x (at owner 2)) (fn (eu-callee x))
         (count (cond ((= (tag x) "merged") (cat "%lp.count." (get owner 4)))
                      ((>= (integer n) 0) n)
                      ((= (head x) "stack")
                       (if (and (= (size x) 5) (= (get x 3) "i64"))
                         (eu-value f "i64" (at x 4)) ""))
                      ((= fn "@xpalloc") (cat "%lp.capacity." (get owner 3)))
                      ((eu-resize fn) (eu-size-arg f x 7))
                      (else (eu-size-arg f x 6))))
         (stride (cond ((= (tag x) "merged") (cat "%lp.stride." (get owner 4)))
                       ((>= (integer n) 0) "1")
                       ((= (head x) "stack") (get owner 3))
                       ((= fn "@xpalloc") (eu-size-arg f x 10))
                       ((= fn "@xnrealloc") (eu-size-arg f x 8))
                       ((eu-array-alloc fn) (eu-size-arg f x 7))
                       (else "1"))))
    (if (or (= count "") (= stride "") (= stride "-1")) (missing) (one count (node stride)))))
(defun eu-extent ((f node) (owner node)) str
  (let ((dims (eu-dimensions f owner)))
    (if (found dims) (cat3 (tag dims) ", i64 " (get dims 0)) "")))
(defun eu-span ((f node) (slots node) (p node) (width str) (guards node)) unit
  (let ((a (eu-address slots p)))
    (when (and (found a) (/= width "") (/= width "0"))
      (let* ((owner (at a 0)) (release (or (= width "free") (= width "drop")))
             (size (if release (cat (eu-heap-flag a) ", i64 1") (eu-extent f owner))))
        (when (and (/= size "")
                   (or (= (get a 1) "?")
                       (and (not release)
                            (or (< (pos (at owner 0)) 0) (not (dialect-digits? width))
                                (begins width "-") (> (bytes width) 16)))))
          (if (= width "drop")
            (progn
              (set-tag! guards "drop")
              (put guards (cat4 "  call void @__lispect_drop(ptr " (eu-base f a) ", ptr "
                           (cat4 (eu-value f "ptr" p) ", i64 " (eu-heap-flag a) ")"))))
            (put guards (cat4 "  call void @__lispect_span(ptr " (eu-base f a) ", ptr "
                       (cat4 (eu-value f "ptr" p) ", i64 " size
                             (cat3 ", i64 " (if release "1" width) ")"))))))))))
(defun eu-guards ((records node) (f node) (slots node) (s node)) node
  (let* ((guards (node "")) (op (head s))
         (x (if (= op "bind") (at s 2) (if (= op "do") (at s 1) (missing))))
         (fn (eu-callee x)))
    (cond ((= op "write")
           (let ((w (eu-stride records (eu-ty (at s 2)))))
             (when (> w 0) (eu-span f slots (at s 4) (decimal w) guards))))
          ((= (head x) "read")
           (let ((w (eu-stride records (eu-ty (at (eu-slot f (at s 1)) 0)))))
             (when (> w 0) (eu-span f slots (at x 2) (decimal w) guards))))
          ((> (eu-byte-count fn) 0)
           (let ((width (eu-size-arg f x (eu-byte-count fn))))
             (eu-span f slots (at (at x 6) 2) width guards)
             (when (eu-two-ranges fn)
               (eu-span f slots (at (at x 7) 2) width guards))))
          ((or (eu-free-call fn) (eu-resize fn))
           (let ((arg0 (at x 6)))
             (eu-span f slots (at arg0 2)
               (if (repl-contains (eu-text (at arg0 1)) "nonnull ") "free" "drop") guards))
           (when (= fn "@xpalloc") (eu-span f slots (at (at x 7) 2) "8" guards)))
          (else (progn0)))
    guards))
; Each site retains its physical line number before annotations and guards.
; Do not concatenate an entire function and split it back into lines or
; rescan preceding instructions for each guarded access.
(defun eu-emit-lines ((out node) (text str)) unit
  (let ((start (fold (i 0 (bytes text)) (lo 0)
                 (if (= (byte-at text i) 10)
                   (progn (put out (slice text lo i)) (+ i 1)) lo))))
    (put out (if (= start 0) text (slice text start (bytes text))))))

; Keep host metadata indexed by original physical line, including
; multiline landing pads and switches. Prefix calls after reattachment.
(defun eu-instrument ((records node) (f node) (slots node) (sites node) (lines node) (runtime node)) unit
  (each sites (lambda ((site node)) unit
    (let* ((s (at site 0)) (x (if (= (head s) "bind") (at s 2) (missing)))
           (binary (= (head x) "binary"))
           (flags (if binary 2 1))
           (plain (and (or binary (= (head x) "offset")) (/= (eu-text (at x flags)) "")
                       (found (at slots (pos (at s 1))))))
           (a (if (or (= (head s) "phi") (= (head x) "choose"))
                (at slots (pos (at s 1))) (missing)))
           (shadow (and (found a) (= (tag a) (get s 1)) (= (get (at a 0) 2) "merged")))
           (capacity (= (eu-callee x) "@xpalloc"))
           (guards (eu-guards records f slots s)))
      (when (or capacity plain shadow (> (size guards) 0))
        (let* ((text (get lines (pos site)))
               ; Snapshot the updated count before the caller can reuse
               ; or overwrite its slot. The width is the final argument.
               (old (if capacity
                      (cat4 text "\n  %lp.capacity." (get s 1)
                        (cat3 " = load i64, ptr " (eu-value f "ptr" (at (at x 7) 2)) ", align 1"))
                      text)))
          (cond
            (shadow (set-at! lines (pos site) (node (cat3 old "\n" (get (at a 0) 3)))))
            ((and plain binary (= (get x 1) "or"))
             (require (= (eu-text (at x 2)) "disjoint ") "unit: invalid pointer tag flags")
             (set-tag! runtime "tag")
             (set-at! lines (pos site)
               (node (cat4 "  call void @__lispect_tag(i64 " (eu-value f "i64" (at x 3))
                       ", i64 " (cat3 (eu-value f "i64" (at x 4)) ")\n" old)))))
            (plain
             (let ((prefix (cat3 "  " (eu-text (at (eu-slot f (at s 1)) 1))
                                 (if binary (cat3 " = " (get x 1) " ") " = getelementptr "))))
              (require (begins old prefix) "unit: address annotation mismatch")
              (set-at! lines (pos site)
                (node (cat prefix (slice old (+ (bytes prefix) (bytes (eu-text (at x flags)))) (bytes old)))))))
            ((= (size guards) 0) (set-at! lines (pos site) (node old)))
            (else (unless (found runtime) (set-tag! runtime "yes"))
                   (when (= (tag guards) "drop") (put runtime "drop"))
                   (set-at! lines (pos site) (node (cat3 (join guards "\n") "\n" old)))))))))))

(defun eu-compile ((records node) (f node) (runtime node)) unit
  (require (and (= (head f) "native") (> (size f) 5)) "unit: expected native function")
  (let ((incoming (node "")) (ends (node "")) (sites (node "")) (out (node "")) (next (iv-num (eu-num (at f 3)))))
    (require (and (>= (pos next) 0) (<= (pos next) (size (at f 4)))) "unit: argument count")
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)) (row (node "")))
        (require (and (= (head b) "block") (> (size b) 3)) "unit: malformed block")
        (each (at b 2) (lambda ((p node)) unit (push! row (node ""))))
        (push! incoming row) 0))
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)))
        (put ends (eu-term f incoming (eu-text (at b 1)) (at b (- (size b) 1)))) 0))
    (fold (i 5 (size f)) (k 0)
      (let* ((b (at f i)) (row (at incoming (- i 5))))
        (eu-emit-lines out (cat (eu-text (at b 1)) ":"))
        (fold (j 0 (size row)) (z 0)
          (let ((slot (eu-define f next (at (at b 2) j))) (values (at row j)))
            (require (> (size values) 0) "unit: block parameter without incoming values")
            (push! sites (one (decimal (size out)) (two "(" (node "phi") (at (at b 2) j))))
            (eu-emit-lines out (cat4 "  " (eu-text (at slot 1)) " = phi "
                           (cat3 (eu-type (eu-ty (at slot 0))) " " (join values ", ")))) 0))
        (fold (j 3 (- (size b) 1)) (z 0)
          (push! sites (one (decimal (size out)) (at b j)))
          (eu-emit-lines out (cat "  " (eu-statement f next (at b j)))) 0)
        (let ((term (at b (- (size b) 1))))
          (when (= (head term) "try")
            (let* ((call (at term 1)) (rhs (at call (- (size call) 1)))
                   (lhs (if (= (head call) "bind")
                            (eu-define f next (at call 1)) (missing)))
                   (ty (if (found lhs) (eu-ty (at lhs 0)) "void"))
                   (text (eu-call f ty rhs)))
              (push! sites (one (decimal (size out)) call))
              (require (begins text "call ") "unit: invalid exceptional call")
              (eu-emit-lines out (cat4 "  " (if (found lhs) (cat (eu-text (at lhs 1)) " = ") "")
                         "invoke " (slice text 5 (bytes text))))))
          (eu-emit-lines out (if (= (head term) "try") (get ends (- i 5)) (cat "  " (get ends (- i 5))))) 0)))
    (require (= (pos next) (size (at f 4))) "unit: undefined register")
    ; Attach host annotations after all edges have been rebuilt. The
    ; ABI envelope contains declarations, globals and metadata only.
    (let ((notes (at f 1)))
      (fold (i 1 (size notes)) (k -1)
        (let* ((note (at notes i)) (line0 (integer (head note))))
          (require (and (> line0 k) (< line0 (size out))) "unit: metadata outside function")
          (set-at! out line0 (node (cat (get out line0) (eu-text (at note 1)))))
          line0))
      (eu-instrument records f (eu-memory records f) sites out runtime)
      (print (join out "\n")))))

; Match the pinned Emacs 31 closure layout at the typed block level.
; Do not splice through the byte-code, module, or ordinary lambda paths.
(defun eu-field-read ((b node) (offset str) (slot str)) bool
  (let ((addr (at (at b 3) 2)) (load (at (at b 4) 2)))
    (and (= (head addr) "offset") (= (size addr) 6) (= (get addr 4) "18")
         (= (eu-text (at addr 2)) "i8") (= (eu-text (at (at addr 5) 1)) offset)
         (= (head load) "read") (= (get load 2) (get (at b 3) 1))
         (= (get (at b 4) 1) slot))))
(defun eu-closure-edge ((f node) (patch node)) unit
  (require (and (= (size f) 62) (= (size (at f 4)) 174) (= (get f 3) "3"))
           "unit: incompatible Emacs closure frame")
  (let* ((slots (at f 4)) (block (at f 14)) (test (at (at f 10) 7)))
    (require (and (= (size block) 6) (= (head test) "case")
                  (= (eu-text (at (at test 4) 0)) "4611686018947481600")
                  (= (iv-text (at (at test 4) 1)) "(6)")
                  (= (iv-text (at (at f 11) 8)) "(branch 25 (7) (8))")
                  (= (get (at (at f 13) 8) 1) "32")
                  (= (head (at (at (at f 13) 8) 2)) "9")
                  (= (eu-text (at (at slots 1) 1)) "%nargs")
                  (= (eu-text (at (at slots 2) 1)) "%arg_vector")
                  (= (eu-text (at block 1)) "cond.true")
                  (eu-field-read (at f 11) "8" "22")
                  (eu-field-read (at f 13) "16" "29")
                  (eu-field-read block "24" "34")
                  (= (iv-text (at block 5)) "(jump (14 34 22))")
                  (= (size patch) 3) (= (head (at patch 0)) "slots"))
             "unit: incompatible Emacs closure dispatch edge")
    (set-at! block 5 (at (read-all "(jump (57))") 0))
    (fold (i 1 (size (at patch 0))) (k 0) (push! slots (at (at patch 0) i)) 0)
    (push! f (at patch 1)) (push! f (at patch 2))))

(defun eu-report-layouts ((records node)) unit
  (each records (lambda ((decl node)) unit
    (let ((layout (eu-layout records (tag decl) 0)) (row (node "")))
      (when (found layout)
        (put row (tag decl)) (put row (tag layout)) (put row (get layout 0))
        (fold (i 1 (size layout)) (k 0) (put row (get (at layout i) 0)) 0)
        (print (join row " ")))))))

(defun eu-module ((forms node) (records node)) unit
  (let ((runtime (node "")) (patched (node "")))
    (when (> (argc) 1)
      (require (= (argc) 2) "unit: expected source and optional closure dispatch")
      (each forms (lambda ((f node)) unit
        (when (and (= (head f) "native") (= (eu-text (at (at f 1) 0)) "@funcall_lambda"))
          (require (not (found patched)) "unit: duplicate closure entry")
          (eu-closure-edge f (read-all (read-file (arg 1))))
          (set-tag! patched "yes"))))
      (require (found patched) "unit: missing closure entry"))
    (fold (i 0 (size forms)) (k 0)
      (let ((f (at forms i)))
        (if (= (head f) "linkage")
          (progn
            (arity f 1)
            ; ThinLTO summaries must remain at the end of the module.
            (let ((text (eu-text (at f 1))))
              (if (and (found runtime) (= i (- (size forms) 1)))
                (progn
                  (require (begins text "}") "unit: missing function trailer")
                  (write "}") (write (eu-runtime))
                  (when (= (tag runtime) "tag") (write (eu-tag-check)))
                  (when (> (size runtime) 0) (write (eu-nullable-drop)))
                  (write (slice text 1 (bytes text))))
                (write text))))
          (eu-compile records f runtime)) 0))
    (when (found patched) (print "\ndeclare { ptr, i64 } @lp_try_closure(i64, i64, i64, i64, ptr)"))))

(defun eu-input ((source str) (layouts bool)) unit
  (let* ((forms (read-all source))
         (records (if (and (> (size forms) 0) (= (head (at forms 0)) "linkage"))
                      (eu-records (eu-text (at (at forms 0) 1))) (node ""))))
    (if layouts (eu-report-layouts records) (eu-module forms records))))

; Re-read the exact serialized source before returning the checked module.
; Length framing preserves multiline metadata and quoted foreign names.
(defun eu-import ((s str) (checked bool)) unit
  (let* ((rows (node "")) (program (li-module s rows)) (effects (join rows "\n")))
    (when checked (print (decimal (bytes program))) (print (decimal (bytes effects))))
    (write program)
    (when checked (write effects) (eu-input program false))))

(defun eu-merge-stream ((s str) (host-size str) (mark-size str)) str
  (let ((n (integer (li-natural host-size))) (m (integer (li-natural mark-size))))
    (require (and (> n 0) (> m 0) (< n (bytes s)) (< m (- (bytes s) n))) "heap: invalid input sizes")
    (li-merge (slice s 0 n) (slice s n (+ n m)) (slice s (+ n m) (bytes s)))))

(cond
  ((and (= (argc) 3) (= (arg 0) "--merge-heap-stream"))
   (write (eu-merge-stream (read-file "-") (arg 1) (arg 2))))
  ((and (= (argc) 4) (= (arg 0) "--merge-heap"))
   (write (li-merge (read-file (arg 1)) (read-file (arg 2)) (read-file (arg 3)))))
  ((and (= (argc) 1) (or (= (arg 0) "--import") (= (arg 0) "--import-checked")))
   (eu-import (read-file "-") (= (arg 0) "--import-checked")))
  (else (eu-input (read-file (arg 0)) (and (= (argc) 2) (= (arg 1) "--layouts")))))
