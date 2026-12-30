; AArch64 Darwin dynamic libraries. The input holds aligned words,
; data, symbol definitions and fixups. The native writer emits hex only
; at the binary I/O boundary, never invokes an assembler or linker.
(defun mo-hex ((s str)) str (console "encode-hex" s))
(defun mo-n ((s str)) i64
  (require (= (logand (bytes s) 1) 0) "Mach-O: partial octet")
  (shr (bytes s) 1))
(defun mo-byte ((v i64)) str
  (let ((off (* (logand v 255) 2)))
    (slice "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f404142434445464748494a4b4c4d4e4f505152535455565758595a5b5c5d5e5f606162636465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f909192939495969798999a9b9c9d9e9fa0a1a2a3a4a5a6a7a8a9aaabacadaeafb0b1b2b3b4b5b6b7b8b9babbbcbdbebfc0c1c2c3c4c5c6c7c8c9cacbcccdcecfd0d1d2d3d4d5d6d7d8d9dadbdcdddedfe0e1e2e3e4e5e6e7e8e9eaebecedeeeff0f1f2f3f4f5f6f7f8f9fafbfcfdfeff" off (+ off 2))))
(defun mo-h ((v i64)) str (cat (mo-byte v) (mo-byte (shr v 8))))
(defun mo-w ((v i64)) str (cat (mo-h v) (mo-h (shr v 16))))
(defun mo-q ((v i64)) str (cat (mo-w v) (mo-w (shr v 32))))
(defun mo-be ((v i64)) str
  (cat4 (mo-byte (shr v 24)) (mo-byte (shr v 16)) (mo-byte (shr v 8)) (mo-byte v)))
(defun mo-w2 ((a i64) (b i64)) str (cat (mo-w a) (mo-w b)))
(defun mo-w4 ((a i64) (b i64) (c i64) (d i64)) str
  (cat (mo-w2 a b) (mo-w2 c d)))
(defun mo-align ((n i64) (a i64)) i64
  (require (and (>= n 0) (< n 4294967296) (> a 0) (<= a 65536) (= (logand a (- a 1)) 0))
           "Mach-O: invalid alignment")
  (logand (+ n (- a 1)) (- 0 a)))
(defun mo-zeros ((n i64)) str
  (require (and (>= n 0) (<= n 268435456)) "Mach-O: invalid padding")
  (if (< n 16) (slice "00000000000000000000000000000000" 0 (* n 2))
    (let ((half (mo-zeros (shr n 1)))) (cat3 half half (if (= (logand n 1) 0) "" "00")))))
(defun mo-pad ((s str) (len i64)) str (cat s (mo-zeros (- len (mo-n s)))))
(defun mo-aligned ((s str) (align i64)) str (mo-pad s (mo-align (mo-n s) align)))
(defun mo-name ((s str)) str (mo-pad (mo-hex s) 16))
(defun mo-uleb ((n i64)) str
  (require (>= n 0) "Mach-O: negative ULEB")
  (if (< n 128) (mo-byte n)
    (cat (mo-byte (logior n 128)) (mo-uleb (shr n 7)))))
(defun mo-cstr ((s str)) str (cat (mo-hex s) "00"))
(defun mo-step ((cursor node) (n i64)) unit (move cursor (+ (pos cursor) n)))
; Module: index, exports, imports, text words, data pieces, fixups.
; A defined symbol records the section index and its section-relative offset.
(defun mo-new () node
  (let ((m (one "macho" (name-table 256))))
    (put m "") (put m "") (put m "") (put m "0") (put m "") m))
(defun mo-entry ((m node) (name str) (sect i64) (off i64) (public bool)) node
  (let ((entry (two name (iv-num sect) (iv-num off))))
    (require (and (> (bytes name) 0) (not (found (named-lookup (at m 0) name))))
             (cat "Mach-O: duplicate symbol " name))
    (name-insert (at m 0) (share entry))
    (when public (push! (at m 1) (share entry)))
    entry))
(defun mo-label ((m node) (name str) (public bool)) unit
  (mo-entry m name 1 (* 4 (arm-pc m)) public) (progn0))
