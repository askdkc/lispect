; Shared native-module v1 checker and LLVM lowering. Values are typed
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
(defun ir-bits ((ty str)) i64
  (if (and (begins ty "i") (> (bytes ty) 1) (integer? (slice ty 1 (bytes ty))))
    (integer (slice ty 1 (bytes ty))) 0))
(defun ir-compare-types ((result-ty str) (x node)) unit
  (let* ((op (get x 1)) (ty (eu-ty (at x 3))) (vector (begins ty "<"))
         (pred (eu-text (at x 2)))
         (key (if (begins pred "samesign ") (slice pred 9 (bytes pred)) pred)))
    (require (= result-ty (if vector (li-vector ty "i1") "i1")) "unit: comparison must produce a bit")
    (if (= op "icmp")
      (require (and (or vector (= ty "ptr") (> (ir-bits ty) 0))
                    (or (= key "eq") (= key "ne") (= key "slt") (= key "sle")
                        (= key "sgt") (= key "sge") (= key "ult") (= key "ule")
                        (= key "ugt") (= key "uge"))) "unit: invalid integer comparison")
      (require (and (= op "fcmp") (or vector (= ty "float") (= ty "double"))
                    (or (= pred "false") (= pred "true") (= pred "ord") (= pred "uno")
                        (= pred "oeq") (= pred "one") (= pred "olt") (= pred "ole")
                        (= pred "ogt") (= pred "oge") (= pred "ueq") (= pred "une")
                        (= pred "ult") (= pred "ule") (= pred "ugt") (= pred "uge")))
               "unit: invalid floating comparison"))))
(defun ir-cast-types ((ty str) (x node)) unit
  (let ((op (get x 1)) (src (eu-ty (at x 3))))
    (require (li-cast op) "unit: unknown conversion")
    (unless (or (begins src "<") (begins ty "<"))
      (cond
        ((= op "trunc") (require (and (> (ir-bits ty) 0) (< (ir-bits ty) (ir-bits src))) "unit: invalid truncation"))
        ((or (= op "sext") (= op "zext"))
         (require (and (> (ir-bits src) 0) (< (ir-bits src) (ir-bits ty))) "unit: invalid extension"))
        ((= op "inttoptr") (require (and (> (ir-bits src) 0) (= ty "ptr")) "unit: invalid inttoptr"))
        ((= op "ptrtoint") (require (and (= src "ptr") (> (ir-bits ty) 0)) "unit: invalid ptrtoint"))
        (else (progn0))))))
(defun eu-type ((t str)) str
  (require (or (= t "ptr") (> (ir-bits t) 0)
               (= t "double") (= t "float") (begins t "[") (begins t "%")
               (begins t "{") (begins t "<")) "unit: unknown scalar type")
  t)
; Track uses while typechecking each operand. A private slot table keeps
; the serialized ABI and the SSA trees unchanged across repeated checks.
; A position is (block number, statement index). Edge values are used in
; the predecessor after its last instruction, including on back edges.
(defun ir-slots ((fn node) (cursor node)) node
  (let ((slots (node "(")))
    (each (at fn 4) (lambda ((slot node)) unit
      (require (and (group? slot) (= (size slot) 2)) "unit: invalid slot")
      (push! slots (add (add (two "flow" (at slot 0) (at slot 1)) cursor) (node "")))))
    slots))
(defun ir-position ((cursor node) (block i64) (index i64)) unit
  (set-at! cursor 0 (one (decimal (- block 5)) (iv-num index))))
; If a use is reachable from entry with its defining block removed, the
; definition does not dominate it. Search only for cross-block uses and
; cache one search per defining block (definitions are in block order).
(defun ir-bypass ((graph node) (skip i64)) node
  (let ((seen (node "")) (queue (one "" (node "0"))) (i (node "0")))
    (each graph (lambda ((b node)) unit (put seen "")))
    (set-tag! (at seen 0) "yes")
    (while (< (pos i) (size queue))
      (each (at graph (pos (at queue (pos i)))) (lambda ((edge node)) unit
        (let ((mark (at seen (pos edge))))
          (unless (or (= (pos edge) skip) (found mark))
            (set-tag! mark "yes") (put queue (tag edge))))))
      (move i (+ 1 (pos i))))
    seen))
(defun ir-dominance ((f node) (graph node)) unit
  (let ((cache (one "-1" (node ""))))
    (fold (i (pos (at f 3)) (size (at f 4))) (k 0)
      (let ((slot (at (at f 4) i)))
        (when (= (tag slot) "flow")
          (let ((def (at slot 3)))
            (fold (j 4 (size slot)) (n 0)
              (let ((use (at slot j)))
                (cond ((= (pos def) (pos use))
                       (require (< (pos (at def 0)) (pos (at use 0))) "unit: use before SSA definition"))
                      ((/= (pos def) 0)
                       (unless (= (pos cache) (pos def))
                         (move cache (pos def))
                         (set-at! cache 0 (ir-bypass graph (pos def))))
                       (require (not (found (at (at cache 0) (pos use))))
                                "unit: SSA definition does not dominate use"))
                      (else (progn0))) 0))
            (progn0))) 0))
    (progn0)))
(defun eu-slot ((f node) (id node)) node
  (let ((i (eu-num id)) (slots (at f 4)))
    (require (and (>= i 0) (< i (size slots))) "unit: unknown slot")
    (at slots i)))
(defun eu-value ((f node) (t str) (v node)) str
  (eu-type t)
  (cond
    ((= (tag v) "\"") (eu-text v))
    ((= (head v) "global-at")
     (arity v 2)
     (require (and (= t "ptr") (begins (eu-text (at v 1)) "@")
                   (<= (bytes (get v 2)) 16) (>= (eu-num (at v 2)) 0)) "unit: invalid static address")
     (eu-fixed-pointer v))
    (else
      (let ((slot (eu-slot f v)))
        (require (= t (eu-ty (at slot 0))) "unit: operand type mismatch")
        (when (and (= (tag slot) "flow") (found (at slot 2))) (push! slot (at (at slot 2) 0)))
        (eu-text (at slot 1))))))
(defun eu-typed ((f node) (t str) (v node)) str
  (cat3 t " " (eu-value f t v)))
(defun eu-memory-align ((x node) (index i64)) str
  (cat (if (= (eu-text (at x 1)) "atomic ") " monotonic" "") (eu-align (at x index))))
(defun eu-align ((x node)) str
  (let ((n (eu-num x)))
    (require (and (> n 0) (= (logand n (- n 1)) 0)) "unit: invalid alignment")
    (cat ", align " (tag x))))
(defun eu-hex-octet ((b i64)) bool
  (or (and (>= b 48) (<= b 57)) (and (>= b 65) (<= b 70)) (and (>= b 97) (<= b 102))))
(defun eu-init-scalar ((value node) (ty str)) str
  (if (/= (head value) "octets") (eu-text value)
    (progn
      (arity value 1)
      (let* ((text (eu-text (at value 1))) (next (iv-num 0))
             (length (fold (i 0 (bytes text)) (n 0)
               (if (< i (pos next)) n
                 (let ((b (byte-at text i)))
                   (require (and (>= b 32) (<= b 126) (/= b 34)) "unit: invalid byte literal")
                   (when (= b 92)
                     (if (= (peek text (+ i 1)) 92)
                       (move next (+ i 2))
                       (progn
                         (require (and (eu-hex-octet (peek text (+ i 1))) (eu-hex-octet (peek text (+ i 2))))
                                  "unit: invalid byte escape")
                         (move next (+ i 3)))))
                   (+ n 1))))))
        (require (= ty (cat3 "[" (decimal length) " x i8]")) "unit: global byte length mismatch")
        (cat3 "c\"" text "\"")))))
(defun eu-init-types ((records node) (ty str) (op str) (count i64)) node
  (if (= op "array")
    (progn
      (require (and (begins ty "[") (= (li-end ty) 93)) "unit: array initializer type")
      (let ((parts (li-split (li-inner ty) 32)))
        (require (and (= (size parts) 3) (= (get parts 1) "x") (= (get parts 0) (decimal count)))
                 "unit: array initializer length")
        (one "array" (at parts 2))))
    (let* ((decl (lookup records ty))
           (fields (if (found decl) (at decl 0) (li-record-fields ty))))
      (require (= (tag fields) (if (= op "packed-fields") "packed" "natural"))
               "unit: initializer packing mismatch")
      (require (= count (size fields)) "unit: initializer field count")
      fields)))
(defun eu-init-pointer ((symbols node) (value node) (ty str)) str
  (require (= ty "ptr") "unit: pointer initializer type")
  (let* ((op (head value)) (name (eu-text (at value 1))))
    (if (= op "pointer-bits")
      (progn (arity value 1)
             (require (integer? name) "unit: invalid pointer bits")
             (cat3 "inttoptr (i64 " name " to ptr)"))
      (let ((decl (named-lookup symbols name)))
        (require (found decl) (cat "unit: unknown initializer target " name))
        (cond
          ((= op "address") (arity value 1) name)
          ((= op "address-high")
           (arity value 1)
           (require (= (get decl 1) "constant") "unit: expected constant for tagged address")
           (cat3 "inttoptr (i64 add (i64 ptrtoint (ptr " name " to i64), i64 -9223372036854775808) to ptr)"))
          ((= op "relocate")
           (arity value 3)
           (let ((n (eu-num (at value 2))) (mode (get value 3)) (limit (pos (at decl 0))))
             (require (and (or (= (get decl 1) "mutable") (= (get decl 1) "constant"))
                           (or (= mode "plain") (= mode "inbounds-nuw") (= mode "pointer"))
                           (>= n 0) (<= n 1152921504606846975)
                           (or (< limit 0) (<= (if (= mode "pointer") (* n 8) n) limit)))
                      "unit: invalid global relocation")
             (cat4 (cond ((= mode "pointer") "getelementptr inbounds ")
                         ((= mode "plain") "getelementptr ") (else "getelementptr inbounds nuw "))
                   (if (= mode "pointer") "(ptr, ptr " "(i8, ptr ") name (cat3 ", i64 " (decimal n) ")"))))
          (else
           (arity value 2)
           (let ((target (at decl 0)) (label (eu-text (at value 2))))
             (require (and (> (size target) 0) (begins label "%")) "unit: expected defined block target")
             (when (= (size target) 1)
               (let* ((f (at target 0)) (index (name-table (size f))))
                 (fold (i 5 (size f)) (k 0)
                   (name-insert index (node (cat "%" (eu-text (at (at f i) 1))))) 0)
                 (push! target index)))
             (require (found (named-lookup (at target 1) label)) "unit: unknown block address")
             (cat4 "blockaddress(" name ", " (cat label ")")))))))))
(defun eu-initializer ((symbols node) (records node) (value node) (ty str) (depth i64)) str
  (require (<= depth 64) "unit: initializer nesting")
  (let ((op (head value)))
    (if (or (= op "array") (= op "fields") (= op "packed-fields"))
      (let* ((fields (eu-init-types records ty op (- (size value) 1))) (items (node "")))
        (fold (i 1 (size value)) (k 0)
          (let* ((pair (at value i)) (field (get fields (if (= op "array") 0 (- i 1)))))
            (require (and (group? pair) (= (size pair) 2) (= (eu-ty (at pair 0)) field))
                     "unit: initializer field type")
            (put items (cat3 field " " (eu-initializer symbols records (at pair 1) field (+ depth 1)))) 0))
        (cond ((= op "array") (cat3 "[" (join items ", ") "]"))
              ((= op "packed-fields") (cat3 "<{ " (join items ", ") " }>"))
              (else (cat3 "{ " (join items ", ") " }"))))
      (cond
        ((= op "address-bits")
         (arity value 1)
         (require (= ty "i64") "unit: pointer bits initializer type")
         (let* ((name (eu-text (at value 1))) (decl (named-lookup symbols name)))
           (require (found decl) (cat "unit: unknown initializer target " name))
           (cat3 "ptrtoint (ptr " name " to i64)")))
        ((or (= op "address") (= op "address-high") (= op "block-address") (= op "pointer-bits") (= op "relocate"))
         (eu-init-pointer symbols value ty))
        (else (eu-init-scalar value ty))))))
(defun eu-array-count ((ty str) (elem str)) i64
  (require (and (begins ty "[") (= (li-end ty) 93)) "unit: expected array provider")
  (let ((parts (li-split (li-inner ty) 32)))
    (require (and (= (size parts) 3) (= (get parts 1) "x") (= (get parts 2) elem)
                  (<= (bytes (get parts 0)) 9)) "unit: incompatible array provider")
    (integer (li-natural (get parts 0)))))
; Clang can emit an initialized byte array as a packed sequence of runs,
; including zero-filled tails. All runs must have the declared element type.
(defun eu-complete-array ((decl node) (provider node)) unit
  (arity provider 2)
  (let* ((ty (eu-text (at decl 3))) (other (eu-text (at provider 2)))
         (elem (li-vector ty "")))
    (require (and (= (get provider 1) (get decl 2)) (= (eu-array-count ty elem) 0)
                  (or (= elem "i8") (= elem "ptr")) (= (eu-text (at decl 5)) "")
                  (begins (eu-text (at decl 4)) "external")) "unit: invalid array declaration")
    (let ((n (if (begins other "<{ ")
               (let ((fields (li-record-fields other)))
                 (fold (i 0 (size fields)) (count 0)
                   (require (<= count 1000000000) "unit: oversized array provider")
                   (+ count (eu-array-count (get fields i) elem))))
               (eu-array-count other elem))))
      (require (and (> n 0) (<= n 999999999)) "unit: invalid array capacity")
      (set-at! decl 3 (one "\"" (node (cat4 "[" (decimal n) " x " (cat elem "]"))))))))
