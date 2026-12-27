; SBCL 2.6.11 src/assembly/assemfile.lisp PARSE-REG-SPEC,
; ARG-OR-RES-SPEC and EMIT-ASSEMBLE-VOP. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun mr64-reg ((kind node) (name node) (scs node) (offset node) (temp node)) node
  (let ((v (tn-record "sb-c::reg-spec" 5)))
    (set-at! v 1 kind) (set-at! v 2 name) (set-at! v 3 temp)
    (set-at! v 4 scs) (set-at! v 5 offset) v))
(defun mr64-parse ((s node) (kind node) (name node) (scs node) (offset node)) node
  (let* ((k (ci-kw kind)) (idx (ci-first offset 1)) (vm (ci-package s "sb-vm"))
         (actual (if (= (ci-kw (ci-car offset)) "lisp-reg")
                   (if (and (integer? (tag idx)) (>= (pos idx) 0) (< (pos idx) 4))
                     (iv-num (+ 10 (pos idx))) (ci-nil)) offset)))
    (if (ci-has " arg temp res " k)
      (mr64-reg kind name scs actual (if (= k "temp") (ci-nil) (ci-intern vm (cat (ci-name name) "-arg-temp"))))
      (ci-type-error s "assembly register kind"))))
(defun mr64-arg-form ((s node) (v node)) node
  (let* ((scs (at v 4)) (end (if (= (ci-kw (at v 1)) "res") (ci-nil)
                                (ci-two (ci-keyword s "target") (at v 3)))))
    (dl-pair (at v 2) (dl-pair (ci-keyword s "scs") (dl-pair (if (ci-pair scs) scs (ci-one scs)) end)))))
(defun mr64-offset ((s node) (offset node)) node
  (if (dl-number? offset) offset
    (let* ((name (ci-name offset)) (regs (vm64-registers))
           (id (fold (i 0 (size regs)) (k -1) (if (= (cat (get regs i) "-offset") name) i k))))
      (if (< id 0) (ci-error s "error" (cat "unknown register offset " name)) (iv-num id)))))
(defun mr64-parse-row ((s node) (item node)) node
  (let* ((vm (ci-package s "sb-vm")) (spec (at item 2))
         (scs (if (= (tag spec) "(")
                (fold (i 0 (size spec)) (list0 (ci-nil))
                  (dl-pair (ci-intern vm (get spec (- (- (size spec) 1) i))) list0))
                (ci-intern vm (tag spec)))))
    (mr64-parse s (ci-keyword s (slice (get item 0) 1 (bytes (get item 0))))
                (ci-intern vm (get item 1)) scs (mr64-offset s (at item 3)))))
(defun mr64-groups ((s node) (decl node)) node
  (let ((groups (add (two "groups" (node "args") (node "results")) (node "temps"))))
    (each (at decl (- (size decl) 1)) (lambda ((item node)) unit
      (let ((slot (cond ((= (get item 0) ":arg") 0) ((= (get item 0) ":res") 1) (else 2))))
        (push! (at groups slot) (mr64-parse-row s item)))))
    groups))
(defun mr64-operand ((s node) (reg node) (kind str) (i i64)) node
  (let* ((arg (= kind "argument")) (v (va-operand (at reg 2) (ci-keyword s kind) i (ci-nil) (ci-nil) (ci-yes))))
    (when arg (set-at! v 3 (at reg 3)))
    (set-at! v 9 (if (ci-pair (at reg 4)) (at reg 4) (ci-one (at reg 4)))) v))
(defun mr64-temp ((s node) (reg node) (i i64)) node
  (let* ((kind (ci-kw (at reg 1))) (arg (= kind "arg")) (res (= kind "res"))
         (name (if (or arg res) (at reg 3) (at reg 2)))
         (v (va-operand name (ci-keyword s "temporary") i (ci-nil) (ci-nil) (ci-yes))))
    (when res (set-at! v 3 (at reg 2)))
    (set-at! v 5 (iv-num (cond (arg (+ 65536 i)) (res 131074) (else 131073))))
    (set-at! v 6 (iv-num (cond (arg 131074) (res (+ 196608 i)) (else 131075))))
    (set-at! v 9 (sd-first (at reg 4))) (set-at! v 10 (at reg 5)) v))
(defun mr64-operands ((s node) (groups node)) node
  (let* ((ops (node "operands")) (vm (ci-package s "sb-vm"))
         (lr (mr64-reg (ci-keyword s "temp") (ci-intern vm "routine-lr")
                       (ci-intern vm "non-descriptor-reg") (iv-num 30) (ci-nil)))
         (link (mr64-temp s lr 0)))
    (fold (k 0 2) (i 0)
      (let ((items (at groups k)))
        (fold (j 0 (size items)) (n 0)
          (push! ops (mr64-operand s (at items j) (if (= k 0) "argument" "result") j)) n)) i)
    (set-at! link 5 (iv-num 131072)) (set-at! link 6 (iv-num 131073))
    (push! ops link)
    (fold (k 0 3) (i 0)
      (let* ((items (at groups (cond ((= k 0) 1) ((= k 1) 2) (else 0)))) (n (size items)))
        (fold (j 0 n) (m 0)
          (let ((idx (- (- n 1) j))) (push! ops (mr64-temp s (at items idx) idx))) m)) i)
    ops))
(defun mr64-temps ((s node) (ops node) (start i64)) node
  (fold (i start (size ops)) (out (node "vector"))
    (let* ((v (at ops i)) (sc (vp-ref s "sc-number-or-lose" (at v 9))))
      (if (ci-ok s) (add out (iv-num (ve-temp (pos sc) (at v 10)))) out))))
