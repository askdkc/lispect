; Relocatable Mach-O for native Lispect translation units on Darwin arm64.
; Symbols are interned per object. Store fixups against symbol entries so
; forward references, interposable definitions and the final nlist order
; never depend on the order in which functions are compiled.
; Object: name index, symbols, sections, text words, text section.
; Section: segment, name, flags, log2(alignment), size, data, relocs,
;          ordinal, virtual address, file offset, relocation file offset.
(defun ow-section ((obj node) (seg str) (name str) (flags i64) (alignment i64)) node
  (let* ((key (cat3 seg "," name)) (sections (at obj 2)) (old (lookup sections key)))
    (if (found old)
      (progn
        (require (= (pos (at old 2)) flags) "Mach-O: inconsistent section flags")
        (when (< (pos (at old 3)) alignment) (move (at old 3) alignment))
        old)
      (let ((sect (two key (node seg) (node name))))
        (require (and (<= (bytes name) 16) (<= (bytes seg) 16)
                      (>= alignment 0) (< alignment 16) (< (size sections) 255))
                 "Mach-O: invalid section")
        (push! sect (iv-num flags)) (push! sect (iv-num alignment)) (put sect "0")
        (put sect "") (put sect "") (put sect (decimal (+ 1 (size sections))))
        (put sect "0") (put sect "0") (put sect "0")
        (push! sections (share sect)) sect))))
(defun ow-new-sized ((estimate i64)) node
  (let ((obj (one "object" (name-table estimate))))
    (put obj "") (put obj "") (put obj "")
    (push! obj (ow-section obj "__TEXT" "__text" 2147484672 2))
    obj))
(defun ow-new () node (ow-new-sized 8192))
(defun ow-offset ((sec node)) i64 (pos (at sec 4)))
(defun ow-data ((sec node) (data str)) unit
  (put (at sec 5) data) (mo-step (at sec 4) (mo-n data)))
(defun ow-pad ((sec node) (off i64)) unit
  (let ((amount (- off (ow-offset sec))))
    (when (/= amount 0) (ow-data sec (mo-zeros amount)))))
(defun ow-align ((sec node) (align i64)) unit
  (ow-pad sec (mo-align (ow-offset sec) align)))
; Symbol: class (local/export/undefined), section or empty, offset,
;         descriptor bits, final index.
(defun ow-symbol ((obj node) (name str)) node
  (let* ((names (at obj 0)) (old (named-lookup names name)))
    (if (found old) old
      (let ((s (two name (node "2") (node ""))))
        (require (> (bytes name) 0) "Mach-O: empty symbol name")
        (put s "0") (put s "0") (put s "-1")
        (name-insert names (share s)) (push! (at obj 1) (share s)) s))))
(defun ow-define ((obj node) (name str) (sec node) (off i64) (local bool) (weak bool)) unit
  (let ((s (ow-symbol obj name)))
    (require (and (= (get s 0) "2") (>= off 0) (<= off 4294967295))
             (cat "Mach-O: duplicate or invalid definition " name))
    (move (at s 0) (if local 0 1)) (set-at! s 1 sec)
    (move (at s 2) off) (when weak (move (at s 3) 128))))
(defun ow-label ((obj node) (name str) (local bool)) unit
  (ow-define obj name (at obj 4) (* 4 (arm-pc obj)) local false))
(defun ow-reloc ((obj node) (sec node) (off i64) (name str) (kind i64)) unit
  (let* ((s (ow-symbol obj name)) (fix (two (decimal off) s (iv-num kind))))
    (require (and (>= off 0) (< off 2147483648)) "Mach-O: relocation offset")
    (push! (at sec 6) fix)))
(defun ow-pointer ((obj node) (sec node) (name str) (delta i64)) unit
  (ow-reloc obj sec (ow-offset sec) name 234881024)
  (ow-data sec (mo-q delta)))
(defun ow-text-rel ((obj node) (name str) (type i64) (word i64)) unit
  (ow-reloc obj (at obj 4) (* 4 (arm-pc obj)) name type)
  (arm-word obj word))
(defun ow-call ((obj node) (name str) (link bool)) unit
  (ow-text-rel obj name 754974720 (if link 2483027968 335544320)))
(defun ow-address ((obj node) (reg i64) (name str) (local bool)) unit
  (require (and (>= reg 0) (< reg 31)) "Mach-O: invalid address register")
  (ow-text-rel obj name (if local 1023410176 1560281088) (+ 2415919104 reg))
  (ow-text-rel obj name (if local 1275068416 1811939328)
    (+ (if local 2432696320 4181721088) (* 33 reg))))
(defun ow-tlv-address ((obj node) (name str)) unit
  (ow-text-rel obj name 2365587456 2415919104)
  (ow-text-rel obj name 2617245696 4181721088)
  (arm-word obj 4181721096)
  (arm-word obj 3594453248))
(defun ow-section-layout ((obj node) (start i64)) i64
  (let ((sections (at obj 2)))
    (fold (i 0 (size sections)) (cursor 0)
      (let* ((sec (at sections i)) (align (shl 1 (pos (at sec 3))))
             (va (mo-align cursor align)))
        (move (at sec 8) va) (move (at sec 9) (+ start va))
        (+ va (ow-offset sec))))))
(defun ow-reloc-layout ((obj node) (start i64)) i64
  (let ((sections (at obj 2)))
    (fold (i 0 (size sections)) (offset start)
      (let* ((sec (at sections i)) (n (size (at sec 6))))
        (when (> n 0) (move (at sec 10) offset))
        (+ offset (* n 8))))))
