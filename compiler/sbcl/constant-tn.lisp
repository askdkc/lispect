; SBCL 2.6.11 src/compiler/tn.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun vt-live ((s node) (component node) (tn node)) node
  (if (/= (ci-kw (at tn 2)) "normal") (ci-type-error s "expected a normal TN")
    (progn (set-at! tn 2 (ci-keyword s "component"))
           (set-at! component 6 (dl-pair tn (at component 6))) tn)))
(defun vt-chain ((component node) (index i64) (tn node)) node
  (set-at! tn 6 (at component index)) (set-at! component index tn) tn)
(defun vt-alias ((s node) (component node) (tn node) (bits node)) node
  (let* ((number (iv-num (+ (pos (at component 1)) 1))) (kind (ci-keyword s "alias"))
         (alias (tn-make number kind (at tn 3) (ci-nil) bits)))
    (set-at! component 1 number) (set-at! alias 15 tn) (set-at! alias 4 (at tn 4))
    (set-at! tn 20 kind) (vt-chain component 13 alias)))
; The component constant vector reserves slot zero. MAKE-LOAD-TIME-VALUE-TN
; always allocates a slot. Other load-time records share a matching entry.
(defun vt-find-load ((s node) (vector node) (kind node) (info node)) node
  (let ((data (at vector 1)) (n (pos (at vector 0))))
    (fold (i 1 n) (index (missing))
      (let ((entry (at data i)))
        (if (and (not (found index)) (ci-pair entry) (se-eq kind (ci-car entry))
                 (let ((payload (ci-first entry 1)))
                   (or (se-eq payload info) (and (ci-pair info) (ci-equal s payload info)))))
          (iv-num i) index)))))
(defun vt-load ((s node) (c node) (tn node) (kind node) (info node) (ty node) (share bool)) node
  (let* ((v (at c 11)) (hit (if share (vt-find-load s v kind info) (missing)))
         (offset (if (found hit) hit (sh-vector-op s "vector-push-extend" (ci-two kind info) v))))
    (if (not (ci-ok s)) (ci-nil)
      (progn (set-at! tn 17 offset) (set-at! tn 4 ty) (vt-chain c 5 tn)))))
; A non-boxed floating constant has no assigned SC until representation
; selection. NIL follows the separate wired-register path.
(defun vt-scn ((imm node) (force bool)) node
  (cond ((ci-null imm) (iv-num 3)) ((= (tag imm) "5") imm)
        (force (iv-num 3)) (else (ci-nil))))
(defun vt-record ((s node) (c node) (tn node) (leaf node) (pool bool)) node
  (let ((value (at leaf 8)))
    (when (and pool (not (and (= (tag value) "single") (= (cn-float-bits value) 0))))
      (set-at! tn 17 (sh-vector-op s "vector-push-extend" leaf (at c 11))))
    (if (not (ci-ok s)) (ci-nil)
      (progn
        (unless (ci-null (at tn 16)) (set-at! leaf 7 tn))
        (set-at! tn 4 (at leaf 4)) (set-at! tn 5 leaf)
        (vt-chain c 5 tn)))))