(defun mo-data ((m node) (name str) (data str) (align i64) (public bool)) unit
  (let* ((parts (at m 4)) (off (mo-align (pos parts) align)))
    (mo-entry m name 2 off public)
    (put parts (mo-zeros (- off (pos parts))))
    (put parts data)
    (move parts (+ off (mo-n data)))))
(defun mo-import ((m node) (name str)) str
  (let ((got (cat ":got:" name)))
    (unless (found (named-lookup (at m 0) got))
      (mo-data m got (mo-q 0) 8 false)
      (push! (at m 2) (one name (at (named-lookup (at m 0) got) 1))))
    got))
(defun mo-target ((m node) (name str)) node
  (let ((entry (named-lookup (at m 0) name)))
    (require (found entry) (cat "Mach-O: unresolved target " name))
    entry))
(defun mo-va ((entry node) (data i64)) i64
  (+ (if (= (get entry 0) "1") 1024 data) (pos (at entry 1))))
(defun mo-fix ((m node) (name str) (op str) (n i64) (addend i64)) unit
  (let ((rec (two name (node op) (iv-num (arm-pc m)))))
    (push! rec (iv-num n)) (push! rec (iv-num addend)) (push! (at m 5) rec)
    (arm-word m 0)))
(defun mo-address ((m node) (name str) (reg i64) (addend i64)) unit
  (require (and (>= reg 0) (< reg 31)) "Mach-O: invalid address register")
  (mo-fix m name "page" reg addend) (arm-word m 0))
(defun mo-b ((m node) (name str) (link bool)) unit
  (mo-fix m name "b" (if link 2483027968 335544320) 0))
(defun mo-relocate ((m node) (data i64)) unit
  (each (at m 5) (lambda ((rec node)) unit
    (let* ((sym (mo-target m (tag rec))) (op (get rec 0)) (slot (pos (at rec 1)))
           (pc (+ 1024 (* 4 slot))) (n (pos (at rec 2))) (va (+ (mo-va sym data) (pos (at rec 3)))))
      (cond
        ((= op "b")
         (let ((delta (- va pc)))
           (require (and (= (get sym 0) "1") (= (logand delta 3) 0)
                         (>= delta -134217728) (< delta 134217728)) "Mach-O: branch out of range")
           (arm-patch m slot (+ n (logand (shr delta 2) 67108863)))))
        ((= op "page")
         (let ((page (- (shr va 12) (shr pc 12))))
           (require (and (>= page -1048576) (< page 1048576)) "Mach-O: page offset")
           (arm-patch m slot (+ 2415919104 n (shl (logand page 3) 29)
                                (shl (logand (shr page 2) 524287) 5)))
           (arm-patch m (+ 1 slot) (+ 2432696320 (shl (logand va 4095) 10) (* 33 n)))))
        (else (error "Mach-O: invalid relocation")))))))
(defun mo-text ((m node)) str
  (let ((words (at m 3)))
    (fold (i 0 (size words)) (s "") (cat s (mo-w (pos (at words i)))))))
; Dyld's export trie stores a terminal payload and a list of outgoing
; edges at each node. Collapse single-child paths, then solve byte
; offsets to a fixed point because ULEB widths depend on those offsets.
(defun mo-trie-node () node (two "0" (node "") (node "")))
(defun mo-trie-enter ((root node) (s str) (va i64)) unit
  (let ((leaf (fold (i 0 (bytes s)) (parent root)
                (let* ((key (slice s i (+ i 1))) (edges (at parent 1)) (child (lookup edges key)))
                  (if (found child) (at child 0)
                    (let ((sub (mo-trie-node))) (push! edges (one key (share sub))) sub))))))
    (require (not (found (at leaf 0))) "Mach-O: duplicate export")
    (set-tag! (at leaf 0) (cat "00" (mo-uleb va)))))
(defun mo-trie-flatten ((nodes node) (n node)) unit
  (push! nodes (share n))
  (each (at n 1) (lambda ((edge node)) unit
    (while (and (not (found (at (at edge 0) 0))) (= (size (at (at edge 0) 1)) 1))
      (let ((next (at (at (at edge 0) 1) 0)))
        (set-tag! edge (cat (tag edge) (tag next)))
        (set-at! edge 0 (at next 0))))
    (mo-trie-flatten nodes (at edge 0)))))
