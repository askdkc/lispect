; AArch64 linker for objects made by emacs-object.lisp. Only the
; relocation kinds and section shapes emitted by Lispect are admitted.
; All link offsets are byte addresses relative to the main image.
(defun lk-nybble ((c i64)) i64
  (cond ((and (>= c 48) (<= c 57)) (- c 48))
        ((and (>= c 97) (<= c 102)) (- c 87))
        (else (error "link: invalid hexadecimal digit") 0)))
(defun lk-byte ((s str) (i i64)) i64
  (+ (shl (lk-nybble (byte-at s (* i 2))) 4) (lk-nybble (byte-at s (+ 1 (* i 2))))))
(defun lk-half ((s str) (i i64)) i64
  (+ (lk-byte s i) (shl (lk-byte s (+ 1 i)) 8)))
(defun lk-word ((s str) (i i64)) i64
  (+ (lk-half s i) (shl (lk-half s (+ i 2)) 16)))
(defun lk-quad ((s str) (i i64)) i64
  (+ (lk-word s i) (shl (lk-word s (+ i 4)) 32)))
(defun lk-bytes ((s str) (i i64) (n i64)) str
  (require (and (>= n 0) (>= i 0) (<= i (mo-n s)) (<= n (- (mo-n s) i))) "link: object range")
  (slice s (* i 2) (* 2 (+ i n))))
(defun lk-string-end ((s str) (i i64) (end i64)) i64
  (if (or (= i end) (= (lk-byte s i) 0)) i (lk-string-end s (+ i 1) end)))
(defun lk-string ((s str) (start i64) (len i64)) str
  (let ((end (+ start len)))
    (require (and (>= start 0) (>= len 0) (<= end (mo-n s))) "link: string offset")
    (console "decode-hex" (lk-bytes s start (- (lk-string-end s start end) start)))))
; Input section: segment, section name, log2 alignment, flags, bytes,
; relocations, original VM address, relocated address, group offset.
(defun lk-piece ((seg str) (name str) (align i64) (flags i64) (bytes0 str) (addr i64)) node
  (let ((p (two (cat3 seg "," name) (node seg) (node name))))
    (require (and (>= align 0) (<= align 14)) "link: section alignment")
    (push! p (iv-num align)) (push! p (iv-num flags)) (put p bytes0) (put p "")
    (push! p (iv-num addr)) (put p "-1") (put p "-1") p))
(defun lk-read-section ((s str) (i i64)) node
  (let* ((name (lk-string s i 16)) (seg (lk-string s (+ i 16) 16))
         (addr (lk-quad s (+ i 32))) (n (lk-quad s (+ i 40))) (off (lk-word s (+ i 48)))
         (align (lk-word s (+ i 52))) (flags (lk-word s (+ i 64))))
    (require (and (>= addr 0) (< addr 268435456)
                  (or (= seg "__TEXT") (= seg "__DATA")
                      (and (= seg "__LD") (= name "__compact_unwind"))))
             (cat "link: unexpected section " name))
    (lk-piece seg name align flags (lk-bytes s off n) addr)))
; Symbol: defining piece, local byte offset, Mach-O type, description,
; GOT slot, branch stub. Undefined symbols share one canonical record.
(defun lk-symbol ((name str) (p node) (off i64) (kind i64) (desc i64)) node
  (let ((sym (two name p (iv-num off))))
    (require (and (> (bytes name) 0) (>= off 0) (or (not (found p)) (<= off (mo-n (get p 4)))))
             (cat "link: symbol outside section " name))
    (push! sym (iv-num kind)) (push! sym (iv-num desc))
    (put sym "-1") (put sym "-1") sym))
(defun lk-is-def ((sym node)) bool (found (at sym 0)))
(defun lk-read-symbol ((sections node) (s str) (pc i64) (strs i64) (len i64)) node
  (let* ((index (lk-word s pc)) (name (lk-string s (+ strs index) (- len index)))
         (ty (lk-byte s (+ pc 4))) (sect (lk-byte s (+ pc 5))) (desc (lk-half s (+ pc 6)))
         (value (lk-quad s (+ pc 8))))
    (require (or (and (= ty 1) (= sect 0) (= value 0))
                 (and (or (= ty 14) (= ty 15) (= ty 31)) (> sect 0) (<= sect (size sections))))
             (cat "link: unrecognized symbol class " name))
    (if (= sect 0) (lk-symbol name (missing) 0 ty desc)
      (let ((p (at sections (- sect 1))))
        (lk-symbol name p (- value (pos (at p 6))) ty desc)))))
