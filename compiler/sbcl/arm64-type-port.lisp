; SBCL 2.6.11 src/compiler/{type-vop-macros,generic/type-vops,arm64/type-vops}.lisp.
; Derived from CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; Resolve the source's read-time constants against the same target table as --tags.
(defun ep-code ((tags node) (name str)) node
  (let ((entry (lookup tags name)))
    (require (found entry) (cat "unknown SBCL type code " name))
    (at entry 0)))
(defun ep-code-range ((tags node) (first str) (last str)) node
  (let* ((lo (pos (ep-code tags (cat first "-widetag"))))
         (hi (pos (ep-code tags (cat last "-widetag")))))
    (fold (i lo (+ hi 1)) (xs (node "("))
      (if (= (rem (- i lo) 4) 0) (add xs (iv-num i)) xs))))
(defun ep-type-codes ((tags node) (spec node)) node
  (let ((name (tag spec)))
    (cond ((= name "#.+simple-rank-1-array-widetags+") (ep-code-range tags "simple-array-nil" "simple-character-string"))
          ((= name "#.+simple-array-widetags+") (ep-code-range tags "simple-array" "simple-character-string"))
          ((= name "#.+vector-widetags+") (ep-code-range tags "simple-array-nil" "complex-vector"))
          ((= name "#.+array-widetags+") (ep-code-range tags "simple-array" "complex-array"))
          ((= name "#.+string-widetags+") (ep-code-range tags "simple-base-string" "complex-character-string"))
          ((= name "#.fixnum-lowtags") (one "(" (iv-num 0)))
          (else
           (require (= name "(") (cat "unexpected type list " name))
           (let ((out (node "(")) (omit (iv-num 0)))
             (each spec (lambda ((x node)) unit
               (cond ((= (pos omit) 1) (move omit 0))
                     ((= (tag x) "#+long-float") (move omit 1))
                     ((or (= (tag x) ".") (= (tag x) "#+sb-unicode")) (progn0))
                     ((= (tag x) "#.fixnum-lowtags") (push! out (iv-num 0)))
                     (else (push! out (ep-code tags (tag x)))))))
             out)))))
(defun ep-predicate ((rows node) (name str) (codes node)) unit
  (let ((wide (fold (i 0 (size codes)) (w false) (or w (> (pos (at codes i)) 16)))))
    (require (> (size codes) 0) (cat "empty type predicate " name))
    (put rows (cat3 "(" (cat3 name (if wide " 7 " " 4 ") (ep-list-text codes)) ")"))))
(defun ep-predicate-forms ((tags node) (rows node) (forms node)) unit
  (let ((omit (iv-num 0)))
    (each forms (lambda ((x node)) unit
      (cond ((begins (tag x) "#+") (move omit (if (sc-vm-feature (tag x)) 0 1)))
            ((= (pos omit) 1) (move omit 0))
            (else
             (require (and (= (head x) "define-type-vop") (= (size x) 3)) "unexpected predicate")
             (ep-predicate rows (get x 1) (ep-type-codes tags (at x 2)))))))))
(defun ep-predicates ((tags node) (src str) (saetps node)) node
  (let* ((rows (node "rows")) (start (cc-find src "(define-type-vop unbound-marker-p" 0))
         (macro0 (cc-find src "(macrolet" start))
         (resume (cc-find src "(define-type-vop simple-rank-1-array-*-p" macro0))
         (simple (ep-type-codes tags (node "#.+simple-rank-1-array-widetags+"))))
    (ep-predicate-forms tags rows (read-all (slice src start macro0)))
    (each saetps (lambda ((row node)) unit
      (let ((code (at row 1)))
        (require (and (>= (pos code) (pos (at simple 0))) (<= (pos code) (pos (at simple (- (size simple) 1)))))
                 "array code outside simple rank-one interval")
        (ep-predicate rows (cat (get row 0) "-p") (one "(" code)))))
    (ep-predicate-forms tags rows (read-all (slice src resume (bytes src))))
    rows))