(defun eu-register-global ((symbols node) (records node) (decl node)) unit
  (require (>= (size decl) 6) "unit: incomplete global")
  (let ((last (at decl (- (size decl) 1))))
    (when (= (head last) "provided-array") (eu-complete-array decl last)))
  (let* ((name (eu-text (at decl 1))) (kind (get decl 2)) (ty (eu-type (eu-ty (at decl 3)))))
    (require (and (begins name "@") (> (bytes name) 1) (not (found (named-lookup symbols name))))
             "unit: invalid or duplicate global")
    (require (or (= kind "constant") (= kind "mutable")) "unit: invalid global mutability")
    (let ((width (eu-stride records ty)))
      ; An incomplete extern array is spelled [0 x T] in the importing module.
      (name-insert symbols (two name (iv-num (if (and (= width 0) (= (tag (at decl 5)) "\"")
                                                     (= (eu-text (at decl 5)) "")) -1 width)) (node kind))))))
(defun eu-global ((symbols node) (records node) (decl node)) node
  (require (>= (size decl) 6) "unit: incomplete global")
  (let* ((name (eu-text (at decl 1))) (kind (get decl 2)) (ty (eu-type (eu-ty (at decl 3))))
         (attrs (eu-text (at decl 4))) (init (eu-initializer symbols records (at decl 5) ty 0)) (parts (node "")))
    (require (= (= init "") (or (begins attrs "external ") (= attrs "external") (= attrs "extern_weak")))
             "unit: missing or unexpected global initializer")
    (put parts name) (put parts "=")
    (unless (= attrs "") (put parts attrs))
    (put parts (if (= kind "constant") "constant" "global"))
    (put parts ty) (unless (= init "") (put parts init))
    (let ((fields (one "" (node (join parts " ")))))
      (fold (i 6 (size decl)) (k 0)
        (unless (and (= (+ i 1) (size decl)) (= (head (at decl i)) "provided-array"))
          (put fields (eu-text (at decl i)))) 0)
      (two "(" (node "linkage") (one "\"" (node (cat (join fields ", ") "\n")))))))
; Clang can keep a typed constant GEP for a global record. Resolve
; its nonnegative field indices using the same layout as SSA offsets.
; Preserve the original spelling for the independent IR comparison.
(defun eu-record-constant ((v node)) bool
  (and (= (tag v) "\"") (or (begins (eu-text v) "getelementptr inbounds nuw (%")
                           (begins (eu-text v) "getelementptr inbounds ([")
                           (begins (eu-text v) "getelementptr inbounds nuw ([")
                           (begins (eu-text v) "getelementptr inbounds inrange("))))
(defun eu-record-pointer ((symbols node) (records node) (v node)) node
  (eu-record-pointer-at symbols records v 0))
(defun eu-record-pointer-at ((symbols node) (records node) (v node) (depth i64)) node
  (require (< depth 16) "unit: nested constant address")
  (let* ((parts (li-split (eu-text v) 32)) (args (li-split (li-inner (get parts (- (size parts) 1))) 44))
         (shape (get args 0)) (base (sx-string (slice (get args 1) 4 (bytes (get args 1)))))
         (nested (if (eu-record-constant base) (eu-record-pointer-at symbols records base (+ depth 1)) (missing)))
         (name (if (found nested) (eu-text (at nested 1)) (eu-text base)))
         (start (if (found nested) (eu-num (at nested 2)) 0))
         (decl (named-lookup symbols name))
         (x (add (add (add (two "(" (node "offset") (sx-string "")) (sx-string shape)) (node "ptr")) (sx-string name))))
    (require (and (>= (size args) 4) (or (begins shape "%") (begins shape "[") (eu-inline-record shape))
                  (begins (get args 1) "ptr ") (begins name "@") (found decl) (eu-static-kind (get decl 1))
                  (>= start 0) (> (eu-stride records shape) 0)
                  (<= (eu-stride records shape) (- (pos (at decl 0)) start)))
             "unit: invalid constant record address")
    (fold (i 2 (size args)) (k 0)
      (let ((pair (li-split (get args i) 32)))
        (require (and (= (size pair) 2) (or (= (get pair 0) "i32") (= (get pair 0) "i64"))
                      (or (> i 2) (= (get pair 1) "0"))) "unit: invalid record index")
        (push! x (two "(" (at pair 0) (sx-string (li-natural (get pair 1)))))) 0)
    (let ((off (get (eu-offset records (two "" (missing) (node "0")) x) 1)))
      (require (and (integer? off) (>= (integer off) 0) (<= (integer off) (eu-stride records shape)))
               "unit: invalid record offset")
      (add (two "(" (node "global-at") (sx-string name)) (iv-num (+ start (integer off)))))))
(defun eu-global-address ((symbols node) (records node) (f node) (v node) (ty str) (store bool)) str
  (if (eu-record-constant v)
    (progn
      (eu-global-simple symbols records f (eu-record-pointer symbols records v) ty store)
      (eu-typed f "ptr" v))
    (eu-global-simple symbols records f v ty store)))
(defun eu-global-simple ((symbols node) (records node) (f node) (v node) (ty str) (store bool)) str
  (if (and (/= (head v) "global-at") (or (/= (tag v) "\"") (not (begins (eu-text v) "@"))))
    (eu-typed f "ptr" v)
    (let* ((indexed (= (head v) "global-at"))
           (name (if indexed (eu-text (at v 1)) (eu-text v)))
           (offset (if indexed (eu-num (at v 2)) 0))
           (decl (if (> (size symbols) 0) (named-lookup symbols name) (missing))))
      (when indexed
        (arity v 2)
        (require (and (found decl) (>= offset 0)) "unit: invalid static address"))
      (when (found decl)
        (let ((kind (get decl 1)))
          (require (or (= kind "mutable") (= kind "constant")) "unit: memory access to function")
          (when (and store (= kind "constant")) (error (cat "unit: write to constant " name)))
          (let ((limit (pos (at decl 0))) (width (eu-access-width records ty)))
            (when (and (>= limit 0) (>= width 0) (or (> width limit) (> offset (- limit width))))
              (error (cat "unit: access outside global " name))))))
      (if indexed
        (cat4 "ptr getelementptr inbounds nuw (i8, ptr " name ", i64 " (cat (decimal offset) ")"))
        (cat "ptr " name)))))
(defun eu-set-convention ((sig node) (prefix str)) unit
  (let ((words (li-split prefix 32)))
    (when (found (lookup words "fastcc")) (put (at sig 1) "fastcc"))
    (when (found (lookup words "swiftcc")) (put (at sig 1) "swiftcc"))
    (require (<= (size (at sig 1)) 1) "unit: conflicting calling conventions")))
(defun eu-extern ((table node) (decl node)) node
  (require (>= (size decl) 5) "unit: incomplete external declaration")
  (let* ((fn (eu-text (at decl 1))) (ty (eu-ty (at decl 2)))
         (prefix (eu-text (at decl 3))) (suffix (eu-text (at decl 4)))
         (args (node "")) (sig (two fn (node ty) (node "fixed"))))
    (require (and (begins fn "@") (> (bytes fn) 1) (not (found (named-lookup table fn))))
             "unit: invalid or duplicate external name")
    (unless (= ty "void") (eu-type ty) (progn0))
    (fold (i 5 (size decl)) (k 0)
      (let ((arg0 (at decl i)))
        (if (= (tag arg0) "variadic")
          (progn (require (= (+ i 1) (size decl)) "unit: misplaced variadic marker")
                 (set-tag! (at sig 1) "variadic") (put args "..."))
          (progn
            (require (and (group? arg0) (= (size arg0) 2)) "unit: invalid external argument")
            (let ((t (eu-ty (at arg0 0))) (attrs (eu-text (at arg0 1))))
              (unless (= t "metadata") (eu-type t) (progn0))
              (put sig t) (put args (if (= attrs "") t (cat3 t " " attrs)))))) 0))
    ; Darwin dispatchers are declared as returning ptr even for calls
    ; returning scalars, structs or void. The first two pointers are fixed.
    (when (and (or (= fn "@objc_msgSend") (= fn "@objc_msgSendSuper2")
                   (begins fn "@\"objc_msgSend$"))
               (= ty "ptr") (= (get sig 1) "variadic") (= (size sig) 4)
               (= (get sig 2) "ptr") (= (get sig 3) "ptr"))
      (set-tag! (at sig 1) "objc"))
    ; Swift also declares Darwin's selector-specific linker stubs as
    ; void (). Their real ABI still starts with receiver and selector.
    ; Do not give arbitrary no-argument declarations a variadic ABI.
    (when (and (begins fn "@\"objc_msgSend$") (dialect-suffix fn "\"")
               (> (bytes fn) (bytes "@\"objc_msgSend$\"")) (= prefix "")
               (= ty "void") (= (size decl) 5))
      (set-tag! (at sig 1) "objc") (put sig "ptr") (put sig "ptr"))
    (eu-set-convention sig prefix)
    (name-insert table sig)
    (let ((text (cat4 "declare " (if (= prefix "") "" (cat prefix " ")) ty
                  (cat4 " " fn "(" (cat4 (join args ", ") ")" (if (= suffix "") "" (cat " " suffix)) "\n")))))
      (two "(" (node "linkage") (one "\"" (node text))))))
(defun eu-check-call ((sig node) (ty str) (expr node)) unit
  (let ((fixed (- (size sig) 2)) (actual (- (size expr) 6)) (kind (get sig 1)))
    (require (not (or (= kind "mutable") (= kind "constant"))) "unit: call to global data")
    (unless (= (if (= (size (at sig 1)) 0) "" (get (at sig 1) 0))
               (li-calling-convention (li-split (eu-text (at expr 2)) 32)))
      (error (cat "unit: calling convention mismatch " (tag sig))))
    (unless (or (= kind "objc") (= ty (get sig 0)))
      (error (cat "unit: direct call return type " (tag sig))))
    (unless (if (= kind "fixed") (= actual fixed) (>= actual fixed))
      (error (cat "unit: direct call argument count " (tag sig))))
    (fold (i 0 fixed) (k 0)
      (unless (= (get sig (+ 2 i)) (eu-ty (at (at expr (+ 6 i)) 0)))
        (error (cat "unit: direct call argument type " (tag sig)))) 0)
    (progn0)))
(defun eu-fixed-pointer ((v node)) str
  (cat4 "getelementptr inbounds nuw (i8, ptr " (eu-text (at v 1)) ", i64 " (cat (get v 2) ")")))
(defun eu-check-readable ((attr str) (left i64)) unit
  (when (repl-contains attr "dereferenceable")
    (each (li-split attr 32) (lambda ((field node)) unit
      (let ((s (tag field)))
        (when (or (begins s "dereferenceable(") (begins s "dereferenceable_or_null("))
          (let ((n (slice s (+ (li-locate s 40) 1) (- (bytes s) 1))))
            (require (and (= (li-end s) 41) (dialect-digits? n) (<= (bytes n) 16)
                          (>= (integer n) 0) (<= (integer n) left))
                     "unit: call requires bytes outside global"))))))))
; For pointer arguments the callee may require a minimum readable extent,
; even if it is not a recognized libc routine. Never add offset and width.
(defun eu-call-operand ((symbols node) (f node) (a node)) str
  (let* ((v (at a 2)) (ty (eu-ty (at a 0))) (indexed (= (head v) "global-at"))
         (attr (eu-text (at a 1))))
    (when (or indexed (and (= ty "ptr") (= (tag v) "\"") (begins (eu-text v) "@")
                           (repl-contains attr "dereferenceable")))
      (when indexed
        (arity v 2)
        (require (and (= ty "ptr") (<= (bytes (get v 2)) 16) (>= (eu-num (at v 2)) 0))
                 "unit: invalid call address"))
      (let* ((name (if indexed (eu-text (at v 1)) (eu-text v)))
             (decl (if (> (size symbols) 0) (named-lookup symbols name) (missing))))
        (when indexed
          (require (and (found decl) (eu-static-kind (get decl 1))) "unit: unknown call address"))
        (when (and (found decl) (eu-static-kind (get decl 1)) (>= (pos (at decl 0)) 0))
          (let ((left (- (pos (at decl 0)) (if indexed (eu-num (at v 2)) 0))))
            (require (>= left 0) (cat "unit: byte offset outside global " name))
            (eu-check-readable attr left)))))
    (if indexed (eu-fixed-pointer v) (eu-value f ty v))))
(defun eu-call ((signatures node) (f node) (ty str) (expr node)) str
  (let ((args (node "")) (fn (eu-value f "ptr" (at expr 4))))
    (require (or (begins fn "@") (begins fn "%")) "unit: invalid call target")
    (when (and (> (size signatures) 0) (> (size expr) 6) (or (eu-free-call fn) (eu-resize fn)))
      (let ((v (at (at expr 6) 2)))
        (require (/= (head v) "global-at") "unit: free of global allocation")
        (when (= (tag v) "\"")
          (let ((name (eu-text v)))
            (require (not (or (and (begins name "@") (found (named-lookup signatures name)))
                              (and (begins name "getelementptr ") (repl-contains name "ptr @"))))
                     "unit: free of global allocation")))))
    (when (and (> (size signatures) 0) (begins fn "@"))
      (let ((sig (named-lookup signatures fn)))
        (when (found sig) (eu-check-call sig ty expr))))
    (fold (i 6 (size expr)) (k 0)
      (let ((a (at expr i)))
        (put args (if (= (head a) "metadata") (cat "metadata " (eu-text (at a 1)))
                    (cat4 (eu-ty (at a 0)) " " (eu-text (at a 1)) (eu-call-operand signatures f a)))) 0))
    (cat4 (eu-text (at expr 1)) "call " (eu-text (at expr 2))
      (cat4 ty " " (eu-text (at expr 3)) (cat4 fn "(" (join args ", ") (cat ")" (eu-text (at expr 5))))))))