(defun lk-reloc ((p node) (off i64) (kind i64) (symbol node)) unit
  (let ((items (at p 5)))
    (require (and (>= off 0) (<= (+ off (if (= kind 14) 8 4)) (mo-n (get p 4)))
                  (or (= kind 14) (= kind 45) (= kind 61) (= kind 76)
                      (= kind 93) (= kind 108) (= kind 125))
                  (or (= (size items) 0) (> off (pos (at items (- (size items) 1))))))
             (cat "link: invalid relocation in " (tag p)))
    (push! items (two (decimal off) (iv-num kind) symbol))))
(defun lk-object ((s str) (path str)) node
  (require (and (>= (mo-n s) 224) (= (lk-word s 0) 4277009103) (= (lk-word s 4) 16777228)
                (= (lk-word s 12) 1) (= (lk-word s 16) 4) (= (lk-word s 32) 25))
           (cat "link: expected Lispect ARM64 object " path))
  (let* ((sections (node "")) (symbols (node "")) (count (lk-word s 96))
         (header (+ 104 (* count 80))) (table (+ header 24))
         (symoff (lk-word s (+ table 8))) (n (lk-word s (+ table 12)))
         (strs (lk-word s (+ table 16))) (len (lk-word s (+ table 20))))
    (require (and (> count 0) (< count 256) (= (lk-word s header) 50)
                  (= (lk-word s table) 2) (= (lk-word s (+ table 24)) 11)
                  (= (+ strs len) (mo-n s)) (= (+ symoff (* 16 n)) strs))
             (cat "link: invalid object layout " path))
    (fold (i 0 count) (k 0)
      (push! sections (lk-read-section s (+ 104 (* i 80)))) 0)
    (fold (i 0 n) (k 0)
      (push! symbols (lk-read-symbol sections s (+ symoff (* i 16)) strs len)) 0)
    (fold (i 0 count) (k 0)
      (let* ((sec (+ 104 (* i 80))) (off (lk-word s (+ sec 56))) (rels (lk-word s (+ sec 60))))
        (require (<= (+ off (* rels 8)) symoff) "link: bad relocation range")
        (fold (j 0 rels) (z 0)
          (let* ((loc (+ off (* 8 (- rels (+ 1 j))))) (flags (lk-word s (+ loc 4))))
            (lk-reloc (at sections i) (lk-word s loc) (shr flags 24)
                      (at symbols (logand flags 16777215))) 0)) 0))
    (add (two path sections symbols) (node ""))))
; State: global index, selected objects, archive providers, unresolved
; name index, synthesized stubs, GOT slots, merged sections, rebase/bind,
; exported symbols, imports, unwind sections, current data address.
(defun lk-new () node
  (let ((ctx (two "link" (name-table 32768) (node ""))))
    (push! ctx (name-table 1024)) (push! ctx (name-table 4096))
    (fold (i 4 12) (k 0) (put ctx "") 0)
    (put ctx "-1") (put ctx "") (put ctx "") ctx))
(defun lk-include ((ctx node) (unit0 node)) unit
  (unless (found (at unit0 2))
    (set-tag! (at unit0 2) "selected")
    (each (at unit0 1) (lambda ((sym node)) unit
      (when (and (lk-is-def sym) (/= (get sym 2) "14"))
        (let ((prior (named-lookup (at ctx 0) (tag sym))))
          (if (found prior)
            (require (and (= (get sym 3) "128") (= (get prior 3) "128"))
                     (cat "link: duplicate external " (tag sym)))
            (progn (name-insert (at ctx 0) sym)
                   (unless (= (get sym 2) "31") (push! (at ctx 9) sym))))))))
    (push! (at ctx 1) unit0)))