; Keep explicit backend overrides, using the inherited operand specifications
; and the overriding generator cost. POINTERP inherits CONSP's effective args.
(defun ep-type-header ((src str) (name str)) node
  (let ((p (iv-num 0)) (prefix (cat "(define-vop (" name)))
    (while (let ((i (cc-find src prefix (pos p))))
             (move p i)
             (not (delimiter (peek src (+ i (bytes prefix))))))
      (move p (+ 1 (pos p))))
    (ep-vop-header src p)))
(defun ep-effective-type ((src str) (base node) (name str)) node
  (let* ((header (ep-type-header src name)) (names (at header 1))
         (parent (cond ((= (size names) 1) (missing))
                       ((= (get names 1) "type-predicate") base)
                       (else (ep-effective-type src base (get names 1)))))
         (flat (two "(" (at header 0) names)))
    (fold (i 2 (size parent)) (k 0)
      (let ((item (at parent i)))
        (when (or (= (get item 0) ":temporary") (not (found (ep-vop-clause header (get item 0))))) (push! flat item))) k)
    (fold (i 2 (size header)) (k 0) (push! flat (at header i)) k)
    flat))
(defun ep-type-row ((rows node) (src str) (base node) (name str)) unit
  (ep-intrinsic rows (ep-effective-type src base name) (missing)))
(defun ep-structure-row ((rows node) (src str) (name str)) unit
  (let ((header (if (begins name "sb-c::")
                  (ep-vop-header src (iv-num (cc-find src (cat "(define-vop ()\n  (:translate " name) 0)))
                  (ep-type-header src name))))
    ; The Lispect allocator reserves all candidate temporaries. USE/UNUSED
    ; choices depend on the layout, not the reader's shared #1= expressions.
    (fold (i 2 (size header)) (k 0)
      (let ((item (at header i)))
        (when (= (get item 0) ":temporary")
          (let ((spec (at item 1)))
            (when (and (> (size spec) 2) (= (get spec 2) ":unused-if"))
              (set-at! item 1 (two "(" (at spec 0) (at spec 1))))))) k)
    (ep-intrinsic rows header (missing))))