(defun eu-rhs ((records node) (signatures node) (f node) (ty str) (x node)) str
  (let ((op (head x)))
    (cond
      ((= op "binary")
       (arity x 4)
       (require (li-binary (get x 1)) "unit: unknown binary operation")
       (require (/= ty "ptr") "unit: arithmetic on a pointer")
       (unless (begins ty "<")
         (require (if (begins (get x 1) "f") (or (= ty "float") (= ty "double")) (begins ty "i"))
                  "unit: binary type mismatch"))
       (cat4 (get x 1) " " (eu-text (at x 2))
             (cat3 (eu-typed f ty (at x 3)) ", " (eu-value f ty (at x 4)))))
      ((= op "compare")
       (arity x 5)
       (ir-compare-types ty x)
       (let ((t (eu-ty (at x 3))))
         (cat4 (get x 1) " " (eu-text (at x 2))
               (cat4 " " (eu-typed f t (at x 4)) ", " (eu-value f t (at x 5))))))
      ((= op "cast")
       (arity x 4)
       (ir-cast-types ty x)
       (cat4 (get x 1) " " (eu-text (at x 2))
             (cat3 (eu-typed f (eu-ty (at x 3)) (at x 4)) " to " ty)))
      ((= op "choose")
       (arity x 4)
       (require (or (= (eu-ty (at x 1)) "i1") (begins (eu-ty (at x 1)) "<")) "unit: select requires a bit")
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
      ((= op "atomic-add")
       (arity x 4)
       (require (li-add-order (get x 4)) "unit: atomic addition ordering")
       (require (and (or (= ty "i32") (= ty "i64"))
                     (>= (eu-num (at x 3)) (eu-width ty))) "unit: invalid atomic addition")
       (cat4 "atomicrmw add " (eu-global-address signatures records f (at x 1) ty true) ", "
         (cat4 (eu-typed f ty (at x 2)) " " (get x 4) (eu-align (at x 3)))))
      ((= op "atomic-rmw")
       (arity x 5)
       (let ((rmw (get x 1)))
         (require (and (li-atomic-op rmw) (li-atomic-type ty) (li-add-order (get x 5))
                       (>= (eu-num (at x 4)) (eu-width ty))) "unit: invalid atomicrmw")
         (cat4 (cat3 "atomicrmw " rmw " ") (eu-global-address signatures records f (at x 2) ty true) ", "
           (cat4 (eu-typed f ty (at x 3)) " " (get x 5) (eu-align (at x 4))))))
      ((= op "cmpxchg")
       (arity x 8)
       (let ((weak (eu-text (at x 1))) (val-ty (eu-ty (at x 3))))
         (require (and (or (= weak "") (= weak "weak ")) (or (li-atomic-type val-ty) (= val-ty "ptr"))
                       (= ty (cat3 "{ " val-ty ", i1 }")) (li-add-order (get x 7)) (li-add-order (get x 8))
                       (>= (eu-num (at x 6)) (eu-width val-ty))) "unit: invalid cmpxchg")
         (cat4 (cat3 "cmpxchg " weak "") (eu-global-address signatures records f (at x 2) val-ty true) ", "
           (cat4 (eu-typed f val-ty (at x 4)) ", " (eu-typed f val-ty (at x 5))
                 (cat4 " " (get x 7) " " (cat (get x 8) (eu-align (at x 6))))))))
      ((= op "read")
       (if (= (size x) 5)
         (require (and (= (eu-text (at x 1)) "atomic ")
                       (or (= (get x 4) "acquire") (= (get x 4) "seq_cst"))) "unit: invalid load ordering")
         (arity x 3))
       (cat4 "load " (eu-text (at x 1)) ty
             (cat3 ", " (eu-global-address signatures records f (at x 2) ty false)
               (if (= (size x) 5) (cat3 " " (get x 4) (eu-align (at x 3))) (eu-memory-align x 3)))))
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
      ((= op "rbit")
       (arity x 2)
       (let ((attrs (eu-text (at x 2))) (v (at x 1)))
         (require (and (= ty "i64") (li-rbit-attrs attrs)
                       (or (integer? (tag v)) (and (= (tag v) "\"") (integer? (eu-text v)))))
                  "unit: invalid rbit")
         (cat4 (li-rbit-head) "(i64 " (eu-value f ty v) (cat ")" attrs))))
      ((= op "asm-tpidrro")
       (arity x 2)
       (let ((tail (eu-text (at x 1))) (attrs (eu-text (at x 2))))
         (require (and (= ty "ptr") (or (= tail "") (= tail "tail ")) (li-rbit-attrs attrs))
                  "unit: invalid tpidrro asm")
         (cat3 tail (li-tpidrro-head) attrs)))
      ((= op "invoke") (eu-call signatures f ty x))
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
  (let ((slot (eu-slot f id)))
    (when (= (tag slot) "flow") (set-at! slot 3 (at (at slot 2) 0))) slot))
(defun eu-statement ((records node) (signatures node) (f node) (next node) (x node)) str
  (cond ((= (head x) "bind")
         (arity x 2)
         (let ((slot (eu-define f next (at x 1))))
           (cat3 (eu-text (at slot 1)) " = " (eu-rhs records signatures f (eu-type (eu-ty (at slot 0))) (at x 2)))))
        ((= (head x) "assume-align")
         (arity x 2)
         (let ((align (eu-value f "i64" (at x 2))))
           (when (= (get x 2) "\"")
             (let ((n (integer align)))
               (require (and (> n 0) (= (logand n (- n 1)) 0)) "unit: invalid alignment hint")))
           (cat4 "call void @llvm.assume(i1 true) [ \"align\"(ptr " (eu-value f "ptr" (at x 1))
                 ", i64 " (cat align ") ]"))))
        ((= (head x) "write")
         (if (= (size x) 7)
           (require (and (= (eu-text (at x 1)) "atomic ") (or (= (get x 6) "release") (= (get x 6) "seq_cst")))
                    "unit: invalid store ordering")
           (arity x 5))
         (cat4 "store " (eu-text (at x 1)) (eu-typed f (eu-ty (at x 2)) (at x 3))
               (cat3 ", " (eu-global-address signatures records f (at x 4) (eu-ty (at x 2)) true)
                     (if (= (size x) 7) (cat3 " " (get x 6) (eu-align (at x 5))) (eu-memory-align x 5)))))
        ((= (head x) "arc-marker") (arity x 0) (li-arc-marker))
        ((= (head x) "fence")
         (arity x 1)
         (let ((order (eu-text (at x 1))))
           (require (or (= order "acquire") (= order "release") (= order "acq_rel") (= order "seq_cst"))
                    "unit: invalid fence")
           (cat "fence " order)))
        ((= (head x) "asm-isb")
         (arity x 2)
         (let ((tail (eu-text (at x 1))) (attrs (eu-text (at x 2))))
           (require (and (or (= tail "") (= tail "tail ")) (li-rbit-attrs attrs)) "unit: invalid isb asm")
           (cat3 tail (li-isb-head) attrs)))
        ((= (head x) "do")
         (arity x 1)
         (require (= (head (at x 1)) "invoke") "unit: expected effectful call")
         (eu-call signatures f "void" (at x 1)))
        (else (error "unit: unexpected statement") "")))
; Ownership for imported native blocks. ARM64 ABI byte sizes only.
; A negative extent means an unknown layout, not an unbounded allocation.
(defun eu-vector-type ((ty str)) bool
  (and (begins ty "<") (not (begins ty "<{ "))))
; Darwin LLVM pads fixed vectors to a power of two for allocation and
; GEP, but loads and stores touch only the packed lane bits.
(defun eu-vector-stride ((w i64)) i64
  (if (or (<= w 0) (> w 1000000000)) -1
    (let ((n (node "1")))
      (while (< (pos n) w) (move n (* (pos n) 2)))
      (pos n))))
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
             (let* ((elem (slice s (+ (pos p) 3) (- (bytes s) 1))) (n (integer (slice s 1 (pos p))))
                    (raw (eu-width elem)) (w (if (eu-vector-type elem) (eu-vector-stride raw) raw)))
               (cond ((and (= elem "i1") (eu-vector-type s)) (/ (+ n 7) 8))
                     ((and (> w 0) (<= w 1000000000)) (* w n))
                     (else -1))) -1)))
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
  (if (or (= (tag v) "\"") (= (head v) "global-at")) (missing) (at slots (eu-num v))))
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
              (push! records (one (slice s 0 (pos p)) (li-record-fields (slice s (+ (pos p) 8) (bytes s)))))))))))
    (if (found darwin) (progn (set-tag! records "arm64") records) (node ""))))
(defun eu-pad ((n i64) (align i64)) i64
  (logand (+ n (- align 1)) (- 0 align)))
(defun eu-inline-record ((ty str)) bool
  (or (begins ty "{ ") (begins ty "<{ ")))
