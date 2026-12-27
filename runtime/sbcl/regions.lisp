; SBCL 2.6.11 src/runtime/gencgc-alloc-region.h, alloc.c and
; src/compiler/arm64/macros.lisp. See compiler/sbcl/COPYING and CREDITS.
; The first two words must remain adjacent for the ARM64 LDP.
(defun sb_region_stride () i64 24)
(defun sb_region_count () i64 6)
(defun sb_region_offset ((id i64)) i64 (* id (sb_region_stride)))
(defun sb_region_index ((cons0 bool)) i64 (if cons0 5 0))
(defun sb_region_empty_word ((offset i64)) i64 (if (= offset 16) 0 4096))
(defun sb_region_used ((start i64) (free0 i64)) i64 (if (= start 0) 0 (- free0 start)))
(defun sb_region_contains ((start i64) (free0 i64) (address i64)) bool
  (and (/= start 0) (>= address start) (< address free0)))
(defun sb_region_request ((free0 i64) (end i64) (n i64)) i64
  (if (and (> n 0) (<= n (- end free0))) (+ free0 n) 0))
; Offsets in arena_state. The token follows the cons and mixed regions.
(defun sb_arena_offset ((cons0 bool)) i64 (if cons0 0 (sb_region_stride)))
(defun sb_arena_token_offset () i64 (* 2 (sb_region_stride)))
(defun sb_thread_tlab_slot ((cons0 bool) (system bool)) i64
  (if system (if cons0 41 38) (if cons0 11 14)))
