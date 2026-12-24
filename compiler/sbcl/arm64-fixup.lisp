; SBCL 2.6.11 src/compiler/arm64/insts.lisp FIXUP-CODE-OBJECT.
; Derived from CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. Patch instruction words before linking.
; The object address is represented by a section-relative byte origin.
(defun s64-field ((word i64) (start i64) (width i64) (v i64)) i64
  (let ((mask (shl (- (shl 1 width) 1) start)))
    (logior (logand word (logxor mask -1)) (logand mask (shl v start)))))
(defun s64-fits-signed? ((v i64) (bits i64)) bool
  (let ((limit (shl 1 (- bits 1)))) (and (>= v (- limit)) (< v limit))))
(defun s64-branch ((word i64) (pc i64) (target i64) (conditional bool)) i64
  ; Lispect's ARM emitter counts words. SBCL's displacement is already
  ; divided by instruction size when inserted into imm19 or imm26.
  (let ((delta (- target pc)) (width (if conditional 19 26)))
    (require (s64-fits-signed? delta width) "ARM64 branch displacement out of range")
    (s64-field word (if conditional 5 0) width delta)))
(defun s64-move-wide ((word i64) (half i64)) i64
  (require (and (>= half 0) (< half 65536)) "invalid ARM64 move-wide immediate")
  (s64-field word 5 16 half))
(defun s64-adrp ((word i64) (pc i64) (target i64)) i64
  (let ((pages (- (shr target 12) (shr pc 12))))
    (require (s64-fits-signed? pages 21) "ARM64 page displacement out of range")
    (s64-field (s64-field word 29 2 pages) 5 19 (shr pages 2))))
(defun s64-ldr-str ((word i64) (offset i64)) i64
  (require (and (= (logand offset 7) 0) (>= offset 0) (< offset 32768))
           "invalid ARM64 64-bit load/store offset")
  (s64-field word 10 12 (shr offset 3)))
(defun s64-page-pair ((first i64) (second i64) (pc i64) (target i64) (load-store bool)) node
  (let ((lo (logand target 4095)))
    (two "words" (iv-num (s64-adrp first pc target))
         (iv-num (if load-store (s64-ldr-str second lo) (s64-field second 10 12 lo))))))
(defun s64-ubfm-imms ((word i64) (card-shift i64) (index-bits i64)) i64
  (let ((last (- (+ card-shift index-bits) 1)))
    (require (and (>= last 0) (< last 64)) "invalid card index width")
    (s64-field word 10 6 last)))
(defun s64-absolute ((lo i64) (hi i64) (value i64)) node
  (let ((v (+ (logior (shl hi 32) lo) value)))
    (two "words" (iv-num (logand v 4294967295)) (iv-num (logand (shr v 32) 4294967295)))))
(defun s64-fixup ((code node) (origin i64) (offset i64) (value i64) (kind str) (card-shift i64)) unit
  (require (and (>= offset 0) (= (rem offset 4) 0) (< (shr offset 2) (size code)))
           "invalid ARM64 fixup offset")
  (let* ((i (shr offset 2)) (word (pos (at code i))) (pc (+ origin offset)))
    (cond ((or (= kind "cond-branch") (= kind "uncond-branch"))
           (require (= (logand (- value pc) 3) 0) "unaligned ARM64 branch")
           (set-at! code i (iv-num (s64-branch word 0 (shr (- value pc) 2) (= kind "cond-branch")))))
          ((or (= kind "absolute") (= kind "pc-relative") (= kind "pc-relative-ldr-str"))
           (require (< (+ i 1) (size code)) "truncated ARM64 fixup pair")
           (let* ((next (pos (at code (+ i 1))))
                  (pair (if (= kind "absolute") (s64-absolute word next value)
                          (s64-page-pair word next pc value (= kind "pc-relative-ldr-str")))))
             (set-at! code i (at pair 0)) (set-at! code (+ i 1) (at pair 1))))
          ((= kind "layout-id") (set-at! code i (iv-num (logand value 4294967295))))
          ((= kind "move-wide") (set-at! code i (iv-num (s64-move-wide word value))))
          ((= kind "ldr-str") (set-at! code i (iv-num (s64-ldr-str word value))))
          ((= kind "ubfm-imms") (set-at! code i (iv-num (s64-ubfm-imms word card-shift value))))
          (else (error "unknown ARM64 fixup")))))