(defun lk-archive ((ctx node) (unit0 node)) unit
  (each (at unit0 1) (lambda ((sym node)) unit
    (when (and (lk-is-def sym) (/= (get sym 2) "14")
               (not (found (named-lookup (at ctx 2) (tag sym)))))
      (name-insert (at ctx 2) (one (tag sym) unit0))))))
(defun lk-extract ((ctx node)) unit
  (let ((cursor (iv-num 0)) (units (at ctx 1)))
    (while (< (pos cursor) (size units))
      (each (at (at units (pos cursor)) 1) (lambda ((sym node)) unit
        (unless (or (lk-is-def sym) (found (named-lookup (at ctx 0) (tag sym))))
          (let ((provider (named-lookup (at ctx 2) (tag sym))))
            (when (found provider) (lk-include ctx (at provider 0)))))))
      (mo-step cursor 1))))
(defun lk-extern ((ctx node) (name str)) node
  (let ((known (named-lookup (at ctx 3) name)))
    (if (found known) known
      (let ((sym (lk-symbol name (missing) 0 1 0)))
        (name-insert (at ctx 3) (share sym))
        (unless (begins name "_objc_msgSend$") (push! (at ctx 10) (share sym))) sym))))
(defun lk-resolve ((ctx node) (sym node)) node
  (if (= (get sym 2) "14") sym
    (let ((binding (named-lookup (at ctx 0) (tag sym))))
      (if (found binding) binding (lk-extern ctx (tag sym))))))
(defun lk-addr ((sym node)) i64
  (let ((va (pos (at (at sym 0) 7))))
    (require (and (lk-is-def sym) (>= va 0)) (cat "link: no address " (tag sym)))
    (+ va (pos (at sym 1)))))

; Merge pieces by segment/section. Give every global one definitive GOT
; entry. Branch islands are needed only for calls into external images.
(defun lk-merge ((ctx node) (p node)) unit
  (let* ((groups (at ctx 6)) (old (lookup groups (tag p)))
         (group (if (found old) (share old)
                  (let ((g (two (tag p) (at p 0) (at p 1))))
                    (push! g (iv-num (pos (at p 2)))) (push! g (at p 3))
                    (put g "0") (put g "") (put g "-1") (put g "0")
                    (push! groups (share g)) g))))
    (if (and (found old) (= (get p 1) "__objc_imageinfo"))
      (require (= (get p 4) (get (at (at group 5) 0) 4)) "link: inconsistent Objective-C image")
      (let* ((log (pos (at p 2))) (offset (mo-align (pos (at group 4)) (shl 1 log))))
        (require (= (get group 3) (get p 3)) "link: section type conflict")
        (when (> log (pos (at group 2))) (move (at group 2) log))
        (move (at p 8) offset)
        (move (at group 4) (+ offset (mo-n (get p 4))))
        (push! (at group 5) p)))))
(defun lk-got ((ctx node) (sym node)) unit
  (when (< (pos (at sym 4)) 0)
    (move (at sym 4) (* 8 (size (at ctx 5))))
    (push! (at ctx 5) sym)))
(defun lk-call ((ctx node) (sym node)) unit
  (when (and (not (lk-is-def sym)) (< (pos (at sym 5)) 0))
    (let* ((stubs (at ctx 4)) (objc (begins (tag sym) "_objc_msgSend$"))
           (target (if objc (lk-extern ctx "_objc_msgSend") (share sym))))
      (lk-got ctx target)
      (move (at sym 5) (pos stubs))
      (mo-step stubs (if objc 24 12))
      (push! stubs (one (tag sym) target)))))
; Resolve the exact GOT pair generated by ow-address to ADRP+ADD
; when the executable owns the definition. The original register and
; code size are unchanged. Leave external, weak, split and noncanonical
; relocations alone. 77 is private to the linker, never an input kind.
(defun lk-relax-address ((p node) (i i64) (sym node)) bool
  (let ((items (at p 5)))
    (and (lk-is-def sym) (= (get sym 3) "0") (= (tag p) "__TEXT,__text")
         (< (+ i 1) (size items))
         (let* ((a (at items i)) (b (at items (+ i 1)))
                (reg (- (lk-word (get p 4) (pos a)) 2415919104)))
           (and (= (pos b) (+ (pos a) 4)) (= (get b 0) "108")
                (same-node? (at a 1) (at b 1)) (>= reg 0) (< reg 31)
                (= (lk-word (get p 4) (pos b)) (+ 4181721088 (* 33 reg)))
                (progn (move (at a 0) 61) (move (at b 0) 77) true))))))
