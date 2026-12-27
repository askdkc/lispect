; SBCL 2.6.11 src/compiler/arm64/insts.lisp LOAD-CONSTANT.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; The TN index is a byte offset into the boxed header. The label passed
; to the chooser is the segment origin, not the current function label.
(defun ac-delta ((fn node) (position i64) (shrink i64)) i64
  (let ((origin (pos (at (at fn 0) 2))))
    (- (+ (if (> origin position) (- origin shrink) origin) (pos (at fn 2)))
       (+ (pos (at fn 1)) position))))
(defun ac-words ((s node) (rd i64) (delta i64) (short bool)) node
  (cond ((or (< rd 0) (>= rd 31) (/= (logand delta 3) 0)) (ci-bad s "invalid constant address"))
        (short
         (if (s64-fits-signed? delta 21)
           (one "words" (iv-num (+ 1476395008 (shl (logand (shr delta 2) 524287) 5) rd)))
           (ci-bad s "constant outside LDR literal range")))
        (else
         (let* ((pages (dt-min 4095 (shr (if (< delta 0) (- delta) delta) 12))) (high (shl pages 12))
                (low (if (< delta 0) (+ delta high) (- delta high)))
                (adr (+ 268435456 (shl (logand low 3) 29) (shl (logand (shr low 2) 524287) 5) rd))
                (adjust (+ (if (< delta 0) 3506438144 2432696320) 4194304 (shl pages 10) (shl rd 5) rd))
                (load (+ 4181721088 (shl rd 5) rd)))
           (if (s64-fits-signed? low 21) (add (two "words" (iv-num adr) (iv-num adjust)) (iv-num load))
             (ci-bad s "constant outside ADR adjustment range"))))))
(defun ac-inline ((s node) (seg node) (rd i64) (label node)) node
  (set-at! label 4 (node "t"))
  (ac-choice s seg rd (iv-num 0) (iv-num 0) label))
(defun ac-reserve ((s node) (seg node) (rd i64) (offset node) (header node)) node
  (ac-choice s seg rd offset header (at seg 12)))
(defun ac-choice ((s node) (seg node) (rd i64) (offset node) (header node) (label node)) node
  (let* ((note (tn-record "sb-assem::chooser" 6))
         (fn (add (add (two "arm64-constant" label header) offset) (iv-num rd))))
    (cond ((or (< rd 0) (>= rd 31) (not (integer? (tag offset))) (< (pos offset) 0)
               (and (same-node? label (at seg 12)) (>= (pos offset) (pos header))) (/= (logand (pos offset) 7) 0))
           (ci-bad s "invalid constant pool offset"))
          (else
           (set-at! note 3 (iv-num 12)) (set-at! note 4 (iv-num 2))
           (set-at! note 5 fn) (set-at! note 6 fn) (sg-reserve s seg note)))))
(defun ac-shrink ((s node) (seg node) (note node) (delta i64)) bool
  (let ((fn (at note 5)))
    (if (not (s64-fits-signed? (ac-delta fn (pos (at note 2)) delta) 21)) false
      (let ((patch (tn-record "sb-assem::back-patch" 4)) (short (copy fn)))
        (set-tag! short "arm64-constant-short")
        (set-at! patch 3 (iv-num 4)) (set-at! patch 4 short)
        (sg-reserve s seg patch) true))))
(defun ac-patch ((s node) (seg node) (fn node) (position node)) unit
  (let ((words (ac-words s (pos (at fn 3)) (ac-delta fn (pos position) 0) (= (tag fn) "arm64-constant-short"))))
    (when (ci-ok s)
      (each words (lambda ((word node)) unit (as-bytes s seg 4 (pos word) false) (progn0))))))