(defun mo-trie-record ((n node)) str
  (let* ((payload (get n 0)) (edges (at n 1)) (out (node "")))
    (require (< (size edges) 256) "Mach-O: export fanout")
    (put out (mo-uleb (mo-n payload))) (put out payload) (put out (mo-byte (size edges)))
    (each edges (lambda ((e node)) unit
      (put out (mo-cstr (tag e))) (put out (mo-uleb (pos (at e 0))))))
    (join out "")))
(defun mo-exports ((m node) (data i64)) str
  (let ((root (mo-trie-node)))
    (each (at m 1) (lambda ((entry node)) unit
      (mo-trie-enter root (cat "_" (tag entry)) (mo-va entry data))))
    (mo-trie-encode root)))
(defun mo-trie-encode ((root node)) str
  (let ((nodes (node "")) (changed (node "yes")) (tries (iv-num 0)))
    (mo-trie-flatten nodes root)
    (while (found changed)
      (set-tag! changed "")
      (mo-step tries 1)
      (require (< (pos tries) 32) "Mach-O: unstable trie layout")
      (fold (i 0 (size nodes)) (off 0)
        (let ((n (at nodes i)))
          (when (/= (pos n) off) (move n off) (set-tag! changed "yes"))
          (+ off (mo-n (mo-trie-record n))))))
    (let ((out (node "")))
      (each nodes (lambda ((n node)) unit (put out (mo-trie-record n))))
      (mo-aligned (join out "") 8))))
(defun mo-bindings ((m node)) str
  (let ((out (node "")))
    (each (at m 2) (lambda ((e node)) unit
      (put out "3e40") (put out (mo-cstr (cat "_" (tag e))))
      (put out "5171") (put out (mo-uleb (pos (at e 0)))) (put out "90")))
    (when (> (size out) 0) (put out "00"))
    (mo-aligned (join out "") 8)))
(defun mo-symtab ((m node) (data i64)) node
  (let ((strs (one "1" (node "00"))) (syms (node "")))
    (fold (i 1 3) (k 0)
      (each (at m i) (lambda ((e node)) unit
        (let* ((name (mo-cstr (cat "_" (tag e)))) (off (pos strs)))
          (put strs name) (mo-step strs (mo-n name))
          (put syms (mo-w off))
          (if (= i 1)
            (progn (put syms (cat3 "0f" (mo-byte (pos (at e 0))) "0000"))
                   (put syms (mo-q (mo-va e data))))
            (put syms "010000fe0000000000000000"))))) 0)
    (one (join syms "") (node (mo-aligned (join strs "") 8)))))
(defun mo-segment ((name str) (off i64) (len i64) (prot i64) (section str)) str
  (let ((out (node "")))
    (put out (mo-w2 25 (+ 72 (mo-n section)))) (put out (mo-name name))
    (put out (mo-q off)) (put out (mo-q (mo-align len 16384)))
    (put out (mo-q off)) (put out (mo-q len))
    (put out (mo-w4 prot prot (if (= section "") 0 1) 0))
    (put out section) (join out "")))
(defun mo-section ((seg str) (name str) (off i64) (len i64) (align i64) (flags i64)) str
  (cat4 (mo-name name) (mo-name seg) (cat (mo-q off) (mo-q len))
    (cat (mo-w4 off align 0 0) (mo-w4 flags 0 0 0))))
(defun mo-library ((kind i64) (path str)) str
  (let ((s (mo-aligned (mo-cstr path) 8)))
    (cat3 (mo-w4 kind (+ 24 (mo-n s)) 24 1) (mo-w2 65536 65536) s)))
; Darwin ad hoc CodeDirectory 0x20400, SHA-256 over 16 KiB pages.
(defun mo-sign-size ((ident str) (n i64)) i64
  (+ 20 88 (mo-n ident) (* 32 (shr (+ n 16383) 14))))