; Layout = size, alignment, followed by (field-type byte-offset) pairs.
(defun eu-layout ((records node) (ty str) (depth i64)) node
  (cond
    ((> depth 64) (missing))
    ((or (begins ty "%") (eu-inline-record ty))
     (let ((decl (cond ((not (found records)) (missing))
                       ((eu-inline-record ty) (one ty (li-record-fields ty)))
                       (else (lookup records ty)))))
       (when (and (found decl) (= (size decl) 1))
         (push! decl (missing))
         (let* ((fields (at decl 0)) (packed (= (tag fields) "packed"))
                (layout (one "0" (node "1"))))
           (when (> (size fields) 0)
             (each fields (lambda ((field node)) unit
               (when (found layout)
                 (let ((child (eu-layout records (tag field) (+ depth 1))))
                   (if (and (found child) (<= (pos layout) 1000000000))
                     (let* ((align (if packed 1 (pos (at child 0)))) (off (eu-pad (pos layout) align)))
                       (when (> align (pos (at layout 0))) (move (at layout 0) align))
                       (push! layout (one (tag field) (iv-num off)))
                       (move layout (+ off (pos child))))
                     (set-tag! layout ""))))))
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
    ((eu-vector-type ty)
     (let ((w (eu-vector-stride (eu-width ty))))
       (if (> w 0) (one (decimal w) (iv-num w)) (missing))))
    (else (let ((w (eu-width ty)))
            (if (> w 0) (one (decimal w) (iv-num w)) (missing))))))
(defun eu-stride ((records node) (ty str)) i64
  (if (or (begins ty "%") (begins ty "[") (eu-inline-record ty))
    (let ((layout (eu-layout records ty 0))) (if (found layout) (pos layout) -1))
    (if (eu-vector-type ty) (eu-vector-stride (eu-width ty)) (eu-width ty))))
(defun eu-access-width ((records node) (ty str)) i64
  (if (eu-vector-type ty) (eu-width ty) (eu-stride records ty)))
(defun eu-offset ((records node) (base node) (x node)) node
  (let ((ty (node (eu-text (at x 2)))) (offset (node (get base 1))))
    (fold (i 5 (size x)) (k 0)
      (unless (= (tag offset) "?")
        (let ((delta (eu-literal (at (at x i) 1))))
          (cond
            ((or (= delta "?") (> (bytes delta) 9) (> (bytes (tag offset)) 17)) (set-tag! offset "?"))
            ((and (> i 5) (or (begins (tag ty) "%") (eu-inline-record (tag ty))))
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
(defun eu-static-kind ((kind str)) bool (or (= kind "constant") (= kind "mutable")))
(defun eu-readonly ((owner node)) bool
  (or (= (tag owner) "constant")
      (and (= (get owner 2) "merged") (> (size owner) 5) (= (get owner 5) "readonly"))))
(defun eu-static-pointer ((v node)) bool
  (or (= (head v) "global-at") (and (= (tag v) "\"") (begins (eu-text v) "@"))))
(defun eu-static-owner ((symbols node) (v node)) node
  (let* ((fixed (= (head v) "global-at"))
         (text (if fixed (eu-text (at v 1)) (eu-text v)))
         (prefix "getelementptr inbounds nuw (i8, ptr ")
         (legacy (begins text prefix))
         (name (if legacy (get (li-split (slice text (bytes prefix) (- (bytes text) 1)) 44) 0) text))
         (decl (if (and (> (size symbols) 0) (begins name "@")) (named-lookup symbols name) (missing))))
    (when fixed
      (require (and (found decl) (eu-static-kind (get decl 1))) "unit: unknown static address")
      (let ((limit (pos (at decl 0))))
        (require (or (< limit 0) (<= (eu-num (at v 2)) limit)) (cat4 "unit: byte offset outside global " name " " (cat3 (get v 2) "/" (decimal limit))))))
    (if (and (found decl) (eu-static-kind (get decl 1)))
      (let ((owner (two (get decl 1) (at decl 0) (node ""))))
        (put owner "static") (put owner name)
        (put owner (cond (fixed (get v 2)) (legacy "?") (else "0"))) owner)
      (missing))))
(defun eu-static-root ((symbols node) (x node)) node
  (let ((v (at x 4)))
    (if (and (or (= (tag v) "\"") (= (head v) "global-at")) (= (eu-ty (at x 3)) "ptr"))
      (eu-static-owner symbols v) (missing))))
(defun eu-pointer-input ((symbols node) (slots node) (v node)) node
  (if (eu-static-pointer v)
    (let ((owner (eu-static-owner symbols v)))
      (if (found owner) (two (get owner 3) owner (at owner 4)) (missing)))
    (eu-address slots v)))
(defun eu-pattern ((fn str)) str
  (cond ((= fn "@llvm.experimental.memset.pattern.p0.i16.i64") "pattern16")
        ((= fn "@llvm.experimental.memset.pattern.p0.i32.i64") "pattern32")
        ((= fn "@llvm.experimental.memset.pattern.p0.i64.i64") "pattern64")
        (else "")))
(defun eu-pattern-scale ((name str)) i64
  (cond ((= name "pattern16") 2) ((= name "pattern32") 4) ((= name "pattern64") 8) (else 1)))
(defun eu-fill ((fn str)) bool
  (or (= fn "@memset") (= fn "@memset_explicit") (= fn "@explicit_memset")
      (= fn "@memset_s") (/= (eu-pattern fn) "") (begins fn "@llvm.memset.")))
(defun eu-writes-range ((fn str)) bool
  (or (= fn "@memcpy") (= fn "@memmove") (eu-fill fn)
      (= fn "@bzero") (= fn "@explicit_bzero") (begins fn "@llvm.memcpy.")
      (begins fn "@llvm.memmove.")))
(defun eu-access ((slots node) (block i64) (pointer node) (width i64) (writing bool)) unit
  (let ((address (eu-address slots pointer)))
    (when (and (= (tag pointer) "\"") (> width 0))
      (require (/= (get pointer 0) "null") "unit: null memory access"))
    (when (and (found address) (/= width 0))
      (when writing (require (not (eu-readonly (at address 0))) "unit: write through constant address"))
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
; Index of the length operand. Only the i32 pattern fill counts words.
; Signatures are those of the Darwin Emacs and gnulib translation units.
(defun eu-byte-count ((fn str)) i64
  (cond
    ; Check the declared destination capacity even on a constraint failure.
    ((= fn "@memset_s") 7)
    ((or (= fn "@make_string") (= fn "@make_unibyte_string")
         (= fn "@bzero") (= fn "@explicit_bzero")) 7)
    ((or (= fn "@make_multibyte_string") (= fn "@make_string_from_bytes")
         (= fn "@memchr") (= fn "@memrchr") (eu-fill fn)
         (= fn "@memcmp") (= fn "@bcmp") (= fn "@memcpy") (= fn "@memmove")
         (begins fn "@llvm.memcpy.") (begins fn "@llvm.memmove.")) 8)
    (else 0)))
(defun eu-two-ranges ((fn str)) bool
  (or (= fn "@memcmp") (= fn "@bcmp") (= fn "@memcpy") (= fn "@memmove")
      (begins fn "@llvm.memcpy.") (begins fn "@llvm.memmove.")))
; Weak operations access Objective-C storage, not just the value of
; the object. Both slot arguments of moveWeak are mutated.
(defun eu-weak-load ((fn str)) bool
  (or (= fn "@llvm.objc.loadWeak") (= fn "@llvm.objc.loadWeakRetained")))
(defun eu-weak-pair ((fn str)) bool
  (or (= fn "@llvm.objc.copyWeak") (= fn "@llvm.objc.moveWeak")))
(defun eu-weak-slot ((fn str)) bool
  (or (eu-weak-load fn) (eu-weak-pair fn) (= fn "@llvm.objc.initWeak")
      (= fn "@llvm.objc.storeWeak") (= fn "@llvm.objc.destroyWeak")))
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
      ((eu-weak-slot fn)
       (let ((single (or (eu-weak-load fn) (= fn "@llvm.objc.destroyWeak"))))
         (require (and (= (size x) (if single 7 8))
                       (= (head (at x 6)) "ptr") (or single (= (head (at x 7)) "ptr")))
                  "unit: invalid weak arguments")
         (eu-access slots block (at (at x 6) 2) 8 (not (eu-weak-load fn)))
         (when (eu-weak-pair fn)
           (eu-access slots block (at (at x 7) 2) 8 (= fn "@llvm.objc.moveWeak")))))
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
         (eu-access slots block (at (at x 7) 2) 8 true))
       (let ((a (eu-address slots (at (at x 6) 2))))
         (when (found a)
           (require (not (eu-static-kind (tag (at a 0)))) "unit: free of global allocation")
           (require (/= (tag (at a 0)) "stack") "unit: free of stack allocation")
           (require (/= (tag (at a 0)) "unwind") "unit: free of unwind-owned allocation")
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
         (when (/= (eu-pattern fn) "")
           (require (and (= (size x) 10) (= (head (at x 7)) (cat "i" (slice (eu-pattern fn) 7 9))) (= (head (at x 8)) "i64")
                         (= (head (at x 9)) "i1")) "unit: invalid pattern fill")
           (require (or (= n "?") (>= w 0)) "unit: invalid pattern count"))
         (eu-access slots block (at (at x 6) 2) (if (and (/= (eu-pattern fn) "") (>= w 0)) (* (eu-pattern-scale (eu-pattern fn)) w) w)
                    (eu-writes-range fn))
         (when (eu-two-ranges fn) (eu-access slots block (at (at x 7) 2) w false))))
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
              (when (eu-static-pointer v) (set-tag! joins "static"))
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
               (= fn "@realloc") (= fn "@xrealloc") (= fn "@record_xmalloc"))
           (let ((i (if (eu-resize fn) 7 6)))
             (require (and (> (size x) i) (= (head (at x i)) "i64")) "unit: invalid byte allocation")
             (let ((n (eu-literal (at (at x i) 2))))
               (two (cond ((= fn "@lisp_malloc") "managed") ((= fn "@record_xmalloc") "unwind")
                          (else "heap"))
                    (iv-num (if (= n "?") -1 (integer n))) (node "")))))
          (else (missing)))))
; Carry the allocation base, count and element size through the same
; edge as the pointer. A branch-local allocation need not dominate the
; join, so none of its operands may be read in the successor directly.
(defun eu-base ((f node) (a node)) str
  (cond ((= (get (at a 0) 2) "merged") (cat "%lp.base." (tag a)))
        ((= (get (at a 0) 2) "static") (get (at a 0) 3))
        (else (eu-value f "ptr" a))))
(defun eu-heap-flag ((a node)) str
  (let ((kind (tag (at a 0))))
    (cond ((or (= kind "mixed") (= kind "families")) (cat "%lp.heap." (tag a)))
          ((or (= kind "stack") (= kind "unwind") (eu-static-kind kind)) "0") (else "1"))))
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
(defun eu-combine ((symbols node) (f node) (slots node) (id node) (inputs node) (condition str)) node
  (let ((rows (node "")) (kind (node "")) (first (node "")) (same (node "yes"))
        (offset (node "")) (common (node "")) (known (node "yes")) (readonly (node "")) (unwinds (node "")))
    (each inputs (lambda ((item node)) unit
      (let ((a (eu-pointer-input symbols slots (at item 0))))
        (if (not (found a)) (set-tag! known "")
          (let* ((owner (at a 0)) (dims (eu-dimensions f owner)))
            (if (= (get owner 2) "merged")
              (when (> (size owner) 6)
                (each (at owner 6) (lambda ((id node)) unit
                  (unless (found (lookup unwinds (tag id))) (put unwinds (tag id))))))
              (when (= (tag owner) "unwind") (put unwinds (tag a))))
            (when (eu-readonly owner) (set-tag! readonly "readonly"))
            (unless (found kind) (set-tag! kind (tag owner)))
            (unless (= (tag owner) (tag kind))
              ; A mutable static buffer and a string literal both outlive
              ; the callee. Their common view only permits reads.
              (set-tag! kind
                (cond ((and (eu-static-kind (tag owner)) (eu-static-kind (tag kind))) "constant")
                      ((or (= (tag owner) "managed") (= (tag kind) "managed")
                           (= (tag owner) "families") (= (tag kind) "families")) "families")
                      (else "mixed"))))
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
      ((found same) (two (if (begins (tag first) "@") (tag id) (tag first)) (at common 0) offset))
      ((or (/= (size rows) (size inputs)) (not (eu-address-width f id))) (missing))
      (else
        (let ((owner (two (tag kind) (node "-1") (node ""))) (defs (node "")))
          (put defs (eu-shadow (tag id) condition inputs rows 0 "base" "ptr"))
          (put defs (eu-shadow (tag id) condition inputs rows 1 "count" "i64"))
          (put defs (eu-shadow (tag id) condition inputs rows 2 "stride" "i64"))
          (put defs (eu-shadow (tag id) condition inputs rows 3 "heap" "i64"))
          (put owner "merged") (put owner (join defs "\n")) (put owner (tag id)) (push! owner readonly) (push! owner unwinds)
          (two (tag id) owner (node "?")))))))
(defun eu-choice ((symbols node) (f node) (slots node) (id node) (x node)) node
  (if (or (/= (eu-ty (at x 1)) "i1") (= (get x 2) "\"")) (missing)
    (eu-combine symbols f slots id (two "" (one "" (at x 3)) (one "" (at x 4)))
                (eu-value f "i1" (at x 2)))))
; Check the source lifetime before forwarding a pointer. Phi operands
; live on the incoming edges, where branch-local allocations are valid.
(defun eu-transfer ((slots node) (block i64) (id node) (v node)) unit
  (let ((a (at slots (pos id))))
    (when (and (= (tag a) (tag id)) (= (get (at a 0) 2) "merged"))
      (unless (eu-static-pointer v) (eu-event (eu-address slots v) block "use")))))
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
          ((or (= (tag v) "\"") (= (head v) "global-at")) (set-tag! valid ""))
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
  (and (found a) (/= (get a 1) "?") (/= (get (at a 0) 2) "merged")
       (/= (get (at a 0) 2) "static")))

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

(defun eu-spill-write ((symbols node) (slots node) (facts node) (s node)) node
  (let* ((cell (eu-address slots (at s 4))) (ty (eu-ty (at s 2)))
         (value (eu-pointer-input symbols slots (at s 3))) (keep (eu-clobber facts cell (eu-width ty))))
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

(defun eu-reloads ((symbols node) (f node) (graph node) (slots node) (changed node)) unit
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
                 (if (= (eu-text (at s 1)) "") (eu-spill-write symbols slots facts s) (node "")))
                ((= (head x) "invoke") (eu-spill-call slots facts x))
                ((or (= (head x) "next-argument") (= (head x) "atomic-add")
                     (= (head x) "atomic-rmw") (= (head x) "cmpxchg") (= (head x) "asm-tpidrro")
                     (= op "fence") (= op "asm-isb")
                     (and (= (head x) "read") (/= (eu-text (at x 1)) ""))) (node ""))
                (else
                  (when (and (> (size facts) 0) (= (head x) "read")
                             (eu-address-width f (at s 1)) (not (found (at slots (pos (at s 1))))))
                    (let ((cell (eu-address slots (at x 2))))
                      (when (eu-cell-known cell)
                        (let ((fact (lookup facts (eu-cell-key cell))))
                          (when (found fact)
                            (let ((value (at fact 1)))
                              (set-at! slots (pos (at s 1))
                                (if (begins (tag value) "@")
                                  (two (get s 1) (at value 0) (at value 1)) value)))
                            (set-tag! changed "yes"))))))
                  facts))))) 0))
    (progn0)))

(defun eu-indirect ((expr node)) bool
  (and (= (head expr) "invoke") (/= (get expr 4) "\"")))
; Reuse incoming SSA edges, walking only values that reach a call.
; A load or parameter can leave the target open. Still validate every
; known candidate on other paths, including edges around a loop.
(defun eu-check-indirect ((symbols node) (f node) (slots node) (joins node)
                          (pending node) (calls node)) unit
  (let ((defs (node "")))
    (each slots (lambda ((v node)) unit (push! defs (missing))))
    (each pending (lambda ((s node)) unit (set-at! defs (pos (at s 1)) (at s 2))))
    (each calls (lambda ((s node)) unit
      (let* ((expr (at s (- (size s) 1)))
             (ty (if (= (head s) "do") "void" (eu-ty (at (eu-slot f (at s 1)) 0))))
             (queue (one "" (at expr 4))) (seen (node "")) (cursor (iv-num 0)))
        (while (< (pos cursor) (size queue))
          (let ((v (at queue (pos cursor))))
            (tick cursor)
            (cond
              ((= (head v) "global-at") (error "unit: call through data allocation"))
              ((= (tag v) "\"")
               (let ((name (eu-text v)))
                 (when (and (> (size symbols) 0) (begins name "@"))
                   (let ((sig (named-lookup symbols name)))
                     (when (found sig) (eu-check-call sig ty expr))))))
              ((not (found (lookup seen (tag v))))
               (put seen (tag v))
               (let* ((i (eu-num v)) (def (at defs i)))
                 (require (not (found (at slots i))) "unit: call through data allocation")
                 (cond
                   ((= (head def) "choose") (push! queue (at def 3)) (push! queue (at def 4)))
                   ((= (head def) "freeze") (push! queue (at def 1)))
                   (else (each (at joins i) (lambda ((edge node)) unit (push! queue (at edge 0))))))))
              (else (progn0))))))))))
; A saved specpdl depth must precede the allocation on every path.
; Removing its block leaves exactly the blocks reachable without it.
(defun eu-before-allocation ((graph node) (point node) (alloc node)) bool
  (if (= (tag point) (tag alloc)) (< (pos (at point 0)) (pos (at alloc 0)))
    (progn
      ; One traversal per checkpoint, shared by all owners and exits.
      (when (= (size point) 2)
        (let ((seen (node "")) (queue (one "" (node "0"))) (cursor (iv-num 0)))
          (each graph (lambda ((b node)) unit (push! seen (node ""))))
          (while (< (pos cursor) (size queue))
            (let* ((i (pos (at queue (pos cursor)))) (mark (at seen i)))
              (move cursor (+ 1 (pos cursor)))
              (unless (or (= i (pos point)) (found mark))
                (set-tag! mark "seen")
                (each (at graph i) (lambda ((edge node)) unit (push! queue edge))))))
          (push! point seen)))
      (not (found (at (at point 2) (pos alloc)))))))
(defun eu-local-rhs ((defs node) (v node)) node
  (if (or (= (tag v) "\"") (not (integer? (tag v)))) (missing)
    (let ((row (at defs (pos v)))) (if (found row) (at row 1) (missing)))))
; Recognize the inlined Darwin safe_free pop: decrement the current
; specbinding by one entry, load the argument from that entry, xfree it,
; and compare the new top against specpdl + the saved byte offset.
(defun eu-pop-depth ((defs node) (b node) (block i64) (j i64) (x node)) node
  (let* ((branch (at b (- (size b) 1)))
         (load (eu-local-rhs defs (at (at x 6) 2))))
    (if (and (= (head branch) "branch") (= (head (at branch 3)) (decimal block))
             (= (head load) "read") (>= j 6))
      (let* ((cmp (eu-local-rhs defs (at branch 1))) (arg (eu-local-rhs defs (at load 2)))
             (store (at b (- j 3))))
        (if (and (= (head cmp) "compare") (= (eu-text (at cmp 2)) "eq") (= (get cmp 3) "ptr")
                 (= (head store) "write") (= (get store 2) "ptr")
                 (= (head arg) "offset") (= (size arg) 6) (= (eu-text (at arg 2)) "i8")
                 (= (eu-literal (at (at arg 5) 1)) "-16"))
          (let ((top (eu-local-rhs defs (at store 3))) (limit (eu-local-rhs defs (at cmp 5))))
            (if (and (= (head top) "offset") (= (size top) 6) (= (eu-text (at top 2)) "i8")
                     (= (get top 4) (get arg 4)) (= (eu-literal (at (at top 5) 1)) "-32")
                     (= (head limit) "offset") (= (size limit) 6) (= (eu-text (at limit 2)) "i8"))
              (at (at limit 5) 1) (missing)))
          (missing)))
      (missing))))
(defun eu-unwind-depth ((defs node) (b node) (block i64) (j i64) (x node)) node
  (let ((fn (eu-callee x)))
    (cond ((and (or (= fn "@safe_free") (= fn "@unbind_to") (= fn "@safe_free_unbind_to"))
                (> (size x) 6) (= (head (at x 6)) "i64")) (at (at x 6) 2))
          ((and (= fn "@xfree") (= (size x) 7)) (eu-pop-depth defs b block j x))
          (else (missing)))))
(defun eu-depth-cast ((x node)) bool
  (and (= (head x) "cast") (= (get x 1) "ptrtoint") (= (get x 3) "ptr")))
(defun eu-unwind-sites ((f node) (graph node) (slots node)) node
  (let ((defs (node "")) (roots (node "")) (sites (node "")))
    (fold (i 0 (size slots)) (k 0)
      (let ((a (at slots i)))
        (push! defs (missing))
        (when (and (found a) (= (pos a) i) (= (get (at a 0) 2) "merged")
                   (> (size (at a 0)) 6) (> (size (at (at a 0) 6)) 0))
          (push! roots a)) 0))
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)))
        (fold (j 3 (size b)) (n 0)
          (let ((s (at b j)))
            (when (= (head s) "bind")
              (let ((id (pos (at s 1))) (x (at s 2)))
                (set-at! defs id (two (decimal (- i 5)) (iv-num j) x))
                (when (= (eu-callee x) "@record_xmalloc") (push! roots (at slots id))))) 0)) 0))
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)) (block (- i 5)))
        (push! sites (node ""))
        (fold (j 3 (size b)) (n 0)
          (let ((s (at b j)))
            (when (or (= (head s) "bind") (= (head s) "do"))
              (let* ((x (at s (- (size s) 1))) (depth (eu-unwind-depth defs b block j x))
                     (save (eu-local-rhs defs depth)))
                (when (or (= (eu-callee save) "@SPECPDL_INDEX")
                          (and (= (head save) "binary") (= (get save 1) "sub")
                               (eu-depth-cast (eu-local-rhs defs (at save 3)))
                               (eu-depth-cast (eu-local-rhs defs (at save 4)))))
                  (let ((site (iv-num j)) (point (at defs (pos depth))))
                    (each roots (lambda ((a node)) unit
                      (let* ((owner (at a 0)) (ids (if (= (get owner 2) "merged") (at owner 6) (one "" a))))
                        (when (fold (m 0 (size ids)) (yes false)
                                (let ((alloc (at defs (pos (at ids m)))))
                                  (or yes (and (found alloc) (eu-before-allocation graph point alloc)))))
                          (push! site a)))))
                    (push! (at sites block) site))))) 0)) 0))
    sites))