(defun lk-scan ((ctx node)) unit
  (move (at ctx 4) 0)
  (move (at ctx 11) 0)
  (each (at ctx 1) (lambda ((unit0 node)) unit
    (each (at unit0 0) (lambda ((p node)) unit
      (let ((unwind (= (get p 0) "__LD")))
        (if unwind
          (progn
            (require (= (rem (mo-n (get p 4)) 32) 0) "link: bad compact unwind")
            (push! (at ctx 11) (share p)) (mo-step (at ctx 11) (/ (mo-n (get p 4)) 32)))
          (unless (or (= (get p 4) "") (= (tag p) "__DATA,__lp_zero")) (lk-merge ctx p)))
        (fold (i 0 (size (at p 5))) (k 0)
          (let* ((r (at (at p 5) i)) (s (lk-resolve ctx (at r 1))) (kind (pos (at r 0))))
            (cond
              ((and (= kind 93) (lk-relax-address p i s)) (progn0))
              ((or (= kind 93) (= kind 108) (= kind 125)
                   (and unwind (= (rem (pos r) 32) 16))) (lk-got ctx s))
              ((= kind 45) (lk-call ctx s))
              (else (progn0)))
            (set-at! r 1 s) 0))
        (progn0)))))))
(defun lk-got-piece ((ctx node)) unit
  (let ((got (at ctx 5)))
    (when (> (size got) 0)
      (let ((p (lk-piece "__DATA" "__got" 3 0 (mo-zeros (* 8 (size got))) 0)))
        (each got (lambda ((s node)) unit (lk-reloc p (pos (at s 4)) 14 s)))
        (set-at! ctx 14 (share p)) (lk-merge ctx p)))))
(defun lk-stubs ((ctx node)) unit
  (let* ((rows (at ctx 4)) (words (node "")) (names (iv-num 0)) (offsets (node "")))
    (each rows (lambda ((row node)) unit
      (when (begins (tag row) "_objc_msgSend$")
        (let ((key (mo-cstr (slice (tag row) 14 (bytes (tag row))))))
          (put offsets (tag names)) (put names key) (mo-step names (mo-n key)))
        (put words (mo-w 2415919105)) (put words (mo-w 2432696353)) (put words (mo-w 4181721121)))
      (put words (mo-w 2415919120)) (put words (mo-w 4181721616)) (put words (mo-w 3592356352))))
    (when (> (size rows) 0)
      (let* ((text (lk-piece "__TEXT" "__text" 2 2147484672 (join words "") 0))
             (meth (lk-piece "__TEXT" "__objc_methname" 0 2 (join names "") 0))
             (sels (lk-piece "__DATA" "__objc_selrefs" 3 268435461 (mo-zeros (* 8 (size offsets))) 0))
             (pos0 (iv-num 0)) (selector (iv-num 0)))
        (each rows (lambda ((row node)) unit
          (when (begins (tag row) "_objc_msgSend$")
            (let* ((slot (* 8 (pos selector)))
                   (sel (lk-symbol "sel" sels slot 14 0))
                   (str0 (lk-symbol "method" meth (pos (at offsets (pos selector))) 14 0)))
              (lk-reloc sels slot 14 str0)
              (lk-reloc text (pos pos0) 61 (share sel))
              (lk-reloc text (+ (pos pos0) 4) 76 sel)
              (mo-step selector 1) (mo-step pos0 12)))
          (lk-reloc text (pos pos0) 93 (at row 0))
          (lk-reloc text (+ (pos pos0) 4) 108 (at row 0))
          (mo-step pos0 12)))
        (require (= (pos pos0) (pos rows)) "link: inconsistent stubs")
        (set-at! ctx 13 (share text)) (lk-merge ctx text)
        (when (> (size offsets) 0) (lk-merge ctx meth) (lk-merge ctx sels))))))
