; SBCL 2.6.11 src/compiler/{codegen,assem,dump,arm64/vm}.lisp and
; src/code/load.lisp. CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. The flavor table is for non-linkage-space ARM64.
(defun fx-kinds () node
  (read-all "absolute cond-branch uncond-branch layout-id ubfm-imms pc-relative pc-relative-ldr-str ldr-str move-wide"))
(defun fx-flavors () node
  (read-all "assembly-routine card-table-index-mask symbol-tls-index foreign foreign-dataref code-object layout immobile-symbol layout-id"))
(defun fx-index ((names node) (value node)) i64
  (let ((key (ci-kw value)))
    (fold (i 0 (size names)) (id -1) (if (= (get names i) key) i id))))
(defun fx-pack ((s node) (offset node) (kind node) (flavor node) (data node)) node
  (let ((k (fx-index (fx-kinds) kind)) (f (fx-index (fx-flavors) flavor)))
    (cond ((or (< k 0) (< f 0)) (ci-bad s "unknown fixup kind or flavor"))
          ((not (and (sx-fixnum? data) (>= (pos data) 0) (< (pos data) 256)
                     (dl-number? offset) (not (dl-neg? (tag offset)))))
           (ci-type-error s "invalid fixup payload"))
          (else (dl-add (dl-scale offset 2 16) (iv-num (+ k (shl f 4) (shl (pos data) 8))))))))
(defun fx-unpack ((s node) (word node)) node
  (let* ((bits (cn-low-word word)) (k (logand bits 15)) (kinds (fx-kinds)))
    (if (or (not (dl-number? word)) (dl-neg? (tag word)) (>= k (size kinds)))
      (ci-type-error s "invalid packed fixup")
      (add (add (two "values" (bn-shift word -16) (ci-keyword s (get kinds k)))
                (iv-num (logand (shr bits 4) 15))) (iv-num (logand (shr bits 8) 255))))))
(defun fx-new ((name node) (flavor node) (offset node)) node
  (add (add (two "struct" (node "sb-c::fixup") name) flavor) offset))
(defun fx-note ((kind node) (fixup node) (posn node)) node
  (add (add (two "struct" (node "sb-c::fixup-note") kind) fixup) posn))
(defun fx-reserve ((s node) (seg node) (size0 i64) (fn node)) node
  (let ((note (tn-record "sb-assem::back-patch" 4)))
    (set-at! note 3 (iv-num size0)) (set-at! note 4 fn) (sg-reserve s seg note)))
(defun fx-record ((s node) (seg node) (kind node) (fixup node)) node
  (fx-reserve s seg 0 (two "ir2-fixup" kind fixup)))
(defun fx-lispwords ((s node) (seg node) (items node) (header node)) node
  (each items (lambda ((v node)) unit
    (when (ci-ok s)
      (cond ((integer? (tag v)) (as-bytes s seg 8 (cn-low-word v) false) (progn0))
            ((and (= (tag v) "struct") (= (get v 0) "sb-assem::label"))
             (fx-record s seg (ci-keyword s "absolute") (fx-new (ci-nil) (ci-keyword s "code-object") (iv-num 0)))
             (set-at! v 4 (node "t"))
             (fx-reserve s seg 8 (two "ir2-label-address" v header)) (progn0))
            (else (ci-type-error s "invalid .LISPWORDS item") (progn0))))))
  (node "values"))
(defun fx-patch ((s node) (seg node) (fn node) (position node)) unit
  (let ((skew (pos (at seg 10))))
    (if (= (tag fn) "ir2-fixup")
      (let ((note (fx-note (at fn 0) (at fn 1) (iv-num (- (pos position) skew)))))
        (set-at! seg 24 (dl-pair note (at seg 24))))
      (let ((target (at (at fn 0) 2)))
        (if (not (integer? (tag target))) (progn (ci-error s "error" "undefined data label") (progn0))
          (progn (as-bytes s seg 8 (- (+ (pos (at fn 1)) (pos target)) (+ skew 15)) false) (progn0)))))))
(defun fx-reapply ((s node) (notes node)) node
  (let ((p (dl-box notes)) (locations (dl-box (ci-nil))))
    (while (and (ci-more p) (ci-budget s))
      (let ((note (ci-pop p)))
        (when (= (ci-kw (at (at note 2) 2)) "card-table-index-mask")
          (set-at! locations 0 (dl-pair (at note 3) (at locations 0))))))
    (dv-pack-locs s (ci-pack s (at locations 0)) (node "args") (node "args"))))
