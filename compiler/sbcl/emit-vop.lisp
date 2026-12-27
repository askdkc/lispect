; SBCL 2.6.11 src/compiler/{meta-vmdef,vmdef}.lisp. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
; The low bit distinguishes wired temporaries. A restricted temporary
; only needs an SC, while a wired one also occupies a fixed offset.
(defun ve-temp ((sc i64) (offset node)) i64
  (if (ci-null offset) (shl sc 1) (+ 1 (shl sc 1) (shl (pos offset) 7))))
(defun ve-temp-sc ((bits i64)) i64
  (if (= (logand bits 1) 0) (shr bits 1) (logand (shr bits 1) 63)))
(defun ve-temp-offset ((bits i64)) node
  (if (= (logand bits 1) 0) (ci-nil) (iv-num (shr bits 7))))
(defun ve-new ((source node) (block node) (template node) (args node) (results node)) node
  (let ((vop (tn-record "sb-c::vop" 11)))
    (set-at! vop 1 template) (set-at! vop 2 block)
    (set-at! vop 5 args) (set-at! vop 6 results) (set-at! vop 10 source) vop))
(defun ve-operands ((s node) (refs node) (head0 node) (count i64)) unit
  (let ((cursor (dl-box head0)))
    (fold (i 0 count) (k 0)
      (let ((ref (at cursor 0)))
        (cond ((tn-ref? ref) (push! refs ref) (dl-store cursor (at ref 7)) (progn0))
              ((and (ci-null ref) (= (+ i 1) count)) (push! refs ref))
              (else (ci-bad s "invalid VOP operand chain") (progn0)))) 0)
    (progn0)))
(defun ve-temporaries ((s node) (vop node) (refs node) (temps node) (alloc (fn (i64 node) node))) unit
  (let ((prev (dl-box (ci-nil))))
    (each temps (lambda ((bits node)) unit
      (when (ci-ok s)
        (if (not (and (integer? (tag bits)) (>= (pos bits) 0) (< (pos bits) 65536)
                      (< (ve-temp-sc (pos bits)) 61)))
          (progn (ci-bad s "invalid VOP temporary") (progn0))
          (let ((tn (funcall alloc (ve-temp-sc (pos bits)) (ve-temp-offset (pos bits)))))
            (when (and (ci-ok s) (tn-valid? tn))
              (let ((write (tn-reference tn true)))
                (push! refs (tn-reference tn false))
                (push! refs write)
                (if (ci-null (at prev 0)) (set-at! vop 7 write) (set-at! (at prev 0) 7 write))
                (dl-store prev write) (progn0))))))))))
; Reverse the sorted operand order for backward liveness traversal. The
; final argument or result can have more than one TN-REF across it.
(defun ve-order ((s node) (vop node) (refs node) (order node) (last-arg i64) (last-result i64)) unit
  (let ((prev (dl-box (ci-nil))))
    (each order (lambda ((index node)) unit
      (when (ci-ok s)
        (if (not (ca-subscript? index (iv-num (size refs))))
          (progn (ci-bad s "VOP reference index") (progn0))
          (let* ((i (pos index)) (rest (or (= i last-arg) (= i last-result)))
                 (cursor (dl-box (at refs i))))
            (while (and (ci-ok s) (not (ci-null (at cursor 0))))
              (let ((ref (at cursor 0)))
                (if (or (not (tn-ref? ref)) (same-node? (at ref 5) vop))
                  (progn (ci-bad s "invalid or repeated VOP reference") (progn0))
                  (progn (set-at! ref 5 vop) (set-at! ref 6 (at prev 0)) (dl-store prev ref)
                         (dl-store cursor (if rest (at ref 7) (ci-nil))) (progn0))))))))))
    (set-at! vop 8 (at prev 0))))
(defun ve-targets ((s node) (refs node) (targets node)) unit
  (each targets (lambda ((item node)) unit
    (when (ci-ok s)
      (if (not (and (integer? (tag item)) (>= (pos item) 0) (< (pos item) 65536)
                    (< (shr (pos item) 8) (size refs)) (< (logand (pos item) 255) (size refs))))
        (progn (ci-bad s "VOP target index") (progn0))
        (progn (tn-target s (at refs (shr (pos item) 8)) (at refs (logand (pos item) 255))) (progn0)))))))
(defun ve-emit ((s node) (vop node) (nargs i64) (nresults i64) (temps node) (order node) (targets node)
                (info node) (barrier node) (alloc (fn (i64 node) node))) node
  (let ((refs (node "refs")) (count (+ nargs nresults)))
    (if (or (< nargs 0) (< nresults 0) (> nargs 256) (> nresults 256)
            (>= (size temps) 64) (> (+ count (* 2 (size temps))) 256))
      (ci-bad s "VOP operand count")
      (progn
        (set-at! vop 9 (if (ci-null barrier) info (dl-suffix (add (ci-pack s info) barrier) 0)))
        (ve-operands s refs (at vop 5) nargs)
        (ve-operands s refs (at vop 6) nresults)
        (ve-temporaries s vop refs temps alloc)
        (ve-order s vop refs order (- nargs 1) (- count 1))
        (ve-targets s refs targets)
        (if (ci-ok s) vop (ci-nil))))))