(defun lk-layout ((ctx node) (seg str) (start i64) (ordinal node)) i64
  (let ((groups (at ctx 6)))
    (fold (i 0 (size groups)) (pos0 start)
      (let ((g (at groups i)))
        (if (/= seg (get g 0)) pos0
          (let ((off (mo-align pos0 (shl 1 (pos (at g 2))))))
            (mo-step ordinal 1)
            (move (at g 6) off) (move (at g 7) (pos ordinal))
            (each (at g 5) (lambda ((p node)) unit
              (move (at p 7) (+ off (pos (at p 8))))))
            (+ off (pos (at g 4)))))))))
(defun lk-got-addr ((ctx node) (sym node)) i64
  (require (>= (pos (at sym 4)) 0) "link: missing GOT entry")
  (+ (pos (at (at ctx 14) 7)) (pos (at sym 4))))
(defun lk-page ((pc i64) (va i64) (word i64)) str
  (let ((page (- (shr va 12) (shr pc 12))))
    (require (and (>= page -1048576) (< page 1048576)) "link: page address out of range")
    (mo-w (+ word (shl (logand page 3) 29) (shl (logand (shr page 2) 524287) 5)))))
(defun lk-instruction ((ctx node) (sym node) (pc i64) (kind i64) (word i64)) str
  (cond
    ((= kind 45)
     (let* ((target (if (lk-is-def sym) (lk-addr sym)
                      (+ (pos (at (at ctx 13) 7)) (pos (at sym 5)))))
            (n (- target pc)))
       (require (and (>= n -134217728) (< n 134217728) (= (logand n 3) 0)) "link: far call")
       (mo-w (+ word (logand (shr n 2) 67108863)))))
    ((= kind 61) (lk-page pc (lk-addr sym) word))
    ((= kind 76) (mo-w (+ word (shl (logand (lk-addr sym) 4095) 10))))
    ((= kind 77) (mo-w (+ 2432696320 (logand word 1023) (shl (logand (lk-addr sym) 4095) 10))))
    ((= kind 93) (lk-page pc (lk-got-addr ctx sym) word))
    ((= kind 108) (mo-w (+ word (shl (logand (lk-got-addr ctx sym) 4095) 7))))
    ((= kind 125) (mo-w (- (lk-got-addr ctx sym) pc)))
    (else (error "link: invalid instruction relocation") "")))

; Compact unwind index. Pages use regular (uncompressed) pairs, so
; every offset is independent of the section's eventual file address.
(defun lk-unwind ((ctx node)) str
  (let* ((rows (node "")) (tables (node "")) (personality (node ""))
         (end (iv-num 0)) (out (node "")))
    (each (at ctx 11) (lambda ((p node)) unit
      (each (at p 5) (lambda ((r node)) unit
        (let* ((i (pos r)) (offset (rem i 32)) (sym (at r 1)) (raw (get p 4)))
          (cond
            ((= offset 0)
             (let* ((start (lk-addr sym)) (len (lk-word raw (+ i 8)))
                    (bits (lk-word raw (+ i 12))) (eh (/= (logand bits 1073741824) 0)))
               (require (and (>= start (pos end)) (> len 0)) "link: unordered unwind regions")
               (move end (+ start len))
               (push! rows (two (decimal start)
                 (node (mo-w2 start (if eh (+ bits 268435456) bits))) (iv-num (size tables))))))
            ((= offset 16)
             (require (= (tag sym) "___objc_personality_v0") "link: unknown personality")
             (set-tag! personality (mo-w (lk-got-addr ctx sym))))
            ((= offset 24)
             (let ((row (at rows (- (size rows) 1))))
               (put tables (mo-w2 (pos row) (lk-addr sym)))))
            (else (error "link: invalid compact-unwind relocation"))))))))
    (require (= (size rows) (pos (at ctx 11))) "link: missing compact-unwind entries")
    (let* ((pages (/ (+ 509 (size rows)) 510)) (index (+ 28 (mo-n (tag personality))))
           (lsda (+ index (* 12 (+ pages 1)))) (begin (+ lsda (* 8 (size tables)))))
      (put out (mo-w4 1 28 0 28)) (put out (mo-w (if (found personality) 1 0)))
      (put out (mo-w2 index (+ pages 1))) (put out (tag personality))
      (fold (i 0 pages) (k 0)
        (let ((row (at rows (* i 510))))
          (put out (mo-w2 (pos row) (+ begin (* i 4088))))
          (put out (mo-w (+ lsda (* 8 (pos (at row 1)))))) 0))
      (put out (mo-w2 (pos end) 0)) (put out (mo-w begin))
      (put out (join tables ""))
      (fold (i 0 (size rows)) (k 0)
        (when (= (rem i 510) 0)
          (put out (cat3 (mo-w 2) (mo-h 8) (mo-h (dt-min 510 (- (size rows) i))))))
        (put out (get (at rows i) 0)) 0)
      (join out ""))))
