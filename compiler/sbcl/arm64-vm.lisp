; SBCL 2.6.11 src/compiler/arm64/vm.lisp, generic/vm-macs.lisp
; and vop.lisp. CMUCL public domain. See COPYING and CREDITS.
; Darwin reserves x18. Threaded SBCL dedicates x21 to THREAD.
(defun vm64-registers () node
  (read-all "nl0 nl1 nl2 nl3 nl4 nl5 nl6 nl7 nl8 tmp r0 r1 r2 r3 r4 r5 r6 r7
             reserved r9 r10 thread lexenv nargs nfp ocfp null csp cardtable cfp lr zr"))
(defun vm64-descriptors () node (read-all "10 11 12 13 14 15 16 17 19 20 22"))
(defun vm64-nondescriptors () node (read-all "0 1 2 3 4 5 6 7 8 23 24 25 30"))
(defun vm64-pairs ((registers node)) node
  (let ((i (iv-num 0)) (out (node "offsets")))
    (while (< (+ (pos i) 1) (size registers))
      (let ((reg (at registers (pos i))))
        (move i (+ (pos i) 1))
        (when (= (pos (at registers (pos i))) (+ (pos reg) 1))
          (push! out reg) (move i (+ (pos i) 1)))))
    out))
(defun vm64-locations ((offsets node)) i64
  (fold (i 0 (size offsets)) (mask 0) (logior mask (shl 1 (pos (at offsets i))))))
(defun vm64-mask ((kind str)) i64
  (cond ((= kind "all") 4294967295)
        ((= kind "descriptors") (vm64-locations (vm64-descriptors)))
        ((= kind "raw") (vm64-locations (vm64-nondescriptors)))
        ((= kind "pairs") (vm64-locations (vm64-pairs (vm64-nondescriptors))))
        ((= kind "any") (logior (vm64-mask "raw") (vm64-mask "descriptors")))
        (else 0)))
(defun vm64-bases () node
  (read-all "(registers finite 32) (control-stack unbounded 2) (non-descriptor-stack unbounded 0)
             (constant non-packed 0) (immediate-constant non-packed 0) (float-registers finite 32)"))
; NAME, storage base, element size, alignment, register group, alternate
; storage class, constant classes. The order matters for unfixed numbers.
(defun vm64-classes ((simd bool)) node
  (let ((rows (read-all "(constant constant) (immediate immediate-constant) (control-stack control-stack)
       (any-reg registers 1 1 any control-stack immediate)
       (descriptor-reg registers 1 1 descriptors control-stack constant immediate)
       (32-bit-reg registers 1 1 all)
       (signed-stack non-descriptor-stack) (unsigned-stack non-descriptor-stack)
       (signed-128-stack non-descriptor-stack 2) (character-stack non-descriptor-stack)
       (sap-stack non-descriptor-stack) (single-stack non-descriptor-stack)
       (double-stack non-descriptor-stack) (complex-single-stack non-descriptor-stack)
       (complex-double-stack non-descriptor-stack 2 2)
       (int-neon-stack non-descriptor-stack 2 2) (double-neon-stack non-descriptor-stack 2 2)
       (single-neon-stack non-descriptor-stack 2 2)
       (character-reg registers 1 1 raw character-stack immediate)
       (sap-reg registers 1 1 raw sap-stack immediate)
       (signed-reg registers 1 1 raw signed-stack immediate)
       (unsigned-reg registers 1 1 raw unsigned-stack immediate)
       (signed-128-reg registers 2 1 pairs signed-128-stack)
       (non-descriptor-reg registers 1 1 raw) (fp-immediate immediate-constant)
       (single-reg float-registers 1 1 all single-stack fp-immediate)
       (double-reg float-registers 1 1 all double-stack fp-immediate)
       (complex-single-reg float-registers 1 1 all complex-single-stack fp-immediate)
       (complex-double-reg float-registers 1 1 all complex-double-stack fp-immediate)
       (neon-reg float-registers 1 1 all)
       (int-neon-reg float-registers 1 1 all int-neon-stack fp-immediate)
       (double-neon-reg float-registers 1 1 all double-neon-stack fp-immediate)
       (single-neon-reg float-registers 1 1 all single-neon-stack fp-immediate)
       (catch-block control-stack 8) (unwind-block control-stack 7) (zero immediate-constant)")))
    (fold (i 0 (size rows)) (out (node "classes"))
      (let ((row (at rows i)))
        (if (or simd (not (repl-contains (get row 0) "neon"))) (add out row) out)))))
(defun vm64-fixed ((name str)) i64
  (cond ((= name "descriptor-reg") 0) ((= name "control-stack") 1)
        ((= name "signed-reg") 2) ((= name "constant") 3) ((= name "any-reg") 4) (else -1)))
(defun vm64-number ((classes node)) node
  (let ((table (ci-table 63)))
    (fold (i 0 (size classes)) (next 5)
      (let* ((name (get (at classes i) 0)) (fixed (vm64-fixed name)) (id (if (< fixed 0) next fixed)))
        (require (and (< id 61) (not (found (ci-get table name)))) "invalid storage class number")
        (ci-put table name (iv-num id))
        (if (< fixed 0) (+ next 1) next)))
    table))
