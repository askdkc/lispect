; SBCL src/compiler/meta-vmdef.lisp REGISTER-VOP-PARSE. The slot order
; on the wire is not DEFSTRUCT order. Slot 9 (OPERANDS) is reconstructed.
; CMUCL public domain. See COPYING and CREDITS.
(defun vr-slots () node
  (read-all "13 4 28 17 31 30 12 16 29 15 11 22 3 25 7 8 27 2 21 23 10 14 5 26 1 6 24 18 19 20 32 33"))
(defun vr-operand-kind ((slot i64)) str
  (cond ((= slot 4) "argument") ((= slot 5) "result") ((= slot 6) "temporary")
        ((= slot 7) "more-argument") (else "more-result")))
(defun vr-operands ((p node)) node
  (let ((items (node "operands")))
    (each (read-all "4 7 5 8 6") (lambda ((slot node)) unit
      (let ((value (at p (pos slot))))
        (if (or (= (pos slot) 7) (= (pos slot) 8))
          (unless (ci-null value) (push! items value))
          (let ((cursor (dl-box value)))
            (while (ci-more cursor) (push! items (ci-pop cursor))))))))
    (dl-suffix items 0)))
(defun vr-decode-op ((s node) (spec node) (kind node)) node
  (let ((parts (ci-pack s spec)))
    (if (/= (size parts) 9) (ci-bad s "invalid serialized VOP operand")
      (let ((op (tn-record "sb-c::operand-parse" 12)))
        (set-at! op 1 (at parts 0)) (set-at! op 2 kind)
        (fold (i 1 9) (k 0) (set-at! op (+ i 2) (at parts i)) 0)
        op))))
(defun vr-encode-op ((op node)) node
  (let ((items (one "parts" (at op 1))))
    (fold (i 3 11) (k 0) (push! items (at op i)) 0)
    (dl-suffix items 0)))
(defun vr-map ((s node) (v node) (slot i64) (map-op (fn (node i64) node))) node
  (cond ((or (< slot 4) (> slot 8) (ci-null v)) v)
        ((>= slot 7) (funcall map-op v slot))
        (else
          (let ((out (node "specs")))
            (each (ci-pack s v) (lambda ((item node)) unit
              (when (ci-ok s) (push! out (funcall map-op item slot)))))
            (dl-suffix out 0)))))
(defun vr-encode ((s node) (p node)) node
  (let ((out (node "args")))
    (each (vr-slots) (lambda ((slot node)) unit
      (push! out (vr-map s (at p (pos slot)) (pos slot)
                  (lambda ((op node) (index i64)) node (vr-encode-op op))))))
    out))
(defun vr-decode ((s node) (args node) (intern (fn (node) node))) node
  (let ((p (tn-record "sb-c::vop-parse" 33)) (slots (vr-slots)))
    (if (/= (size args) (size slots)) (ci-bad s "register-vop-parse arity")
      (progn
        (fold (i 0 (size args)) (k 0)
          (when (ci-ok s)
            (let ((slot (pos (at slots i))))
              (set-at! p slot (vr-map s (at args i) slot (lambda ((spec node) (index i64)) node
                (let ((op (vr-decode-op s spec (ci-keyword s (vr-operand-kind index)))))
                  (if (ci-ok s) (funcall intern op) (ci-nil)))))))) 0)
        (when (ci-ok s) (set-at! p 9 (vr-operands p)))
        p))))