(defun lk-data-base ((ctx node)) i64 (pos (at ctx 12)))
(defun lk-prepare-layout ((ctx node)) i64
  (lk-extract ctx) (lk-scan ctx) (lk-stubs ctx) (lk-got-piece ctx)
  ; Keep file-backed data contiguous. Only a complete, relocation-free
  ; sequence of zeros may become S_ZEROFILL after the GOT.
  (each (at ctx 1) (lambda ((unit0 node)) unit
    (each (at unit0 0) (lambda ((p node)) unit
      (when (and (= (tag p) "__DATA,__lp_zero") (/= (get p 4) ""))
        (require (and (= (pos (at p 3)) 0) (= (size (at p 5)) 0)
                      (= (get p 4) (mo-zeros (mo-n (get p 4))))) "link: invalid zero section")
        (lk-merge ctx p))))))
  (let* ((count (iv-num 0)) (n (pos (at ctx 11))) (pages (/ (+ n 509) 510))
         (cap (+ 48 (* 20 pages) (* n 8) 32))
         (piece (lk-piece "__TEXT" "__unwind_info" 2 0 (mo-zeros cap) 0)))
    (when (> n 0) (lk-merge ctx (share piece)))
    (move (at ctx 12) (mo-align (lk-layout ctx "__TEXT" 16384 count) 16384))
    (let ((last (lk-layout ctx "__DATA" (lk-data-base ctx) count)))
      (when (> n 0)
        (let ((encoded (lk-unwind ctx)))
          (set-at! piece 4 (node (mo-pad encoded cap)))))
      (require (and (< (pos count) 256) (< last 134217728)) "link: image size or section count")
      (mo-align (dt-max last (+ 1 (lk-data-base ctx))) 16384))))
(defun lk-sleb ((v i64)) str
  (if (and (>= v -64) (< v 64)) (mo-byte (logand v 127))
    (cat (mo-byte (logior 128 v)) (lk-sleb (shr v 7)))))
(defun lk-pointer ((ctx node) (pc i64) (sym node) (addend i64)) str
  (let ((position (- pc (lk-data-base ctx))))
    (require (>= position 0) "link: rebasing a read-only location")
    (if (lk-is-def sym)
      (progn
        (put (at ctx 7) (cat3 "22" (mo-uleb position) "51"))
        (mo-q (+ 4294967296 (lk-addr sym) addend)))
      (let ((bind (at ctx 8)))
        (put bind (cat3 "3e40" (mo-cstr (tag sym)) "5160"))
        (put bind (lk-sleb addend))
        (put bind (cat3 "72" (mo-uleb position) "90"))
        (mo-q 0)))))
(defun lk-render-piece ((ctx node) (p node)) str
  (let* ((data (get p 4)) (out (node "")) (items (at p 5))
         (last (fold (i 0 (size items)) (pos0 0)
                 (let* ((fix (at items i)) (off (pos fix)) (pc (+ (pos (at p 7)) off))
                        (kind (pos (at fix 0))) (symbol (at fix 1)))
                   (when (/= pos0 off) (put out (lk-bytes data pos0 (- off pos0))))
                   (if (= kind 14)
                     (progn (put out (lk-pointer ctx pc symbol (lk-quad data off))) (+ off 8))
                     (progn
                       (put out (lk-instruction ctx symbol pc kind (lk-word data off)))
                       (+ off 4)))))))
    (if (= last 0) data
      (progn (put out (lk-bytes data last (- (mo-n data) last))) (join out "")))))