(defun mo-sign-kind ((ident str) (prefix str) (text i64) (main bool)) str
  (let* ((n (mo-n prefix)) (pages (shr (+ n 16383) 14))
         (len (mo-sign-size ident n)) (out (node "")))
    (put out "fade0cc0") (put out (mo-be len)) (put out "000000010000000000000014")
    (put out "fade0c02") (put out (mo-be (- len 20))) (put out "0002040000020002")
    (put out (mo-be (+ 88 (mo-n ident)))) (put out "0000005800000000")
    (put out (mo-be pages)) (put out (mo-be n))
    (put out "2002000e") (put out (mo-zeros 32)) (put out "00000000") (put out (mo-be text))
    (put out (if main "0000000000000001" (mo-zeros 8))) (put out ident)
    (put out (console "page-digests" prefix))
    (let ((blob (join out "")))
      (require (= (mo-n blob) len) "Mach-O: CodeDirectory size")
      blob)))
(defun mo-sign ((ident str) (prefix str) (text i64)) str
  (mo-sign-kind ident prefix text false))
(defun mo-image ((m node)) str
  (let* ((text-len (* 4 (arm-pc m))) (data (mo-align (+ 1024 text-len) 16384))
         (payload (join (at m 4) "")) (len (mo-n payload))
         (datalen (mo-align (if (= len 0) 1 len) 16384)) (link (+ data datalen))
         (bindings (mo-bindings m)) (trie (mo-exports m data)) (table (mo-symtab m data))
         (info (mo-aligned (cat4 bindings trie (tag table) (get table 0)) 16))
         (exportoff (+ link (mo-n bindings))) (symoff (+ exportoff (mo-n trie)))
         (soff (+ symoff (mo-n (tag table)))) (sigoff (+ link (mo-n info)))
         (n (size (at m 1))) (u (size (at m 2))) (cmds (node "")))
    (require (and (> n 0) (> text-len 0)) "Mach-O: empty native unit")
    (mo-relocate m data)
    (let* ((body (cat3 (mo-pad (mo-text m) (- data 1024)) (mo-pad payload datalen) info))
           (uuid (slice (console "text-sha256" body) 0 32))
           (ident (mo-cstr (cat "org.lispect." uuid)))
           (siglen (mo-sign-size ident sigoff)))
      (put cmds (mo-segment "__TEXT" 0 data 5 (mo-section "__TEXT" "__text" 1024 text-len 2 2147484672)))
      (put cmds (mo-segment "__DATA" data datalen 3 (mo-section "__DATA" "__data" data len 3 0)))
      (put cmds (mo-segment "__LINKEDIT" link (+ (mo-n info) siglen) 1 ""))
      (put cmds (mo-library 13 (cat3 "@rpath/" uuid ".eln")))
      (put cmds (mo-library 12 "/usr/lib/libSystem.B.dylib"))
      (put cmds (cat3 (mo-w4 2147483682 48 0 0)
                      (mo-w4 (if (= u 0) 0 link) (mo-n bindings) 0 0)
                      (mo-w4 0 0 exportoff (mo-n trie))))
      (put cmds (cat (mo-w4 2 24 symoff (+ n u)) (mo-w2 soff (mo-n (get table 0)))))
      (put cmds (cat3 (mo-w4 11 80 0 0) (mo-w4 0 n n u) (mo-zeros 48)))
      (put cmds (cat (mo-w2 27 24) uuid))
      (put cmds (cat (mo-w4 50 24 1 851968) (mo-w2 851968 0)))
      (put cmds (mo-w4 29 16 sigoff siglen))
      (let* ((commands (join cmds ""))
             (hdr (cat3 (mo-w4 4277009103 16777228 0 6)
                        (mo-w4 (size cmds) (mo-n commands) 1048709 0) commands))
             (prefix (cat (mo-pad hdr 1024) body)))
        (require (= sigoff (mo-n prefix)) "Mach-O: signature offset")
        (cat prefix (mo-sign ident prefix data))))))
(defun mo-write ((m node) (path str)) unit
  (let* ((hex (mo-image m)) (written (console "write-hex-new" (cat3 path "\n" hex))))
    (require (= written (decimal (mo-n hex))) "Mach-O: short output")))
