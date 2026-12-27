; SBCL 2.6.11 src/compiler/{tn,vop,vmdef}.lisp. See COPYING and CREDITS.
; Cache no global TN counter. Allocation belongs to the current IR2 component.
(defun ve-install ((s node)) unit
  (ci-put (at s 12) "sb-c::*component-being-compiled*" (ci-yes))
  (st-install s)
  (let ((base "name type arg-types result-types more-args-type more-results-type guard ltn-policy cost note info-arg-count"))
    (vp-record s "template" "template-" base " name cost result-types ")
    (vp-record s "vop-info" "vop-info-"
      (cat base " save-p move-args arg-costs result-costs more-arg-costs more-result-costs arg-load-scs
       result-load-scs more-arg-load-scs generator-function variant num-args num-results temps ref-ordering
       targets optimizer optional-results move-vop-p after-sc-selection gc-barrier translate check-type
       boxing-variant related-args tag arg-tags result-tags") " name generator-function "))
  (vp-record s "tn" "tn-" "number kind primitive-type type leaf next reads writes next* local local-number
    local-conflicts global-conflicts current-conflict save-tn sc offset cost environment vertex"
    " number kind primitive-type type leaf reads writes sc offset ")
  (vp-record s "tn-ref" "tn-ref-" "tn write-p next prev vop next-ref across target load-tn memory-access type"
    " tn write-p next prev vop next-ref across target load-tn type ")
  (vp-record s "vop" "vop-" "info block next prev args results temps refs codegen-info node save-set"
    " info block next prev args results temps refs codegen-info node save-set ")
  (vp-record s "ir2-block" "ir2-block-" "block next prev number pushed popped start-stack end-stack
    start-vop last-vop local-tn-count local-tns written live-out live-in global-tns %label %trampoline-label
    dropped-thru-to locations covered-paths-ref" " block start-vop last-vop local-tns live-in live-out ")
  (vp-record s "ir2-component" "ir2-component-" "global-tn-counter normal-tns restricted-tns wired-tns
    constant-tns component-tns nfp values-receivers stack-allocates-p stack-mess-ups constants entries alias-tns
    spilled-vops spilled-tns n-jump-table-entries coverage-map"
    " global-tn-counter normal-tns restricted-tns wired-tns constant-tns constants entries spilled-vops spilled-tns ")
  (pe-functions s "sb-c" "tn" "reference-tn make-tn-ref reference-tn-list make-normal-tn make-restricted-tn
      make-wired-tn make-unused-tn make-tn make-ir2-component make-ir2-block constant-tn-p location= delete-vop")
  (xm-private s "sb-c" "tn" "compute-move-costs make-vop-info reference-tn-ref-list reference-two-tn-lists reference-tn-refs
      delete-tn-ref change-tn-ref-tn make-n-tns vop-temp-sc make-vop emit-vop insert-vop emit-and-insert-vop")
  (xm-private s "sb-regalloc" "tn" "target-if-desirable"))
(defun ve-bits () node (sb-bits-raw (fold (i 0 64) (xs (node "bits")) (add xs (iv-num 0)))))
(defun ve-block ((x node)) node
  (let ((b (tn-record "sb-c::ir2-block" 21)))
    (set-at! b 1 x) (set-at! b 11 (iv-num 0)) (set-at! b 12 (vp-nils 64))
    (fold (i 13 16) (u 0) (set-at! b i (ve-bits)) 0)
    (set-at! b 21 (ci-one (ci-nil))) b))
(defun ve-component ((s node)) node
  (let* ((c (tn-record "sb-c::ir2-component" 17)) (ignore (ci-keyword s "ignore"))
         (constants (fold (i 0 10) (xs (node "vector")) (add xs ignore))))
    (set-at! c 1 (iv-num 0))
    (set-at! c 11 (sh-vector s constants (iv-num 1) (ci-yes) "t"))
    (set-at! c 14 (cf-hash-create s (node "args") "eq"))
    (set-at! c 15 (cf-hash-create s (node "args") "eq"))
    (set-at! c 16 (iv-num 0))
    (set-at! c 17 (sh-vector s (node "vector") (iv-num 0) (ci-yes) "t")) c))
(defun ve-current ((s node)) node
  (let ((current (ci-var s "sb-c::*component-being-compiled*")))
    (cond ((and (= (tag current) "struct") (= (get current 0) "sb-c::ir2-component")) current)
          ((and (= (tag current) "struct") (found (ci-get (at s 1) "sb-c::component-info")))
           (vp-access s "component-info" current))
          (else (ci-error s "error" "no current IR2 component")))))
(defun ve-allocate ((s node) (primitive node) (scn node) (offset node) (type node) (unused bool)) node
  (let* ((component (ve-current s)) (numbers (ci-var s "sb-c::*backend-sc-numbers*"))
         (sc (cond ((ci-null scn) (ci-nil)) ((ca-subscript? scn (iv-num (size numbers))) (at numbers (pos scn)))
                   (else (ci-nil)))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((not (and (= (tag component) "struct") (= (get component 0) "sb-c::ir2-component")
                     (>= (size component) 5) (integer? (get component 1)))) (ci-type-error s "IR2 component"))
          ((and (not (ci-null scn)) (ci-null sc)) (ci-type-error s "unknown SC number"))
          ((not (or (ci-null offset) (and (integer? (tag offset)) (>= (pos offset) 0)))) (ci-type-error s "TN offset"))
          (else
            (let* ((number (iv-num (+ 1 (pos (at component 1)))))
                   (kind (ci-keyword s (if unused "unused" "normal")))
                   (tn (tn-make number kind primitive sc (ve-bits)))
                   (list-index (cond ((ci-null sc) 2) ((ci-null offset) 3) (else 4))))
              (set-at! component 1 number)
              (set-at! tn 17 offset)
              (unless (ci-null primitive) (set-at! tn 4 type))
              (unless unused (set-at! tn 6 (at component list-index)) (set-at! component list-index tn))
              tn)))))

(defun ve-index-items ((s node) (x node)) node
  (cond ((ci-null x) (node "indices")) ((= (tag x) "vector") x)
        ((ca-vector-view? x) (ca-view-sequence s x))
        (else (ci-type-error s "expected VOP index vector"))))
(defun ve-template-call ((s node) (args node) (insert bool)) node
  (let* ((n (size args)) (block (ci-arg args 1)) (template (ci-arg args 2))
         (before (if insert (ci-arg args 5) (ci-nil))) (index (if insert 6 5)))
    (cond ((or (< n index) (> n (+ index 1))) (ci-bad s "emit-vop"))
          ((not (and (ve-block? block) (= (tag template) "struct") (= (get template 0) "sb-c::vop-info")
                     (> (size template) 32) (bn-count? (at template 23) 256) (bn-count? (at template 24) 256)))
           (ci-type-error s "invalid VOP template"))
          (else
            (let* ((v (ve-new (at args 0) block template (at args 3) (at args 4)))
                   (temps (ve-index-items s (at template 25))) (order (ve-index-items s (at template 26)))
                   (targets (ve-index-items s (at template 27))))
              (when (ci-ok s)
                (ve-emit s v (pos (at template 23)) (pos (at template 24)) temps order targets
                  (ci-arg args index) (at template 32)
                  (lambda ((sc i64) (offset node)) node (ve-allocate s (ci-nil) (iv-num sc) offset (ci-nil) false)))
                (progn0))
              (when (and (ci-ok s) insert) (ve-insert s v block before) (progn0))
              (if (ci-ok s) v (ci-nil)))))))
(defun ve-new-tn ((s node) (op str) (args node) (x node) (y node) (z node)) node
  (let* ((n (size args)) (wired (= op "make-wired-tn")) (normal (= op "make-normal-tn"))
         (required (cond (normal 1) (wired 3) (else 2)))
         (type (if (> n required) (at args required) (ci-var s "sb-kernel::*universal-type*"))))
    (cond ((or (< n required) (> n (+ required 1))) (ci-bad s op))
          ((and (not normal) (not (bn-count? y 60))) (ci-type-error s op))
          (else (ve-allocate s x (if normal (ci-nil) y) (if wired z (ci-nil))
                  (if (found type) type (ci-nil)) false)))))
(defun ve-call ((s node) (op str) (args node) (x node) (y node) (z node)) node
  (let ((n (size args)))
    (cond ((= op "compute-move-costs")
           (if (and (= n 3) (= (tag x) "struct") (= (tag y) "struct")
                    (= (get x 0) "sb-c::storage-class") (= (get y 0) "sb-c::storage-class")
                    (integer? (tag z)) (>= (pos z) 0)) (ve-costs s x y z) (ci-type-error s op)))
          ((= op "make-vop-info") (ve-info s args))
          ((= op "emit-vop") (ve-template-call s args false))
          ((= op "emit-and-insert-vop") (ve-template-call s args true))
          ((and (= op "make-vop") (= n 5)) (ve-new x y z (at args 3) (at args 4)))
          ((and (= op "make-ir2-component") (= n 0)) (ve-component s))
          ((and (= op "make-ir2-block") (= n 1)) (ve-block x))
          ((and (= op "insert-vop") (= n 3)) (ve-insert s x y z))
          ((and (= op "delete-vop") (= n 1)) (ve-delete s x))
          ((and (= op "vop-temp-sc") (= n 1) (bn-count? x 65535)) (iv-num (ve-temp-sc (pos x))))
          ((and (= op "make-tn") (= n 4)) (tn-make x y z (at args 3) (ve-bits)))
          ((and (= op "make-unused-tn") (= n 0)) (ve-allocate s (ci-nil) (ci-nil) (ci-nil) (ci-nil) true))
          ((ci-has " make-normal-tn make-restricted-tn make-wired-tn " op) (ve-new-tn s op args x y z))
          ((and (= op "make-n-tns") (= n 2) (bn-count? x (- (ca-size-limit) 1)))
           (let ((out (node "items")) (i (iv-num 0)))
             (while (and (< (pos i) (pos x)) (ci-budget s))
               (push! out (ve-allocate s y (ci-nil) (ci-nil) (ci-nil) false))
               (move i (+ 1 (pos i)))) (dl-suffix out 0)))
          ((and (= op "constant-tn-p") (= n 1) (tn-valid? x))
           (dl-bool (and (not (ci-null (at x 5))) (= (ci-kw (at x 2)) "constant"))))
          ((and (= op "location=") (= n 2) (tn-valid? x) (tn-valid? y)) (dl-bool (tn-location= x y)))
          ((and (= op "reference-tn") (= n 2) (tn-valid? x)) (tn-reference x (dl-truth y)))
          ((and (= op "make-tn-ref") (= n 2) (tn-valid? x)) (tn-ref x (dl-truth y)))
          ((and (= op "delete-tn-ref") (= n 1) (tn-ref? x)) (tn-delete x))
          ((and (= op "change-tn-ref-tn") (= n 2) (tn-ref? x) (tn-valid? y)) (tn-change x y))
          ((and (= op "reference-tn-refs") (= n 2))
           (tn-chain s (tn-across s x) true (dl-truth y) (ci-nil)))
          ((and (= op "reference-two-tn-lists") (= n 3))
           (let ((items (ci-pack s x)))
             (each (ci-pack s y) (lambda ((v node)) unit (push! items v)))
             (tn-chain s items false (dl-truth z) (ci-nil))))
          ((and (or (= op "reference-tn-list") (= op "reference-tn-ref-list")) (or (= n 2) (= n 3)))
           (tn-chain s (ci-pack s x) (= op "reference-tn-ref-list") (dl-truth y) z))
          ((and (= op "target-if-desirable") (= n 2)) (tn-target s x y))
          (else (ci-bad s op)))))

(defun ve-info ((s node) (args node)) node
  (let* ((desc (cf-structure-info s "sb-c::vop-info")) (fields (at desc 1))
         (options (node "names")))
    (each fields (lambda ((field node)) unit (put options (cf-field-name field))))
    (if (not (sp-valid s args "make-vop-info" 0 -1 (join options " "))) (ci-nil)
      (let ((v (one "struct" (node "sb-c::vop-info"))))
        (each options (lambda ((slot node)) unit
          (let* ((key (tag slot))
                 (init (cond ((ci-has " info-arg-count num-args num-results check-type arg-tags result-tags " key)
                              (iv-num 0))
                             ((= key "related-args") (iv-num -1))
                             ((ci-has " type ltn-policy cost " key) (missing))
                             (else (ci-nil))))
                 (value (ci-opt args 0 key init)))
            (if (found value) (push! v value)
              (progn (ci-bad s (cat "missing VOP field " key)) (progn0))))))
        (if (ci-ok s) v (ci-nil))))))