(defun ep-types ((root str)) unit
  (let* ((tags (sc-vm-rows root)) (generic (read-file (cat root "/compiler/generic/type-vops.lisp")))
         (src (read-file (cat root "/compiler/arm64/type-vops.lisp")))
         (macros (read-file (cat root "/compiler/type-vop-macros.lisp")))
         (arm (cc-find macros "#-(or x86 x86-64)" 0))
         (base (read-one macros (iv-num (cc-find macros "(define-vop (type-predicate)" arm)) 0))
         (saetps (ep-saetps root tags)) (preds (ep-predicates tags generic saetps)) (rows (node "rows")))
    (each (read-all "fixnump fixnump/signed fixnump/unsigned single-float-p non-null-symbol-p symbolp consp pointerp keywordp load-other-pointer-widetag test-widetag signed-byte-64-p signed-byte-64-p/unsigned unsigned-byte-64-p
                    fixnump/s128 signed-byte-64-p/s128 unsigned-byte-64-p/s128 unsigned-byte-x-p >-integer-fixnum <-integer-fixnum >-fixnum-integer <-fixnum-integer <=-integer-fixnum >=-integer-fixnum <=-fixnum-integer >=-fixnum-integer load-instance-layout get-layout-id
                    signed-byte-64-p-move-to-word unsigned-byte-64-p-move-to-word un/signed-byte-64-p-move-to-word") (lambda ((item node)) unit (ep-type-row rows src base (tag item))))
    (each (read-all "sb-c::%structure-is-a sb-c::structure-typep structure-typep* test-layout-id")
      (lambda ((name node)) unit (ep-structure-row rows src (tag name))))
    (ep-type-row rows (slice macros arm (bytes macros)) base "%other-pointer-subtype-p")
    (require (and (= (size preds) 67) (= (size rows) 36)) "unexpected target predicate count")
    (print "; Generated by Lispect from SBCL 2.6.11 src/compiler/{generic,arm64}/type-vops.lisp and type-vop-macros.lisp.")
    (print "; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.")
    (print "; Specialized element table from src/compiler/generic/vm-array.lisp.")
    (print "(defun s64-saetps () node")
    (let ((specs (node "specs")))
      (each saetps (lambda ((row node)) unit (put specs (ep-list-text row))))
      (print (cat3 "  (read-all \"" (join specs "\n             ") "\"))")))
    (ep-move-ifs root)
    (ep-generic-vops root tags)
    (print "(defun s64-type-base () node")
    (print (cat3 "  (at (read-all \"" (ep-list-text base) "\") 0))"))
    (print "(defun s64-predicates () node")
    (print (cat3 "  (read-all \"" (join preds "\n             ") "\"))"))
    (print "(defun s64-type-vops () node")
    (print (cat3 "  (read-all \"" (join rows "\n             ") "\"))"))))

; src/compiler/generic/vm-array.lisp. Read the specialized element table
; in its declared order. Keep element width separate from storage width.
(defun ep-saetp ((tags node) (form node)) node
  (let* ((spec (at form 0)) (idx (if (= (get form 1) "#c") 3 2))
         (bits (if (= (get form idx) "#.n-word-bits") (iv-num 64) (at form idx)))
         (name (get form (+ idx 1))) (code (ep-code tags (cat name "-widetag")))
         (row (add (add (two "(" (node name) code) bits) spec)))
    (when (and (= (size spec) 2) (= (get spec 1) "#.n-positive-fixnum-bits"))
      (set-at! spec 1 (iv-num 62)))
    (push! row (iv-num 0)) (push! row (node "nil")) (push! row (node "nil"))
    (fold (i (+ idx 2) (size form)) (key true)
      (when key
        (let ((option (get form i)) (v (at form (+ i 1))))
          (cond ((= option ":n-pad-elements") (set-at! row 4 v))
                ((= option ":complex-typecode") (set-at! row 5 (ep-code tags (slice (tag v) 2 (bytes (tag v))))))
                ((= option ":fixnum-p") (set-at! row 6 v))
                (else (error (cat "unknown SAETP option " option))))))
      (not key))
    row))
(defun ep-saetps ((root str) (tags node)) node
  (let* ((src (read-file (cat root "/compiler/generic/vm-array.lisp")))
         (at0 (cc-find src "(define-load-time-global *specialized-array-element-type-properties*" 0))
         (posn (cc-find src "`(" (cc-find src "(hash-cons" at0)))
         (entries (read-one src (iv-num (+ posn 1)) 0)) (skip0 (iv-num 0)) (rows (node "rows")))
    (each entries (lambda ((entry node)) unit
      (cond ((= (tag entry) "#+long-float") (move skip0 1))
            ((or (begins (tag entry) "#+") (begins (tag entry) "#-"))
             (move skip0 (if (sc-vm-feature (tag entry)) 0 1)))
            ((= (pos skip0) 1) (move skip0 0))
            (else (push! rows (ep-saetp tags entry))))))
    (require (= (size rows) 25) "expected 25 ARM64 specialized element types")
    rows))

; src/compiler/arm64/{move,pred}.lisp. Without a conditional SC guard
; the allocator must first materialize that operand in a register.
(defun ep-register-only ((header node)) unit
  (let ((args (ep-vop-clause header ":args")))
    (fold (i 1 (size args)) (k 0)
      (let ((spec (at args i)))
        (when (and (> (size spec) 2) (= (get spec 1) ":scs"))
          (let ((classes (at spec 2)) (out (node "(")))
            (each classes (lambda ((sc node)) unit
              (when (and (/= (tag sc) "(") (/= (tag sc) "immediate")) (push! out sc))))
            (set-at! spec 2 out)))) k) (progn0)))
(defun ep-move-ifs ((root str)) unit
  (let* ((src (read-file (cat root "/compiler/arm64/pred.lisp"))) (rows (node "rows"))
         (move (read-file (cat root "/compiler/arm64/move.lisp")))
         (base (ep-type-header src "move-if")))
    (ep-intrinsic rows (ep-type-header move "move-conditional-result") (missing))
    (each (read-all "move-if/descriptor move-if/word move-if/double move-if/single") (lambda ((item node)) unit
      (let ((form (ep-effective-type src base (tag item))))
        (ep-register-only form)
        (ep-intrinsic rows form (missing)))))
    (each (read-all "move-if/char move-if/sap") (lambda ((item node)) unit
      (let* ((def (read-one src (iv-num (cc-find src (cat "(def-move-if " (tag item)) 0)) 0))
             (type (at def 2)) (scs (at def 3))
             (row (two "(" item (at (ep-vop-clause base ":generator") 1))))
        (push! row (ep-vop-clause base ":info"))
        (push! row (add (two "(" (node ":args") (add (two "(" (node "then") (node ":scs")) scs))
                        (add (two "(" (node "else") (node ":scs")) scs)))
        (push! row (add (two "(" (node ":arg-types") type) type))
        (push! row (two "(" (node ":results") (add (two "(" (node "res") (node ":scs")) scs)))
        (push! row (two "(" (node ":result-types") type))
        (put rows (ep-list-text row)))))
    (print "; Conditional result moves from src/compiler/arm64/{move,pred}.lisp.")
    (print "(defun s64-conditional-moves () node")
    (print (cat3 "  (read-all \"" (join rows "\n             ") "\"))"))))

; src/compiler/generic/generic-vops.lisp. The two mask variants
; inherit word moves, but have a leading constant width operand.
(defun ep-generic-vops ((root str) (tags node)) unit
  (let* ((src (read-file (cat root "/compiler/generic/generic-vops.lisp")))
         (rows (node "rows")))
    (ep-intrinsic rows (ep-type-header src "compute-old-nfp") (missing))
    (each (read-all "function-header-word instance-header-word") (lambda ((name node)) unit
      (let* ((decl (read-one src (iv-num (cc-find src (cat "(def " (tag name)) 0)) 0))
             (spec (at (read-all "(header 2 (:translate name) (:args (x :scs (descriptor-reg))) (:results (res :scs (unsigned-reg))) (:result-types unsigned-num))") 0)))
        (set-at! spec 0 name) (set-at! (at spec 2) 1 name)
        (push! spec (two "(" (node ":lowtag") (ep-code tags (get decl 2))))
        (put rows (ep-list-text spec)))))
    (each (read-all "sign-extend-word-move sign-extend-fixnum-move") (lambda ((name node)) unit
      (let* ((v (ep-type-header src (tag name))) (arg (at (ep-vop-clause v ":arg-types") 1))
             (width (at arg 1)) (bits (get width 1)))
        (require (and (= (get width 0) "eql") (or (= bits "#.n-word-bits") (= bits "#.sb-vm:n-fixnum-bits")))
                 "unsupported mask size")
        (set-at! width 1 (iv-num (if (= bits "#.n-word-bits") 64 63)))
        (push! v (two "(" (node ":generator") (at (ep-vop-clause v ":variant-cost") 1)))
        (ep-intrinsic rows v (missing)))))
    (each (read-all "touch-object alien-sap") (lambda ((name node)) unit
      (ep-intrinsic rows (ep-type-header src (tag name)) (missing))))
    (require (= (size rows) 7) "missing generic VOP")
    (print "; Generic ARM64 definitions from src/compiler/generic/generic-vops.lisp.")
    (print "(defun s64-generic-vops () node")
    (print (cat3 "  (read-all \"" (join rows "\n             ") "\"))"))))
