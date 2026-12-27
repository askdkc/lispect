; SBCL src/compiler/arm64/char.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
; Store VOP argument/result restrictions in the normal template table.
(defun ch64-type ((s node) (name str)) node
  (if (= name "*") (ci-cl-symbol s "*")
    (ci-two (ci-keyword s "or") (vp-ref s "primitive-type-or-lose" (vp-vm-name s name)))))
(defun ch64-costs ((s node) (ids str) (load bool) (prefer-raw bool)) node
  (let ((numbers (ci-var s "sb-c::*backend-sc-numbers*")) (costs (vp-nils 62)) (loads (vp-nils 62)))
    (each (read-all ids) (lambda ((id node)) unit
      (vc-class s numbers costs loads (at numbers (pos id)) load
                (iv-num (if (and prefer-raw (= (pos id) 4)) 1 0)))))
    (two "operands" costs loads)))
(defun ch64-template ((s node) (name node) (function node) (args node) (result-type node)
                      (flags str) (cost i64) (base bool)) unit
  (let* ((v (tn-record "sb-c::vop-info" 39)) (key (cat "%generate:" (ci-key name)))
         (arg-types (node "args")) (costs (node "args")) (loads (node "args")) (order (node "indices"))
         (count (size args)) (convert (= flags "")) (nresults (if convert 1 0)))
    (set-at! v 1 name)
    (fold (i 0 count) (k 0)
      (let* ((row (at args i)) (spec (ch64-type s (get row 0)))
             (cost (ch64-costs s (join (at row 1) " ") true convert)))
        (push! arg-types spec) (push! costs (at cost 0)) (push! loads (at cost 1))) k)
    (set-at! v 3 (dl-suffix arg-types 0))
    (set-at! v 14 (dl-suffix costs 0)) (set-at! v 18 (dl-suffix loads 0))
    (if convert
      (let ((result-cost (ch64-costs s (join (at result-type 1) " ") false true)))
        (set-at! v 4 (ci-one (ch64-type s (get result-type 0))))
        (set-at! v 15 (ci-one (at result-cost 0))) (set-at! v 19 (ci-one (at result-cost 1))))
      (set-at! v 4 (ci-two (ci-keyword s "conditional") (ci-keyword s flags))))
    (set-at! v 8 (ci-keyword s "fast-safe")) (set-at! v 9 (iv-num cost))
    (set-at! v 11 (iv-num 0)) (set-at! v 21 (one "builtin" (node key)))
    (set-at! v 23 (iv-num count)) (set-at! v 24 (iv-num nresults))
    (when base (set-at! v 25 (dl-vector (one "args" (iv-num (ve-temp 21 (ci-nil)))))) (push! order (iv-num 2)))
    (fold (i 0 (+ count nresults)) (k 0) (push! order (iv-num i)) k)
    (when base (push! order (iv-num 1)))
    (set-at! v 26 (dl-vector order))
    (set-at! v 33 (ci-one function)) (set-at! v 36 (iv-num -1))
    (tt-fill s v (ci-nil))
    (ci-put (at s 18) key (one "char-generator" (node (ci-name name))))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") name v)
    (vg-translate s v function)))
(defun ch64-install ((s node)) unit
  (let ((vm (ci-package s "sb-vm")) (base (ci-export-name (ci-package s "sb-kernel") "base-char-p")))
    (xm-private s "sb-vm" "char-immediate" "char-immediate-p")
    (each (read-all "(char-code ((character (19 4))) (positive-fixnum (4 21 2)))
                     (code-char ((positive-fixnum (4 2 21))) (character (19 4)))")
      (lambda ((row node)) unit
        (let ((name (ci-cl-symbol s (get row 0))))
          (ch64-template s name name (at row 1) (at row 2) "" 1 false))))
    (each (read-all "(char=/character char= eq) (char>/character char> gt) (char</character char< lt)")
      (lambda ((row node)) unit
        (ch64-template s (ci-intern vm (get row 0)) (ci-cl-symbol s (get row 1))
          (read-all "(character (19 4)) (character (19 4))") (ci-nil) (get row 2) 3 false)))
    (ch64-template s base base (read-all "(* (4 0))") (ci-nil) "eq" 4 true)
    (ch64-template s (ci-intern vm "base-char-p-character") base (read-all "(character (4))") (ci-nil) "eq" 3 false)
    (ch64-template s (ci-intern vm "base-char-p-character-reg") base (read-all "(character (19))") (ci-nil) "lt" 2 false)))
(defun ch64-words ((s node) (name str) (vop node) (regs node)) node
  (let* ((x (at regs 0)) (a (vg-reg s regs 0)) (boxed (ch64-boxed? (mv-sc x))))
    (cond ((begins name "base-char-p")
           (ch64-base name a (if (= name "base-char-p") (vg-reg s regs 1) 0)))
          ((< (size regs) 2) (ci-bad s "character operands"))
          (else
            (let ((b (vg-reg s regs 1)) (boxed-y (ch64-boxed? (mv-sc (at regs 1)))))
              (cond ((= name "char-code") (ch64-code b a boxed boxed-y))
                    ((= name "code-char") (ch64-character b a boxed boxed-y))
                    (else
                     (let* ((flag (cond ((begins name "char>") "gt") ((begins name "char<") "lt") (else "eq")))
                            (cmp (ch64-compare a b boxed boxed-y flag)))
                       (unless (= (get cmp 1) flag)
                         (ib-change-flags s vop (ci-one (ci-keyword s (get cmp 1)))) (progn0))
                       (one "words" (at cmp 0))))))))))
(defun ch64-generate ((s node) (name str) (vop node)) node
  (let ((dest (ci-var s "sb-assem::*current-destination*")) (regs (vg-registers s vop)))
    (if (= (size regs) 0) (ci-type-error s "empty character VOP")
      (let ((words (ch64-words s name vop regs)))
        (when (ci-ok s) (each words (lambda ((word node)) unit (ib-word s dest (pos word)) (progn0))))
        (node "values")))))
