(defun lp_ascii ((c i64)) i64 (if (and (/= (if (<= 0 c) 1 0) 0) (/= (if (< c 128) 1 0) 0)) 1 0))
(defun lp_ctrl ((c i64)) i64 (if (/= (if (= (lp_ascii c) 0) 1 0) 0) (logior c 67108864) (if (/= (if (and (/= (if (>= (logand c 127) 64) 1 0) 0) (/= (if (< (logand c 127) 96) 1 0) 0)) 1 0) 0) (if (/= (if (and (/= (if (>= (logand c 127) 65) 1 0) 0) (/= (if (<= (logand c 127) 90) 1 0) 0)) 1 0) 0) (logior (logior (logand (logand c 127) (logxor 96 -1)) 33554432) (logand (logand c (logxor 127 -1)) (logxor 67108864 -1))) (logior (logand (logand c 127) (logxor 96 -1)) (logand (logand c (logxor 127 -1)) (logxor 67108864 -1)))) (if (/= (if (and (/= (if (>= (logand c 127) 97) 1 0) 0) (/= (if (<= (logand c 127) 122) 1 0) 0)) 1 0) 0) (logior (logand (logand c 127) (logxor 96 -1)) (logand (logand c (logxor 127 -1)) (logxor 67108864 -1))) (if (/= (if (>= (logand c 127) 32) 1 0) 0) (logior (logior (logand c 127) 67108864) (logand (logand c (logxor 127 -1)) (logxor 67108864 -1))) (logior (logand c 127) (logand (logand c (logxor 127 -1)) (logxor 67108864 -1))))))))
(defun lp_scroller ((em_position i64) (em_portion i64) (em_whole i64) (position i64) (portion i64) (whole i64)) i64 (if (and (/= (if (and (/= (if (and (/= (if (= em_position position) 1 0) 0) (/= (if (= em_portion portion) 1 0) 0)) 1 0) 0) (/= (if (= em_whole whole) 1 0) 0)) 1 0) 0) (/= (if (/= portion whole) 1 0) 0)) 1 0))
(defun lp_marked ((workingtext i64)) i64 (if (/= workingtext 0) 1 0))
(defun lp_fullscreen ((fs_is_native i64) (nonfs_window i64) (style i64) (nswindowstylemaskfullscreen i64)) i64 (if (/= (if (= fs_is_native 0) 1 0) 0) (if (/= nonfs_window 0) 1 0) (if (/= (logand style nswindowstylemaskfullscreen) 0) 1 0)))
(defun lp_ns_key ((code i64)) i64 (cond ((= code 63273) 65360) ((= code 63234) 65361) ((= code 63232) 65362) ((= code 63235) 65363) ((= code 63233) 65364) ((= code 63276) 65365) ((= code 63277) 65366) ((= code 63275) 65367) ((= code 63274) 65368) ((= code 63297) 65376) ((= code 63288) 65377) ((= code 63289) 65291) ((= code 63298) 65378) ((= code 63271) 65379) ((= code 63299) 65381) ((= code 63300) 65382) ((= code 63285) 65383) ((= code 63301) 65384) ((= code 63302) 65386) ((= code 63282) 65387) ((= code 63236) 65470) ((= code 63237) 65471) ((= code 63238) 65472) ((= code 63239) 65473) ((= code 63240) 65474) ((= code 63241) 65475) ((= code 63242) 65476) ((= code 63243) 65477) ((= code 63244) 65478) ((= code 63245) 65479) ((= code 63246) 65480) ((= code 63247) 65481) ((= code 63248) 65482) ((= code 63249) 65483) ((= code 63250) 65484) ((= code 63251) 65485) ((= code 63252) 65486) ((= code 63253) 65487) ((= code 63254) 65488) ((= code 63255) 65489) ((= code 63256) 65490) ((= code 63257) 65491) ((= code 63258) 65492) ((= code 63259) 65493) ((= code 8) 65288) ((= code 127) 65535) ((= code 63272) 65439) ((= code 9) 65289) ((= code 25) 65289) ((= code 13) 65293) ((= code 10) 65293) ((= code 3) 65421) ((= code 2097217) 65454) ((= code 2097219) 65450) ((= code 2097221) 65451) ((= code 2097227) 65455) ((= code 2097230) 65453) ((= code 2097233) 65469) ((= code 2097234) 65456) ((= code 2097235) 65457) ((= code 2097236) 65458) ((= code 2097237) 65459) ((= code 2097238) 65460) ((= code 2097239) 65461) ((= code 2097240) 65462) ((= code 2097241) 65463) ((= code 2097243) 65464) ((= code 2097244) 65465) ((= code 27) 65307) (else 0)))
(defun lp_glyph_step ((hashval i64) (code i64) (face i64) (pad i64) (kind i64)) i64 (logand (+ (+ (+ (+ (logand (+ (shl hashval 4) (shr hashval 24)) 268435455) code) face) pad) (shl kind 2)) 4294967295))
(defun lp_syntax_flags_comstart_first ((flags i64)) i64 (if (/= (logand (shr flags 16) 1) 0) 1 0))
(defun lp_syntax_flags_comstart_second ((flags i64)) i64 (if (/= (logand (shr flags 17) 1) 0) 1 0))
(defun lp_syntax_flags_comend_first ((flags i64)) i64 (if (/= (logand (shr flags 18) 1) 0) 1 0))
(defun lp_syntax_flags_comend_second ((flags i64)) i64 (if (/= (logand (shr flags 19) 1) 0) 1 0))
(defun lp_syntax_flags_comstartend_first ((flags i64)) i64 (if (/= (if (/= (logand flags 327680) 0) 1 0) 0) 1 0))
(defun lp_syntax_flags_prefix ((flags i64)) i64 (if (/= (logand (shr flags 20) 1) 0) 1 0))
(defun lp_syntax_flags_comment_styleb ((flags i64)) i64 (if (/= (logand (shr flags 21) 1) 0) 1 0))
(defun lp_syntax_flags_comment_stylec ((flags i64)) i64 (if (/= (logand (shr flags 23) 1) 0) 1 0))
(defun lp_syntax_flags_comment_stylec2 ((flags i64)) i64 (logand (shr flags 22) 2))
(defun lp_syntax_flags_comment_nested ((flags i64)) i64 (if (/= (logand (shr flags 22) 1) 0) 1 0))
(defun lp_syntax_flags_comment_style ((flags i64) (other_flags i64)) i64 (logior (logior (lp_syntax_flags_comment_styleb flags) (lp_syntax_flags_comment_stylec2 flags)) (lp_syntax_flags_comment_stylec2 other_flags)))
(defun lp_fixnum_abs ((n i64)) i64 (if (< n 0) (- 0 n) n))
(defun lp_ceiling2 ((n i64) (d i64)) i64 (+ (/ n d) (logand (if (/= (rem n d) 0) 1 0) (if (= (if (< n 0) 1 0) (if (< d 0) 1 0)) 1 0))))
(defun lp_floor2 ((n i64) (d i64)) i64 (- (/ n d) (logand (if (/= (rem n d) 0) 1 0) (if (/= (if (< n 0) 1 0) (if (< d 0) 1 0)) 1 0))))
(defun lp_truncate2 ((n i64) (d i64)) i64 (/ n d))
(defun lp_round2 ((n i64) (d i64)) i64 (if (/= (if (< (- (lp_fixnum_abs d) (lp_fixnum_abs (rem n d))) (+ (lp_fixnum_abs (rem n d)) (logand (/ n d) 1))) 1 0) 0) (+ (/ n d) (if (/= (if (= (if (/= (if (< d 0) 1 0) 0) 1 0) (if (/= (if (< (rem n d) 0) 1 0) 0) 1 0)) 1 0) 0) 1 (- 0 1))) (/ n d)))
(defun lp_ct_hash_rgb ((r i64) (g i64) (b i64)) i64 (logand (logxor (logxor (shl r 16) (shl g 8)) b) 4294967295))
(defun lp_sweep_end ((lim i64) (start i64) (bits_per_bits_word i64)) i64 (if (/= (if (> (- lim start) bits_per_bits_word) 1 0) 0) (+ bits_per_bits_word start) (+ (- lim start) start)))
(defun lp_process_readable ((flags i64) (for_read i64) (keyboard_fd i64)) i64 (if (and (/= (if (/= (logand flags for_read) 0) 1 0) 0) (/= (if (= (logand flags keyboard_fd) 0) 1 0) 0)) 1 0))
(defun lp_gap_valid ((at_byte i64) (target i64) (end_byte i64) (gap i64) (limit i64)) i64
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
                                 (logior (logxor c 2) (logxor d 2))))) 1 0))