(defun lk-render ((ctx node) (seg str) (start i64) (end i64)) str
  (let ((out (node "")) (cursor (iv-num start)))
    (each (at ctx 6) (lambda ((g node)) unit
      (when (and (= (get g 0) seg) (/= (tag g) "__DATA,__lp_zero"))
        (each (at g 5) (lambda ((p node)) unit
          (let ((addr (pos (at p 7))))
            (put out (mo-zeros (- addr (pos cursor))))
            (put out (lk-render-piece ctx p))
            (move cursor (+ addr (mo-n (get p 4))))))))))
    (put out (mo-zeros (- end (pos cursor)))) (join out "")))

; Four segments, with a 4 GiB protected page zero. Dyld rebase/bind
; records refer to __DATA by segment number 2.
(defun lk-segment ((ctx node) (name str) (start i64) (len i64) (prot i64) (file i64) (filesize i64)) str
  (let* ((out (node "")) (sects (node "")) (zero (= name "__PAGEZERO")))
    (each (at ctx 6) (lambda ((g node)) unit
      (when (= name (get g 0))
        (let ((offset (pos (at g 6))) (bss (= (tag g) "__DATA,__lp_zero")))
          (put sects (cat4 (mo-name (if bss "__bss" (get g 1))) (mo-name name)
             (cat (mo-q (+ 4294967296 offset)) (mo-q (pos (at g 4))))
             (cat (mo-w4 (if bss 0 offset) (pos (at g 2)) 0 0) (mo-w4 (if bss 1 (pos (at g 3))) 0 0 0))))))))
    (put out (mo-w2 25 (+ 72 (* 80 (size sects))))) (put out (mo-name name))
    (put out (mo-q (if zero 0 (+ 4294967296 start))))
    (put out (mo-q (if zero 4294967296 (mo-align len 16384))))
    (put out (mo-q file)) (put out (mo-q filesize))
    (put out (mo-w4 prot prot (size sects) 0))
    (put out (join sects "")) (join out "")))
(defun lk-symbols ((ctx node)) node
  (let ((strs (one "1" (node "00"))) (syms (node "")) (root (mo-trie-node)))
    (fold (i 9 11) (k 0)
      (each (at ctx i) (lambda ((s node)) unit
        (let ((name (mo-cstr (tag s))))
          (put syms (mo-w (pos strs))) (put strs name) (mo-step strs (mo-n name))
          (if (= i 9)
            (let* ((va (lk-addr s)) (group (lookup (at ctx 6) (tag (at s 0)))))
              (mo-trie-enter root (tag s) va)
              (put syms (cat3 "0f" (mo-byte (pos (at group 7))) "0000"))
              (put syms (mo-q (+ 4294967296 va))))
            (put syms "010000fe0000000000000000"))))) 0)
    (two (join syms "") (node (mo-aligned (join strs "") 8)) (node (mo-trie-encode root)))))
(defun lk-signed ((ctx node) (prefix str) (ident str) (fingerprint bool)) str
  (let ((image (cat prefix (mo-sign-kind ident prefix (lk-data-base ctx) true))))
    (if (not fingerprint) image
      (let* ((sym (named-lookup (at ctx 0) "_fingerprint"))
             (off (if (found sym) (lk-addr sym) -1)))
        (require (and (>= off (lk-data-base ctx)) (<= (+ off 32) (mo-n prefix)))
                 "link: missing Emacs fingerprint")
        (let ((stamped (cat3 (lk-bytes prefix 0 off) (console "hex-sha256" image)
                             (slice prefix (* 2 (+ off 32)) (bytes prefix)))))
          (cat stamped (mo-sign-kind ident stamped (lk-data-base ctx) true)))))))