(defun eu-memory ((symbols node) (records node) (f node)) node
  (let ((scalars (node "")) (math (node "")) (slots (node "")) (owners (node ""))
        (joins (node "")) (graph (node "")) (pending (node "")) (calls (node "")))
    (each (at f 4) (lambda ((s node)) unit (push! scalars (missing)) (push! slots (missing)) (push! joins (node ""))))
    (fold (i 5 (size f)) (k 0)
      (let* ((b (at f i)) (term (at b (- (size b) 1))))
        (push! graph (eu-successors f term joins (eu-text (at b 1))))
        (fold (j 3 (size b)) (n 0)
          (let* ((raw (at b j)) (s (if (= (head raw) "try") (at raw 1) raw)))
            (when (and (or (= (head s) "bind") (= (head s) "do"))
                       (eu-indirect (at s (- (size s) 1))))
              (push! calls (copy s)))
            (when (= (head s) "bind")
              (let* ((id (at s 1)) (x (at s 2)) (owner (if (= (head x) "offset")
                    (eu-static-root symbols x) (eu-allocation records x))))
                (when (and (= (head x) "choose") (or (eu-static-pointer (at x 3)) (eu-static-pointer (at x 4))))
                  (set-tag! joins "static"))
                (when (and (= (head x) "cast") (or (= (get x 1) "zext") (= (get x 1) "sext"))
                           (= (eu-ty (at (eu-slot f id) 0)) "i64")
                           (let ((w (eu-width (eu-ty (at x 3))))) (and (> w 0) (< w 8))))
                  (set-at! scalars (pos id) (node "yes")))
                (cond ((and (found owner) (eu-static-kind (tag owner)))
                       (let ((base (two (tag id) owner (at owner 4))))
                         (push! owners owner)
                         (set-at! slots (pos id) (eu-offset records base x))))
                      ((found owner)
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
    (ir-dominance f graph)
    (when (or (found joins) (> (size owners) 0))
      (each math (lambda ((s node)) unit
        (let ((shift (eu-shift scalars (at s 2))))
          (when (found shift) (push! pending (add (two "(" (node "bind") (at s 1)) shift))))))
      (let ((changed (node "yes")))
        (while (found changed)
          (set-tag! changed "")
          (fold (i 0 (size joins)) (n 0)
            (when (and (> (size (at joins i)) 0) (not (found (at slots i))))
              (let ((a (eu-combine symbols f slots (iv-num i) (at joins i) "")))
                (when (found a) (set-at! slots i a) (set-tag! changed "yes")))) 0)
          (each pending (lambda ((s node)) unit
            (let ((id (pos (at s 1))))
              (unless (found (at slots id))
                (let ((derived (if (= (head (at s 2)) "choose")
                                   (eu-choice symbols f slots (at s 1) (at s 2))
                                   (eu-derive records slots (at s 2)))))
                  (when (found derived)
                    (set-at! slots id derived)
                    (set-tag! changed "yes")))))))
          (unless (found changed) (eu-loops f slots joins pending changed))
          (unless (found changed) (eu-reloads symbols f graph slots changed)))))
    (let ((sites (if (found (lookup owners "unwind")) (eu-unwind-sites f graph slots) (node ""))))
      (fold (i 5 (size f)) (k 0)
        (let ((b (at f i)) (block (- i 5)))
          (each (at b 2) (lambda ((id node)) unit
            (let ((a (at slots (pos id))))
              (when (= (tag a) (tag id)) (eu-event a block "allocate")))))
          (fold (j 3 (size b)) (n 0)
            (let* ((raw (at b j)) (s (if (= (head raw) "try") (at raw 1) raw)) (op (head s)))
              (when (and (> (size sites) 0) (> (size (at sites block)) 0))
                (each (lookup (at sites block) (decimal j)) (lambda ((a node)) unit (eu-event a block "end"))))
              (cond
                ((= op "bind")
                 (let ((x (at s 2)) (id (at s 1)))
                   (let ((a (at slots (pos id))))
                     (when (= (tag a) (tag id)) (eu-event a block "allocate")))
                   (when (= (head x) "choose")
                     (eu-transfer slots block id (at x 3))
                     (eu-transfer slots block id (at x 4)))
                   (cond ((= (head x) "atomic-add")
                          (eu-access slots block (at x 1) (eu-access-width records (eu-ty (at (eu-slot f id) 0))) true))
                         ((= (head x) "atomic-rmw")
                          (eu-access slots block (at x 2) (eu-access-width records (eu-ty (at (eu-slot f id) 0))) true))
                         ((= (head x) "cmpxchg")
                          (eu-access slots block (at x 2) (eu-access-width records (eu-ty (at x 3))) true))
                         ((= (head x) "read")
                          (eu-access slots block (at x 2) (eu-access-width records (eu-ty (at (eu-slot f id) 0))) false))
                         ((= (head x) "invoke")
                          (eu-call-memory slots block x)
                          (when (= (eu-callee x) "@realloc") (eu-resize-edge slots block b id x)))
                         (else (progn0)))))
                ((= op "do") (eu-call-memory slots block (at s 1)))
                ((= op "write") (eu-access slots block (at s 4) (eu-access-width records (eu-ty (at s 2))) true))
                ((and (= op "return") (= (eu-ty (at f 2)) "ptr"))
                 (let ((a (eu-address slots (at s 1))))
                   (when (found a)
                     (require (or (= (tag (at a 0)) "heap") (= (tag (at a 0)) "managed") (eu-static-kind (tag (at a 0))))
                              "unit: returning stack address")
                     (eu-event a block "use"))))
                (else (progn0))) 0))
          (each (at graph block) (lambda ((edge node)) unit
            (each edge (lambda ((arg0 node)) unit
              (eu-transfer slots block (at arg0 0) (at arg0 1)))))) 0)))
    (when (> (size calls) 0) (eu-check-indirect symbols f slots joins pending calls))
    (each owners (lambda ((owner node)) unit (eu-lifetime graph owner)))
    (fold (i 0 (size slots)) (k 0)
      (let ((a (at slots i)))
        (when (and (found a) (= (pos a) i) (= (get (at a 0) 2) "merged"))
          (eu-lifetime graph (at a 0))) 0))
    slots))

; Guards use the actual accessed address. Do not assert inbounds/nuw
; on derived addresses before the guard: an out-of-range GEP would
; otherwise produce poison and LLVM could discard the check.
(defun eu-runtime ((symbols bool)) str
  (cat4 "
declare void @llvm.ubsantrap(i8 immarg)
" (if symbols "declare void @lp_check_symbol(ptr, i64)\n" "")
"define private void @__lispect_span(ptr %base, ptr %address, i64 %count, i64 %stride, i64 %bytes) alwaysinline nounwind {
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
" (cat (if symbols "  %relative = icmp eq ptr %base, @lispsym
  br i1 %relative, label %symbol, label %invalid
symbol:
  call void @lp_check_symbol(ptr %address, i64 %bytes)
  ret void
invalid:
" "")
"  call void @llvm.ubsantrap(i8 18)
  unreachable
done:
  ret void
}
")))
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
(defun eu-callee-check () str
  "
define private void @__lispect_callee(ptr %target) alwaysinline nounwind {
entry:
  %nonnull = icmp ne ptr %target, null
  br i1 %nonnull, label %done, label %fail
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
(defun eu-pattern-check ((name str)) str
  (let ((shift (cond ((= name "pattern16") 1) ((= name "pattern32") 2) (else 3))))
    (cat4 "\ndefine private void @__lispect_" name "(ptr %base, ptr %address, i64 %count, i64 %stride, i64 %words) alwaysinline nounwind {
entry:
  %fits = icmp ule i64 %words, " (cat4 (decimal (- (shl 1 (- 64 shift)) 1)) "
  br i1 %fits, label %check, label %fail
fail:
  call void @llvm.ubsantrap(i8 18)
  unreachable
check:
  %bytes = shl i64 %words, " (decimal shift) "
  call void @__lispect_span(ptr %base, ptr %address, i64 %count, i64 %stride, i64 %bytes)
  ret void
}
"))))
(defun eu-span-call ((guards node)) str
  (if (> (eu-pattern-scale (tag guards)) 1) (cat3 "  call void @__lispect_" (tag guards) "(ptr ")
    "  call void @__lispect_span(ptr "))
(defun eu-size-arg ((f node) (x node) (i i64)) str
  (let ((a (at x i)))
    (if (= (head a) "i64") (eu-value f "i64" (at a 2)) "")))
(defun eu-dimensions ((f node) (owner node)) node
  (let* ((n (get owner 0)) (x (at owner 2)) (fn (eu-callee x))
         (count (cond ((= (tag x) "merged") (cat "%lp.count." (get owner 4)))
                      ((>= (integer n) 0) n)
                      ((= (tag x) "static") "")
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
            (put guards (cat4 (eu-span-call guards) (eu-base f a) ", ptr "
                       (cat4 (eu-value f "ptr" p) ", i64 " size
                             (cat3 ", i64 " (if release "1" width) ")"))))))))))
; The byte-range intrinsics also accept direct globals and constant
; byte offsets without ever introducing an SSA pointer slot.
(defun eu-range-span ((symbols node) (f node) (slots node) (p node) (width str)
                      (writing bool) (guards node)) unit
  (if (and (/= (head p) "global-at") (/= (tag p) "\"")) (eu-span f slots p width guards)
    (when (and (> (size symbols) 0) (/= width "0"))
      (let* ((fixed (= (head p) "global-at"))
             (text (if fixed (eu-fixed-pointer p) (eu-text p)))
             (prefix "getelementptr inbounds nuw (i8, ptr ")
             (indexed (and (not fixed) (begins text prefix)))
             (parts (if indexed (li-split (slice text (bytes prefix) (- (bytes text) 1)) 44) (node "")))
             (name (cond (fixed (eu-text (at p 1))) (indexed (get parts 0)) (else text)))
             (decl (if (begins name "@") (named-lookup symbols name) (missing))))
        (when (found decl)
          (require (eu-static-kind (get decl 1)) "unit: byte range on function")
          (require (not (and writing (= (get decl 1) "constant"))) "unit: write through constant address")
          (when indexed
            (require (and (= (size parts) 2) (begins (get parts 1) "i64 ") (= (li-end text) 41))
                     "unit: invalid global byte offset"))
          (let* ((delta (cond (fixed (get p 2)) (indexed (slice (get parts 1) 4 (bytes (get parts 1)))) (else "0")))
                 (limit (pos (at decl 0))))
            (require (and (dialect-digits? delta) (> (bytes delta) 0) (<= (bytes delta) 16)
                          (>= (integer delta) 0)) "unit: invalid global byte offset")
            (when (>= limit 0)
              (require (<= (integer delta) limit) (cat4 "unit: byte offset outside global " name " " (cat3 delta "/" (decimal limit))))
              (require (/= width "") "unit: expected i64 byte count")
              (if (and (dialect-digits? width) (<= (bytes width) 16))
                (require (and (>= (integer width) 0) (<= (* (eu-pattern-scale (tag guards)) (integer width))
                            (- limit (integer delta))))
                         "unit: byte range outside global")
                (put guards (cat4 (eu-span-call guards) name ", ptr "
                  (cat4 text ", i64 " (decimal limit) (cat3 ", i64 1, i64 " width ")"))))))))))))
(defun eu-guards ((symbols node) (records node) (f node) (slots node) (s node)) node
  (let* ((guards (node "")) (op (head s))
         (x (if (= op "bind") (at s 2) (if (= op "do") (at s 1) (missing))))
         (fn (eu-callee x)))
    (cond ((and (eu-indirect x) (eu-has-abi f))
           (set-tag! guards "callee")
           (put guards (cat3 "  call void @__lispect_callee(ptr " (eu-value f "ptr" (at x 4)) ")")))
          ((= op "write")
           (let ((w (eu-access-width records (eu-ty (at s 2)))))
             (when (> w 0) (eu-span f slots (at s 4) (decimal w) guards))))
          ((= (head x) "atomic-add")
           (eu-span f slots (at x 1) (decimal (eu-access-width records (eu-ty (at (eu-slot f (at s 1)) 0)))) guards))
          ((= (head x) "atomic-rmw")
           (eu-span f slots (at x 2) (decimal (eu-access-width records (eu-ty (at (eu-slot f (at s 1)) 0)))) guards))
          ((= (head x) "cmpxchg")
           (eu-span f slots (at x 2) (decimal (eu-access-width records (eu-ty (at x 3)))) guards))
          ((= (head x) "read")
           (let ((w (eu-access-width records (eu-ty (at (eu-slot f (at s 1)) 0)))))
             (when (> w 0) (eu-span f slots (at x 2) (decimal w) guards))))
          ((eu-weak-slot fn)
           (eu-range-span symbols f slots (at (at x 6) 2) "8" (not (eu-weak-load fn)) guards)
           (when (eu-weak-pair fn)
             (eu-range-span symbols f slots (at (at x 7) 2) "8" (= fn "@llvm.objc.moveWeak") guards)))
          ((> (eu-byte-count fn) 0)
           (let ((width (eu-size-arg f x (eu-byte-count fn))))
             (when (/= (eu-pattern fn) "") (set-tag! guards (eu-pattern fn)))
             (eu-range-span symbols f slots (at (at x 6) 2) width (eu-writes-range fn) guards)
             (when (eu-two-ranges fn)
               (eu-range-span symbols f slots (at (at x 7) 2) width false guards))))
          ((or (eu-free-call fn) (eu-resize fn))
           (let ((arg0 (at x 6)))
             (eu-span f slots (at arg0 2)
               (if (repl-contains (eu-text (at arg0 1)) "nonnull ") "free" "drop") guards))
           (when (= fn "@xpalloc") (eu-range-span symbols f slots (at (at x 7) 2) "8" true guards)))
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

; The unoptimized Clang frontend emits objectsize for checked libc
; calls. Use the same base, offset and extent as the memory checker.
; Unknown static sizes follow LLVM's min/max convention. Leave all
; checked calls and any separately generated range guards in place.
(defun eu-object-size ((symbols node) (slots node) (x node)) i64
  (require (and (= (size x) 10) (= (head (at x 6)) "ptr")
                (fold (i 7 10) (ok true)
                  (let ((a (at x i)))
                    (and ok (= (head a) "i1") (= (get a 2) "\"")
                         (or (= (eu-text (at a 2)) "true") (= (eu-text (at a 2)) "false")))))
                (= (eu-text (at (at x 9) 2)) "false")) "unit: unsupported objectsize mode")
  (let* ((p (at (at x 6) 2)) (a (eu-pointer-input symbols slots p))
         (minimum (= (eu-text (at (at x 7) 2)) "true"))
         (unknown (if minimum 0 -1)))
    (cond
      ((and (= (tag p) "\"") (= (eu-text p) "null")
            (= (eu-text (at (at x 8) 2)) "false")) 0)
      ((or (not (found a)) (= (get a 1) "?")) unknown)
      (else
       (let ((n (pos (at (at a 0) 0))) (offset (pos (at a 1))))
         (if (and (>= offset 0) (>= n offset)) (- n offset) unknown))))))

; Keep host metadata indexed by original physical line, including
; multiline landing pads and switches. Prefix calls after reattachment.
(defun eu-instrument ((symbols node) (records node) (f node) (slots node) (sites node) (lines node) (runtime node) (native bool)) unit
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
           (guards (eu-guards symbols records f slots s)))
      (when (and native (= (eu-callee x) "@llvm.objectsize.i64.p0"))
        (let ((slot (eu-slot f (at s 1))))
          (require (and (= (eu-ty (at slot 0)) "i64")
                        (begins (get lines (pos site)) (cat3 "  " (eu-text (at slot 1)) " = call ")))
                   "unit: unsupported objectsize result")
          (set-tag! lines "changed")
          (set-at! lines (pos site) (node (cat4 "  " (eu-text (at slot 1)) " = add i64 0, "
                                         (decimal (eu-object-size symbols slots x)))))))
      (when (or capacity plain shadow (> (size guards) 0))
        (let* ((text (get lines (pos site)))
               ; Snapshot the updated count before the caller can reuse
               ; or overwrite its slot. The width is the final argument.
               (old (if capacity
                      (cat4 text "\n  %lp.capacity." (get s 1)
                        (cat3 " = load i64, ptr " (eu-call-operand symbols f (at x 7)) ", align 1"))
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
                   ; XBARE_SYMBOL uses lispsym as a relative address origin
                   ; even for symbols allocated outside the built-in array.
                   (when (and (not (found (lookup runtime "symbols")))
                              (begins (get guards 0) "  call void @__lispect_span(ptr @lispsym, ")
                              (= (eu-stride records "%struct.Lisp_Symbol") 48))
                     (put runtime "symbols"))
                   (when (and (found guards) (not (found (lookup runtime (tag guards)))))
                     (put runtime (tag guards)))
                   (set-at! lines (pos site) (node (cat3 (join guards "\n") "\n" old)))))))))))

(defun eu-has-abi ((f node)) bool
  (and (= (head f) "native") (> (size f) 1) (> (size (at f 1)) 1)
       (= (head (at (at f 1) 1)) "abi")))
; The first n SSA slots are the authoritative parameter list. ABI notes
; only describe attributes and the optional variadic tail.
(defun eu-definition ((table node) (f node)) str
  (require (> (size f) 5) "unit: incomplete definition")
  (let* ((notes (at f 1)) (abi (at notes 1)) (fn (eu-text (at notes 0)))
         (ret (eu-ty (at f 2))) (n (eu-num (at f 3))) (slots (at f 4))
         (args (node "")) (sig (two fn (node ret) (node "fixed"))))
    (require (and (begins fn "@") (> (bytes fn) 1) (not (found (named-lookup table fn))))
             "unit: invalid or duplicate definition")
    (unless (= ret "void") (eu-type ret) (progn0))
    (require (and (>= n 0) (<= n (size slots))
                  (or (= (size abi) (+ 3 n))
                      (and (= (size abi) (+ 4 n)) (= (get abi (+ 3 n)) "variadic"))))
             "unit: definition argument count")
    (fold (i 0 n) (k 0)
      (let* ((slot (at slots i)) (ty (eu-type (eu-ty (at slot 0))))
             (attr (eu-text (at abi (+ 3 i)))) (name (eu-text (at slot 1))))
        (require (begins name "%") "unit: invalid parameter name")
        (put sig ty)
        (put args (cat4 ty " " (if (= attr "") "" (cat attr " ")) name)) 0))
    (when (> (size abi) (+ 3 n))
      (set-tag! (at sig 1) "variadic") (put args "..."))
    (let ((prefix (eu-text (at abi 1))) (suffix (eu-text (at abi 2))))
      (eu-set-convention sig prefix)
      (push! (at sig 0) f)
      (name-insert table sig)
      (cat4 "define " (if (= prefix "") "" (cat prefix " ")) ret
        (cat4 " " fn "(" (cat4 (join args ", ") ")" (if (= suffix "") "" (cat " " suffix)) " {\n"))))))
(defun eu-checked-body ((header str) (signatures node) (records node) (fn node) (runtime node)) node
  (eu-checked-lines header signatures records fn runtime (missing) true))
(defun eu-checked-lines ((header str) (signatures node) (records node) (fn node) (runtime node) (audit node) (native bool)) node
  (require (and (= (head fn) "native") (> (size fn) 5)) "unit: expected native function")
  (let* ((cursor (one "active" (node ""))) (f (copy fn)) (incoming (node "")) (ends (node "")) (sites (node "")) (out (node "")) (next (iv-num (eu-num (at f 3)))))
    (set-at! f 4 (ir-slots fn cursor))
    (require (and (>= (pos next) 0) (<= (pos next) (size (at f 4)))) "unit: argument count")
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)) (row (node "")))
        (require (and (= (head b) "block") (> (size b) 3) (group? (at b 2))) "unit: malformed block")
        (each (at b 2) (lambda ((p node)) unit (push! row (node ""))))
        (push! incoming row) 0))
    (fold (i 5 (size f)) (k 0)
      (let ((b (at f i)))
        (ir-position cursor i (size b))
        (put ends (eu-term f incoming (eu-text (at b 1)) (at b (- (size b) 1)))) 0))
    (fold (i 5 (size f)) (k 0)
      (let* ((b (at f i)) (row (at incoming (- i 5))))
        (ir-position cursor i 2)
        (eu-emit-lines out (cat (eu-text (at b 1)) ":"))
        (fold (j 0 (size row)) (z 0)
          (let ((slot (eu-define f next (at (at b 2) j))) (values (at row j)))
            (require (> (size values) 0) "unit: block parameter without incoming values")
            (push! sites (one (decimal (size out)) (two "(" (node "phi") (at (at b 2) j))))
            (eu-emit-lines out (cat4 "  " (eu-text (at slot 1)) " = phi "
                           (cat3 (eu-type (eu-ty (at slot 0))) " " (join values ", ")))) 0))
        (fold (j 3 (- (size b) 1)) (z 0)
          (ir-position cursor i j)
          (push! sites (one (decimal (size out)) (at b j)))
          (eu-emit-lines out (cat "  " (eu-statement records signatures f next (at b j)))) 0)
        (let ((term (at b (- (size b) 1))))
          (when (= (head term) "try")
            (ir-position cursor i (- (size b) 1))
            (let* ((call (at term 1)) (rhs (at call (- (size call) 1)))
                   (lhs (if (= (head call) "bind")
                            (eu-define f next (at call 1)) (missing)))
                   (ty (if (found lhs) (eu-ty (at lhs 0)) "void"))
                   (text (eu-call signatures f ty rhs)))
              (push! sites (one (decimal (size out)) call))
              (require (begins text "call ") "unit: invalid exceptional call")
              (eu-emit-lines out (cat4 "  " (if (found lhs) (cat (eu-text (at lhs 1)) " = ") "")
                         "invoke " (slice text 5 (bytes text))))))
          (eu-emit-lines out (if (= (head term) "try") (get ends (- i 5)) (cat "  " (get ends (- i 5))))) 0)))
    (set-tag! cursor "")
    (require (= (pos next) (size (at f 4))) "unit: undefined register")
    ; Attach host annotations after all edges have been rebuilt. The
    ; ABI envelope contains declarations, globals and metadata only.
    (let ((notes (at f 1)))
      (fold (i (if (= header "") 1 2) (size notes)) (k -1)
        (let* ((note (at notes i)) (line0 (integer (head note))))
          (require (and (> line0 k) (< line0 (size out))) "unit: metadata outside function")
          (set-at! out line0 (node (cat (get out line0) (eu-text (at note 1)))))
          line0))
      ; Compare source instructions before any guard or shadow slot
      ; insertion. Auditing never changes which checks run.
      (when (found audit) (put audit header) (put audit (join out "\n")) (put audit "\n}"))
      (eu-instrument signatures records f (eu-memory signatures records f) sites out runtime native)
      out)))
(defun ir-function ((emit bool) (header str) (signatures node) (records node) (fn node) (runtime node) (audit node)) unit
  (let ((body (eu-checked-lines header signatures records fn runtime audit false)))
    (when emit
      (write header) (print (join body "\n"))
      (unless (= header "") (write "}")))))

(defun eu-report-layouts ((records node)) unit
  (each records (lambda ((decl node)) unit
    (let ((layout (eu-layout records (tag decl) 0)) (row (node "")))
      (when (found layout)
        (put row (tag decl)) (put row (tag layout)) (put row (get layout 0))
        (fold (i 1 (size layout)) (k 0) (put row (get (at layout i) 0)) 0)
        (print (join row " ")))))))

(defun eu-helper-text ((runtime node)) str
  (let ((parts (node "")))
    (put parts (eu-runtime (found (lookup runtime "symbols"))))
    (when (= (tag runtime) "tag") (put parts (eu-tag-check)))
    (each (read-all "pattern16 pattern32 pattern64") (lambda ((name node)) unit
      (when (found (lookup runtime (tag name))) (put parts (eu-pattern-check (tag name))))))
    (when (found (lookup runtime "drop")) (put parts (eu-nullable-drop)))
    (when (found (lookup runtime "callee")) (put parts (eu-callee-check)))
    (join parts "")))
(defun eu-helpers ((runtime node)) unit (write (eu-helper-text runtime)))
(defun ir-module ((forms node) (records node) (emit bool)) bool
  (ir-lower forms records emit (missing)))
(defun ir-lower ((forms node) (records node) (emit bool) (audit node)) bool
  (let* ((runtime (node "")) (last-native (iv-num -1)) (headers (node ""))
         (n (fold (i 0 (size forms)) (k 0)
              (let ((f (at forms i)))
                (when (= (head f) "native") (move last-native i))
                (if (or (= (head f) "extern") (= (head f) "global") (eu-has-abi f)) (+ 1 k) k))))
         (signatures (if (> n 0) (name-table n) (node ""))))
    (fold (i 0 (size forms)) (k 0)
      (let ((f (at forms i)))
        (when (= (head f) "extern") (set-at! forms i (eu-extern signatures f)))
        (when (= (head f) "global") (eu-register-global signatures records f))
        (put headers (if (eu-has-abi f) (eu-definition signatures f) "")) 0))
    ; Resolve forward data and function references after collecting every symbol.
    (fold (i 0 (size forms)) (k 0)
      (let ((f (at forms i)))
        (when (= (head f) "global") (set-at! forms i (eu-global signatures records f))) 0))
    (fold (i 0 (size forms)) (k 0)
      (let ((f (at forms i)))
        (if (= (head f) "linkage")
          (progn
            (arity f 1)
            ; ThinLTO summaries must remain at the end of the module.
            (let ((text (eu-text (at f 1))))
              (when (found audit) (put audit text))
              (when emit
                (if (and (found runtime) (= i (+ 1 (pos last-native))) (= (get headers (- i 1)) ""))
                (progn
                  (require (begins text "}") "unit: missing function trailer")
                  (write "}") (eu-helpers runtime)
                  (write (slice text 1 (bytes text))))
                (write text)))))
          (progn
            (ir-function emit (get headers i) signatures records f runtime audit)
            (when (and emit (found runtime) (= i (pos last-native)) (/= (get headers i) ""))
              (eu-helpers runtime)))) 0))
    (found runtime)))

(defun eu-record ((records node) (f node)) node
  (require (>= (size f) 3) "unit: incomplete record")
  (let* ((name (eu-text (at f 1))) (kind (get f 2)) (fields (node kind)))
    (require (and (begins name "%") (> (bytes name) 1)
                  (not (found (lookup records name)))) "unit: invalid or duplicate record")
    (require (if (= kind "opaque") (= (size f) 3)
                 (and (or (= kind "natural") (= kind "packed")) (> (size f) 3)))
             "unit: invalid record layout")
    (fold (i 3 (size f)) (k 0)
      (put fields (eu-type (eu-ty (at f i)))) 0)
    (push! records (one name fields))
    (let ((body (cond ((= kind "opaque") "opaque")
                      ((= kind "packed") (cat3 "<{ " (join fields ", ") " }>"))
                      (else (cat3 "{ " (join fields ", ") " }")))))
      (two "(" (node "linkage") (one "\"" (node (cat4 name " = type " body "\n")))))))
(defun eu-note-text ((x node)) str
  (let ((s (eu-text x)))
    (require (fold (i 0 (bytes s)) (ok true)
               (let ((b (byte-at s i))) (and ok (/= b 10) (/= b 13))))
             "unit: multiline module attribute")
    s))
(defun eu-note-line ((f node) (records node) (ids node) (refs node)) str
  (let ((op (head f)))
    (cond
      ((= op "newline") (arity f 0) "")
      ((= op "comment") (arity f 1) (cat ";" (eu-note-text (at f 1))))
      ((or (= op "source-file") (= op "data-layout") (= op "target-triple"))
       (arity f 1)
       (require (not (found (named-lookup ids op))) "unit: duplicate module directive")
       (name-insert ids (node op))
       (let ((s (eu-note-text (at f 1))))
         (when (and (= op "data-layout")
                    (= s "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"))
           (set-tag! records "arm64"))
         (cat4 (cond ((= op "source-file") "source_filename")
                     ((= op "data-layout") "target datalayout") (else "target triple"))
               " = \"" s "\"")))
      ((= op "attributes")
       (require (> (size f) 2) "unit: missing attributes")
       (let ((key (cat "#" (li-natural (get f 1)))) (parts (node "")))
         (require (not (found (named-lookup ids key))) "unit: duplicate attribute set")
         (name-insert ids (node key))
         (fold (i 2 (size f)) (k 0) (put parts (eu-note-text (at f i))) 0)
         (cat4 "attributes " key " = { " (cat (join parts " ") " }"))))
      ((= op "metadata")
       (require (and (>= (size f) 3) (or (= (get f 2) "shared") (= (get f 2) "distinct")))
                "unit: invalid metadata kind")
       (let ((key (cat "!" (eu-note-text (at f 1)))) (parts (node "")))
         (require (not (found (named-lookup ids key))) "unit: duplicate metadata")
         (name-insert ids (node key))
         (fold (i 3 (size f)) (k 0)
           (if (= (get f i) "\"") (put parts (eu-note-text (at f i)))
             (let ((ref (cat "!" (li-natural (get f i)))))
               (put refs ref) (put parts ref))) 0)
         (cat4 key (if (= (get f 2) "distinct") " = distinct !{" " = !{") (join parts ", ") "}")))
      ((= op "lto")
       (arity f 3)
       (let ((kind (get f 2)) (key (cat "^" (li-natural (get f 1)))))
         (require (and (or (= kind "module") (= kind "gv") (= kind "blockcount"))
                       (not (found (named-lookup ids key)))) "unit: invalid LTO summary")
         (name-insert ids (node key))
         (cat4 key " = " kind (cat ": " (eu-note-text (at f 3))))))
      (else (error (cat "unit: unexpected module form " op)) ""))))
(defun eu-notes ((forms node) (records node)) unit
  (let ((ids (name-table (size forms))) (refs (node "")))
    (arity (at forms 0) 1)
    (require (= (get (at forms 0) 1) "1") "unit: unknown native module version")
    (set-at! forms 0 (two "(" (node "linkage") (one "\"" (node ""))))
    (fold (i 1 (size forms)) (k 0)
      (let* ((f (at forms i)) (op (head f)))
        (cond
          ((= op "native") (require (eu-has-abi f) "unit: missing function ABI"))
          ((or (= op "record") (= op "extern") (= op "global")) (progn0))
          (else (set-at! forms i (two "(" (node "linkage")
                  (one "\"" (node (cat (eu-note-line f records ids refs) "\n"))))))) 0))
    (each refs (lambda ((ref node)) unit
      (unless (found (named-lookup ids (tag ref))) (error (cat "unit: unknown metadata " (tag ref))))))))
(defun ir-prepare ((forms node)) node
  (let ((records (if (and (> (size forms) 0) (= (head (at forms 0)) "linkage"))
                      (eu-records (eu-text (at (at forms 0) 1))) (node ""))))
    (when (and (> (size forms) 0) (= (head (at forms 0)) "native-module"))
      (eu-notes forms records))
    (fold (i 0 (size forms)) (seen false)
      (let ((f (at forms i)))
        (when (= (head f) "record")
          (require (not seen) "unit: record after function")
          (set-at! forms i (eu-record records f)))
        (or seen (= (head f) "native"))))
    records))


; Prepare a private module table: ABI lowering replaces top-level records.
; Keep the original typed trees available for another backend.
(defun ir-check ((forms node)) bool
  (require (and (> (size forms) 0) (= (head (at forms 0)) "native-module"))
           "unit: expected native-module")
  (let* ((work (copy forms)) (records (ir-prepare work)))
    (ir-module work records false)))

; Canonicalize scalar arithmetic as soon as a function has passed the
; import checks. Preserve SSA numbering, block edges and all effects.
; Only unflagged wrapping operations qualify: exact, nuw and nsw carry
; additional requirements. Metadata stays attached to the same result.
(defun ir-immediate ((v node)) bool
  (and (= (tag v) "\"") (integer? (eu-text v))
       (= (decimal (integer (eu-text v))) (eu-text v))))
(defun ir-immediate-node ((v i64)) node (one "\"" (node (decimal v))))
(defun ir-scale-log ((n i64)) i64
  (if (= n 1) 0 (+ 1 (ir-scale-log (shr n 1)))))
(defun ir-combine ((op str) (a i64) (b i64)) i64
  (cond ((= op "and") (logand a b)) ((= op "or") (logior a b))
        ((= op "xor") (logxor a b)) ((= op "mul") (* a b))
        (else (+ a b))))
(defun ir-canonical-binary ((rhs node) (ty str) (prev node)) bool
  (let* ((op (get rhs 1)) (value (integer (eu-text (at rhs 4))))
         (mask (if (= ty "i32") 4294967295 -1))
         (n (logand value mask)))
    (cond
      ((and (or (= op "udiv") (= op "urem") (= op "mul"))
            (> n 1) (= (logand n (- n 1)) 0))
       (set-at! rhs 1 (node (cond ((= op "udiv") "lshr") ((= op "urem") "and") (else "shl"))))
       (set-at! rhs 4 (ir-immediate-node (if (= op "urem") (- n 1) (ir-scale-log n)))) true)
      ((and (found prev) (= (get prev 1) (get rhs 3))
            (or (= op "and") (= op "or") (= op "xor") (= op "mul") (= op "add"))
            (= op (get (at prev 2) 1)))
       (let ((first (at prev 2)))
         (set-at! rhs 3 (at first 3))
         (set-at! rhs 4 (ir-immediate-node (logand mask (ir-combine op (integer (eu-text (at first 4))) n))))
         true))
      (else false))))
(defun ir-entry-simplify ((fn node)) bool
  (let ((types (at fn 4)) (changed (node "")))
    (fold (i 5 (size fn)) (k 0)
      (let ((block (at fn i)))
        (fold (j 3 (- (size block) 1)) (prev (missing))
          (let ((s (at block j)))
            (if (and (= (head s) "bind") (= (head (at s 2)) "binary")
                     (= (eu-text (at (at s 2) 2)) "") (ir-immediate (at (at s 2) 4)))
              (let ((ty (eu-ty (at (at types (eu-num (at s 1))) 0))))
                (if (or (= ty "i32") (= ty "i64"))
                  (progn
                    (when (ir-canonical-binary (at s 2) ty prev) (set-tag! changed "yes"))
                    (share s))
                  (missing)))
              (missing))))) 0)
    (found changed)))

; Bridge checked SSA into Lispect's native arithmetic optimizer. An SSA
; input is a typed value, never a Lisp object, address or memory access.
; Retain the original statement order at all non-total operations. Only
; the low bits of +, -, *, AND, OR and XOR survive i32 truncation, so the
; same i64 graph is valid for homogeneous wrapping i32 chains.
(defun ir-ao-op ((op str)) str
  (cond ((= op "add") "+") ((= op "sub") "-") ((= op "mul") "*")
        ((= op "and") "logand") ((= op "or") "logior") ((= op "xor") "logxor")
        (else "")))
(defun ir-ao-count ((uses node) (x node)) unit
  (cond
    ((or (= (tag x) "\"") (= (head x) "global-at")) (progn0))
    ((group? x)
     (if (= (head x) "bind") (ir-ao-count uses (at x 2))
       (each x (lambda ((v node)) unit (ir-ao-count uses v)))))
    ((integer? (tag x))
     (let ((id (pos x))) (when (and (>= id 0) (< id (size uses))) (tick (at uses id)))))
    (else (progn0))))
(defun ir-ao-input ((x node) (ty str)) bool
  (or (integer? (tag x))
      (and (= (tag x) "\"") (integer? (eu-text x))
           (let ((v (integer (eu-text x))))
             (and (= (decimal v) (eu-text x))
                  (or (= ty "i64") (and (>= v -2147483648) (< v 4294967296))))))))
; The low word is identical for every defined nsw/nuw result. Select
; these only within an already checked chain. Series reduction below
; keeps its stronger wrapping-only precondition.
(defun ir-ao-flags ((x node)) bool
  (let ((flags (eu-text (at x 2))) (op (get x 1)))
    (or (= flags "")
        (and (or (= op "mul") (= op "add") (= op "sub"))
             (or (= flags "nsw ") (= flags "nuw ") (= flags "nuw nsw "))))))
(defun ir-ao-eligible ((types node) (s node)) bool
  (and (= (head s) "bind") (= (head (at s 2)) "binary")
       (let* ((x (at s 2)) (ty (eu-ty (at (at types (eu-num (at s 1))) 0))))
         (and (or (= ty "i64") (= ty "i32")) (ir-ao-flags x)
              (/= (ir-ao-op (get x 1)) "")
              (ir-ao-input (at x 3) ty) (ir-ao-input (at x 4) ty)))))
(defun ir-ao-value ((c node) (v node) (prev str) (root node)) node
  (cond ((= (tag v) "\"") (ao-const c (integer (eu-text v))))
        ((= (tag v) prev) root)
        (else (ao-value c "ssa" (tag v) (node "")))))
(defun ir-ao-chain ((block node) (start i64) (end i64) (ty str)) unit
  (let* ((c (one "0" (node ""))) (seq-inputs (node "("))
         (root (fold (j start end) (v (missing))
                 (let* ((x (at (at block j) 2))
                        (prev (if (= j start) "" (get (at block (- j 1)) 1))))
                   (ao-bin c (ir-ao-op (get x 1))
                     (ir-ao-value c (at x 3) prev v) (ir-ao-value c (at x 4) prev v)))))
         (selected (ao-selected root (ir-bits ty)))
         (seq (ao-schedule selected false)))
    ; Keep the scalar scheduler out of the volatile SSA bank x0..x7.
    ; Remap its first seven temporaries to x8..x11 and x13..x15. The
    ; frame loader reserves x12. Leave wider checked sequences intact.
    (when (and (found seq) (fold (i 0 (size seq)) (fits true)
                          (let ((r (ao-reg (at seq i)))) (and fits (>= r 4) (<= r 10)))))
      (each seq (lambda ((v node)) unit
        (let ((r (ao-reg v))) (move (at v 2) (+ r (if (< r 8) 4 5))))))
      ; Preserve use multiplicity for the enclosing function's
      ; cross-block allocation even when the DAG interns its inputs.
      (when (= (tag selected) "ssa") (put seq-inputs (get selected 0)))
      (each seq (lambda ((v node)) unit
        (each (ao-args v) (lambda ((a node)) unit
          (when (= (tag a) "ssa") (put seq-inputs (get a 0)))))))
      (fold (j start (- end 1)) (k 0)
        (set-at! (at block j) 2 (one "(" (node "elided"))) 0)
      (set-at! (at block (- end 1)) 2
        (add (two "(" (node "ao-plan") seq-inputs) seq)))))
(defun ir-ao-optimize ((fn node)) unit
  (let* ((types (at fn 4)) (uses (fold (i 0 (size types)) (u (node "")) (add u (iv-num 0)))))
    (fold (i 5 (size fn)) (k 0)
      (let ((b (at fn i)))
        (fold (j 3 (size b)) (z 0) (ir-ao-count uses (at b j)) 0)) 0)
    (fold (i 5 (size fn)) (k 0)
      (let* ((b (at fn i)) (cursor (iv-num 3)) (stop (- (size b) 1)))
        (while (< (pos cursor) stop)
          (let* ((j (pos cursor)) (s (at b j)))
            (tick cursor)
            (when (ir-ao-eligible types s)
              (let ((ty (eu-ty (at (at types (eu-num (at s 1))) 0))))
                (while (and (< (pos cursor) stop) (< (- (pos cursor) j) 24)
                            (let* ((next (at b (pos cursor))) (prior (at b (- (pos cursor) 1)))
                                   (id (eu-num (at prior 1))))
                              (and (= (pos (at uses id)) 1) (ir-ao-eligible types next)
                                   (= ty (eu-ty (at (at types (eu-num (at next 1))) 0)))
                                   (or (= (get prior 1) (get (at next 2) 3))
                                       (= (get prior 1) (get (at next 2) 4))))))
                  (tick cursor))
                (when (> (- (pos cursor) j) 1) (ir-ao-chain b j (pos cursor) ty)))))) 0))
    (progn0)))
(defun ir-ao-emit ((o node) (x node) (ty str) (load (fn (i64 node) unit))) i64
  (let ((seq (at x 2)))
    (each seq (lambda ((v node)) unit
      (if (= (tag v) "ssa") (funcall load (ao-reg v) (at v 0))
        (ao-scalar-width o v (ir-bits ty)))))
    (ao-reg (at seq (- (size seq) 1)))))

; Recognize a full typed fold, including its zero-trip edge. The
; shared selector requires one positive carry and a polynomial of
; degree at most three in the index. Never speculate a load, call or guard.
(defun ir-series-bound ((v node) (n i64)) bool
  (if (integer? (tag v)) (and (>= (pos v) 0) (< (pos v) n))
    (ir-ao-input v "i64")))
(defun ir-series-operand ((c node) (values node) (v node)) node
  (if (integer? (tag v)) (at values (eu-num v))
    (ao-const c (integer (eu-text v)))))
(defun ir-series-graph ((fn node) (start node) (limit node) (body node)) node
  (let* ((params (at (at fn 6) 2)) (index (at params 0)) (carry (at params 1))
         (end (at body (- (size body) 1))) (types (at fn 4))
         (values (fold (j 0 (size types)) (vs (node "")) (add vs (missing))))
         (c (one "0" (node ""))) (valid (iv-num 1)))
    (set-at! values (pos index) (ao-value c "index" "" (node "")))
    (set-at! values (pos carry) (ao-value c "carry" "" (node "")))
    (fold (j 3 (- (size body) 1)) (k 0)
      (let ((s (at body j)))
        (if (and (ir-ao-eligible types s) (= (eu-text (at (at s 2) 2)) "")
                 (= (eu-ty (at (at types (eu-num (at s 1))) 0)) "i64"))
          (let* ((x (at s 2)) (a (ir-series-operand c values (at x 3)))
                 (b (ir-series-operand c values (at x 4))))
            (if (and (found a) (found b))
              (set-at! values (eu-num (at s 1)) (ao-bin c (ir-ao-op (get x 1)) a b))
              (move valid 0)))
          (move valid 0))) 0)
    (if (and (= (pos valid) 1) (= (head end) "jump") (= (size (at end 1)) 3)
             (= (get (at end 1) 0) "1") (integer? (get (at end 1) 1)) (integer? (get (at end 1) 2)))
      (let* ((inc (at values (eu-num (at (at end 1) 1))))
             (root (at values (eu-num (at (at end 1) 2)))))
        (if (and (= (tag inc) "+") (= (tag (ao-arg inc 0)) "index")
                 (ao-is (ao-arg inc 1) 1) (found root))
          (let* ((seq (ao-schedule root false)) (degree (ao-series-degree seq root)))
            (if (>= degree 0)
              (let ((plan (add (two "series" (at start 1) limit) (at start 2))))
                (push! plan seq) (push! plan root) (push! plan (iv-num degree))
                (push! plan values) (add plan fn))
              (missing)))
          (missing)))
      (missing))))
(defun ir-series-plan ((fn node)) node
  (let* ((n (eu-num (at fn 3))) (types (at fn 4)) (abi (at (at fn 1) 1)))
    (if (and (= (size fn) 9) (= (eu-ty (at fn 2)) "i64") (<= n 8)
             (= (size abi) (+ n 3)) (<= (size types) 40)
             (fold (i 0 n) (ok true)
               (and ok (= (eu-ty (at (at types i) 0)) "i64") (= (eu-text (at abi (+ i 3))) "")))
             (= (size (at fn 5)) 4) (= (size (at fn 6)) 5) (= (size (at fn 8)) 4)
             (= (size (at (at fn 6) 2)) 2) (= (size (at (at fn 7) 2)) 0)
             (= (size (at (at fn 8) 2)) 0))
      (let* ((entry (at (at fn 5) 3)) (h (at fn 6)) (test (at h 3))
             (term (at h 4)) (ret (at (at fn 8) 3)))
        (if (and (= (head entry) "jump") (= (get (at entry 1) 0) "1")
                 (ir-series-bound (at (at entry 1) 1) n) (ir-series-bound (at (at entry 1) 2) n)
                 (= (head test) "bind") (= (head (at test 2)) "compare")
                 (= (get (at test 2) 1) "icmp") (= (eu-text (at (at test 2) 2)) "slt")
                 (= (eu-ty (at (at test 2) 3)) "i64") (= (get (at test 2) 4) (get (at h 2) 0))
                 (ir-series-bound (at (at test 2) 5) n)
                 (= (head term) "branch") (= (get term 1) (get test 1))
                 (= (get (at term 2) 0) "2") (= (get (at term 3) 0) "3")
                 (= (head ret) "return") (= (get ret 1) (get (at h 2) 1)))
          (ir-series-graph fn (at entry 1) (at (at test 2) 5) (at fn 7))
          (missing)))
      (missing))))
; Validate the actual SSA edges using the definition map retained by
; extraction. A numeric slot must refer to that very value. A quoted
; constant instead supplies its own bits, even if the spellings match.
(defun ir-series-child ((values node) (input node) (v node)) bool
  (if (= (tag input) "\"") (and (= (tag v) "imm") (= (get v 0) (eu-text input)))
    (and (integer? (tag input)) (same-node? v (at values (pos input))))))
(defun ir-series-literal ((values node) (x node)) node
  (if (= (tag x) "\"") (node (eu-text x))
    (let ((v (at values (pos x)))) (if (= (tag v) "imm") (at v 0) (missing)))))
(defun ir-series-edge ((values node) (s node)) bool
  (let* ((v (at values (pos (at s 1)))) (rhs (at s 2)) (op (get rhs 1))
         (a (at rhs 3)) (b (at rhs 4))
         (l (ir-series-literal values a)) (r (ir-series-literal values b)))
    (and (iv-arity s "bind" 2) (iv-arity rhs "binary" 4) (= (eu-text (at rhs 2)) "")
         (cond
           ((and (found l) (found r))
            (let ((x (pos l)) (y (pos r)))
              (ao-is v (cond ((= op "mul") (* x y)) ((= op "add") (+ x y)) ((= op "sub") (- x y))
                             ((= op "and") (logand x y)) ((= op "or") (logior x y)) (else (logxor x y))))))
           ((or (and (= op "mul") (= (tag l) "1")) (and (= op "add") (= (tag l) "0")))
            (ir-series-child values b v))
           ((or (and (= op "mul") (= (tag r) "1"))
                (and (= (tag r) "0") (or (= op "add") (= op "sub") (= op "or") (= op "xor"))))
            (ir-series-child values a v))
           (else
             (and (= (tag v) (ir-ao-op op)) (= (size (ao-args v)) 2)
                  (ir-series-child values a (ao-arg v 0)) (ir-series-child values b (ao-arg v 1))))))))
(defun ir-series-audit ((fn node) (plan node)) unit
  (let* ((h (at fn 6)) (test (at h 3)) (cond0 (at test 2)) (branch0 (at h 4))
         (start (at (at (at fn 5) 3) 1)) (body (at fn 7)) (args (at h 2))
         (types (at fn 4)) (values (at plan 6)) (ret (at (at fn 8) 3))
         (back (at (at body (- (size body) 1)) 1))
         (next (at values (pos (at back 1)))) (idx (at values (pos (at args 0)))))
    (require
      (and (same-node? (at plan 7) fn) (= (size fn) 9) (= (get fn 2) "i64")
           (same-node? (at plan 0) (at start 1)) (same-node? (at plan 2) (at start 2))
           (same-node? (at plan 1) (at cond0 5))
           (= (size (at fn 5)) 4) (= (size h) 5) (= (size (at fn 8)) 4)
           (= (head (at (at fn 5) 3)) "jump") (= (head start) "1")
           (= (head cond0) "compare") (= (get cond0 1) "icmp")
           (= (eu-text (at cond0 2)) "slt") (= (get cond0 3) "i64")
           (= (get cond0 4) (get args 0)) (= (head branch0) "branch") (= (get branch0 1) (get test 1))
           (= (head (at branch0 2)) "2") (= (head (at branch0 3)) "3")
           (= (tag idx) "index") (= (tag (at values (pos (at args 1)))) "carry")
           (= (head (at body (- (size body) 1))) "jump") (= (head back) "1")
           (= (tag next) "+") (same-node? idx (ao-arg next 0)) (ao-is (ao-arg next 1) 1)
           (same-node? (at plan 4) (at values (pos (at back 2))))
           (= (head ret) "return") (= (get ret 1) (get args 1))
           (fold (i 3 (- (size body) 1)) (ok true)
             (let ((s (at body i)))
               (and ok (= (get (at types (pos (at s 1))) 0) "i64") (ir-series-edge values s)))))
      "E_TRANSLATION: series no longer describes its checked CFG")))
(defun ir-series-select ((fn node) (policy node) (path str)) node
  (let ((plan (ir-series-plan fn)))
    (if (not (ag-active policy)) plan
      (let* ((record (if (found plan) (ag-region policy fn (at plan 3) (at plan 4) (pos (at plan 5)))
                          (ag-region policy fn (missing) (missing) -1)))
             (where (cat3 "function-" (decimal (size (at policy 2))) "/cfg")))
        (when (found policy) (ag-report policy where path record))
        (if (= (get record 5) "series") (add plan record) (missing))))))
(defun ir-series-emit ((o node) (fn node) (plan node)) unit
  (when (> (size plan) 8)
    (ir-series-audit fn plan)
    (ag-check (at plan 8) fn (at plan 3) (at plan 4) (pos (at plan 5))))
  ; Stage the three inputs before touching the incoming argument bank.
  (fold (i 0 3) (k 0)
    (let ((v (at plan i)))
      (unless (= (tag v) (decimal i))
        (if (integer? (tag v)) (ao-rr o 2852126720 (+ i 9) 31 (pos v))
          (ao-literal o (+ i 9) (integer (eu-text v)))))) 0)
  (fold (i 0 3) (k 0)
    (unless (= (get plan i) (decimal i)) (ao-rr o 2852126720 i 31 (+ 9 i))) 0)
  (arm-word o 3942711327)
  (let ((empty (arm-hole o)))
    (ao-series o (at plan 3) (at plan 4) (pos (at plan 5))
               (and (> (size plan) 8) (ag-bounded (at plan 8))))
    (ao-jump o empty (arm-pc o) 1409286154))
  (ao-rr o 2852126720 0 31 2)
  (arm-word o 3596551104))