(defun ow-relocs ((obj node)) str
  (let ((out (node "")))
    (each (at obj 2) (lambda ((sec node)) unit
      (let ((fixes (at sec 6)))
        (fold (i 0 (size fixes)) (k 0)
          (let* ((fix (at fixes (- (size fixes) (+ 1 i))))
                 (idx (pos (at (at fix 0) 4))) (kind (pos (at fix 1))) (off (pos fix)))
            (require (and (>= idx 0) (< idx 16777216)
                          (<= (+ off (shl 1 (logand 3 (shr kind 25)))) (ow-offset sec)))
                     "Mach-O: invalid relocation")
            (put out (mo-w2 off (logior idx kind))) 0))
        (progn0))))
    (join out "")))
(defun ow-section-header ((sec node)) str
  (let ((out (node "")))
    (put out (mo-name (get sec 1))) (put out (mo-name (get sec 0)))
    (put out (mo-q (pos (at sec 8)))) (put out (mo-q (ow-offset sec)))
    (put out (mo-w4 (pos (at sec 9)) (pos (at sec 3)) (pos (at sec 10)) (size (at sec 6))))
    (put out (mo-w4 (pos (at sec 2)) 0 0 0)) (join out "")))
(defun ow-tables ((obj node)) node
  (let ((strings (one "1" (node "00"))) (symbols (node "")) (counts (node "")))
    (fold (group 0 3) (k 0)
      (let ((first (size symbols)))
        (each (at obj 1) (lambda ((s node)) unit
          (when (= (pos (at s 0)) group)
            (let* ((sec (at s 1)) (defined (found sec))
                   (ty (if defined (if (= group 0) 14 (if (and (> (size s) 5) (= (get s 5) "private")) 31 15)) 1))
                   (n (if defined (get sec 7) "0"))
                   (value (+ (pos (at s 2)) (if defined (pos (at sec 8)) 0)))
                   (name (mo-cstr (tag s))))
              (move (at s 4) (size symbols))
              (put symbols (cat4 (mo-w (pos strings)) (cat (mo-byte ty) (mo-byte (integer n)))
                                 (mo-h (pos (at s 3))) (mo-q value)))
              (put strings name) (mo-step strings (mo-n name))))))
        (put counts (mo-w2 first (- (size symbols) first))) 0))
    (let ((tables (two (join counts "") (node (join symbols "")) (node (mo-aligned (join strings "") 8)))))
      (put tables (decimal (size symbols))) tables)))
; A local branch stays in range in a single non-splittable text section.
; Retain the relocation for undefined, weak and out-of-range targets.
(defun ow-relax ((obj node)) unit
  (let* ((text (at obj 4)) (out (node "")))
    (each (at text 6) (lambda ((fix node)) unit
      (let* ((sym (at fix 0)) (delta (- (pos (at sym 2)) (pos fix))))
        (if (and (= (pos (at fix 1)) 754974720) (same-node? (at sym 1) text)
                 (= (get sym 3) "0") (>= delta -134217728) (< delta 134217728)
                 (= (logand delta 3) 0))
          (let ((pc (shr (pos fix) 2)))
            (arm-patch obj pc (+ (pos (at (at obj 3) pc)) (logand (shr delta 2) 67108863))))
          (push! out fix)))))
    (set-at! text 6 out)))
(defun ow-image ((obj node)) str
  (let* ((sections (at obj 2)) (seg-size (+ 72 (* 80 (size sections))))
         (cmd-size (+ seg-size 24 24 80)) (base (mo-align (+ 32 cmd-size) 16))
         (header (node "")) (body (node "")))
    (require (= (ow-offset (at obj 4)) 0) "Mach-O: finalized object")
    (ow-relax obj)
    (ow-data (at obj 4) (mo-text obj))
    (let* ((n (ow-section-layout obj base)) (rel (mo-align (+ base n) 8))
           (symoff (ow-reloc-layout obj rel)) (tables (ow-tables obj))
           (stroff (+ symoff (mo-n (get tables 0)))))
      (put header (mo-w4 4277009103 16777228 0 1))
      (put header (mo-w4 4 cmd-size 0 0))
      (put header (mo-w2 25 seg-size)) (put header (mo-zeros 16))
      (put header (mo-q 0)) (put header (mo-q n)) (put header (mo-q base)) (put header (mo-q n))
      (put header (mo-w4 7 7 (size sections) 0))
      (fold (i 0 (size sections)) (cursor base)
        (let* ((sec (at sections i)) (off (pos (at sec 9))))
          (put header (ow-section-header sec))
          (put body (mo-zeros (- off cursor))) (put body (join (at sec 5) ""))
          (+ off (ow-offset sec))))
      (put header (cat (mo-w4 50 24 1 851968) (mo-w2 851968 0)))
      (put header (cat (mo-w4 2 24 symoff (integer (get tables 2)))
                       (mo-w2 stroff (mo-n (get tables 1)))))
      (put header (cat3 (mo-w2 11 80) (tag tables) (mo-zeros 48)))
      (let ((head-bytes (join header "")))
        (require (= (mo-n head-bytes) (+ 32 cmd-size)) "Mach-O: object header")
        (cat4 (mo-pad head-bytes base) (mo-pad (join body "") (- rel base)) (ow-relocs obj)
              (cat (get tables 0) (get tables 1)))))))
(defun ow-write ((obj node) (path str)) unit
  (let* ((hex (ow-image obj)) (n (console "write-hex-new" (cat3 path "\n" hex))))
    (require (= n (decimal (mo-n hex))) "Mach-O: object write")))