(defun lk-image ((ctx node) (libs node) (fingerprint bool)) str
  (let* ((vm-end (lk-prepare-layout ctx)) (data (lk-data-base ctx))
         (bss (lookup (at ctx 6) "__DATA,__lp_zero"))
         (link (if (found bss) (mo-align (pos (at bss 6)) 16384) vm-end))
         (entry (named-lookup (at ctx 0) "_main"))
         (text (lk-render ctx "__TEXT" 16384 data)) (rw (lk-render ctx "__DATA" data link))
         (rebases (mo-aligned (cat3 "11" (join (at ctx 7) "") "00") 8))
         (binds (mo-aligned (cat (join (at ctx 8) "") "00") 8))
         (table (lk-symbols ctx)) (trie (get table 1))
         (bindoff (+ link (mo-n rebases))) (exportoff (+ bindoff (mo-n binds)))
         (symoff (+ exportoff (mo-n trie))) (soff (+ symoff (mo-n (tag table))))
         (info (mo-aligned (cat4 rebases binds trie (cat (tag table) (get table 0))) 16))
         (sigoff (+ link (mo-n info))) (n (size (at ctx 9))) (u (size (at ctx 10)))
         (body (cat3 text rw info)) (uuid (slice (console "hex-sha256" body) 0 32))
         (ident (mo-cstr (cat "org.lispect." uuid))) (siglen (mo-sign-size ident sigoff))
         (cmds (node "")))
    (require (and (found entry) (> n 0) (> (size libs) 0)) "link: missing main or system libraries")
    (put cmds (lk-segment ctx "__PAGEZERO" 0 0 0 0 0))
    (put cmds (lk-segment ctx "__TEXT" 0 data 5 0 data))
    (put cmds (lk-segment ctx "__DATA" data (- vm-end data) 3 data (- link data)))
    (put cmds (lk-segment ctx "__LINKEDIT" vm-end (+ (mo-n info) siglen) 1 link (+ (mo-n info) siglen)))
    (put cmds (cat3 (mo-w4 2147483682 48 link (mo-n rebases)) (mo-w4 bindoff (mo-n binds) 0 0)
                    (mo-w4 0 0 exportoff (mo-n trie))))
    (put cmds (cat (mo-w4 2 24 symoff (+ n u)) (mo-w2 soff (mo-n (get table 0)))))
    (put cmds (cat3 (mo-w4 11 80 0 0) (mo-w4 0 n n u) (mo-zeros 48)))
    (put cmds (cat3 (mo-w2 14 32) (mo-w 12) (mo-pad (mo-cstr "/usr/lib/dyld") 20)))
    (put cmds (cat (mo-w2 27 24) uuid))
    (put cmds (cat (mo-w4 50 24 1 851968) (mo-w2 851968 0)))
    (put cmds (cat3 (mo-w2 2147483688 24) (mo-q (lk-addr entry)) (mo-q 0)))
    (each libs (lambda ((path node)) unit
      (let ((s (mo-aligned (mo-cstr (tag path)) 8)))
        (put cmds (cat3 (mo-w4 12 (+ 24 (mo-n s)) 24 1) (mo-w2 0 0) s)))))
    (put cmds (mo-w4 29 16 sigoff siglen))
    (let* ((commands (join cmds ""))
           (hdr (cat3 (mo-w4 4277009103 16777228 0 2)
                      (mo-w4 (size cmds) (mo-n commands) 2097285 0) commands))
           (prefix (cat (mo-pad hdr 16384) body)))
      (require (= sigoff (mo-n prefix)) "link: signature offset")
      (lk-signed ctx prefix ident fingerprint))))
; Object files are named one per line, preserving spaces. Archives are
; groups of ordinary files. Extract members only for undefined references.
(defun lk-main () unit
  (require (= (argc) 2) "Expected MANIFEST OUTPUT")
  (let ((ctx (lk-new)) (libs (node "")) (fingerprint (node "")) (out (arg 1)))
    (each (split-lines (read-file (arg 0))) (lambda ((row node)) unit
      (let ((s (tag row)))
        (cond
          ((= s "") (progn0))
          ((= s "fingerprint") (set-tag! fingerprint "yes"))
          ((begins s "lib ") (put libs (slice s 4 (bytes s))))
          ((or (begins s "obj ") (begins s "gnu "))
           (let* ((path (slice s 4 (bytes s))) (obj (lk-object (console "read-hex" path) path)))
             (if (begins s "obj ") (lk-include ctx obj) (lk-archive ctx obj))))
          (else (error "link: expected obj, gnu, lib or fingerprint"))))))
    (let* ((image (lk-image ctx libs (found fingerprint)))
           (written (console "write-executable-new" (cat3 out "\n" image))))
      (require (= written (decimal (mo-n image))) "link: short executable output"))))
(lk-main)
