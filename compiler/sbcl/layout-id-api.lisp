; SBCL 2.6.11 src/{compiler/generic/layout-ids,code/class,code/early-classoid}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun li-key-parts ((key str)) node
  (let ((p (fold (i 0 (bytes key)) (k -1) (if (and (< k 0) (= (byte-at key i) 58)) i k))))
    (if (< p 0) (two "name" (node "common-lisp") (node key))
      (two "name" (node (slice key 0 p)) (node (slice key (+ p 2) (bytes key)))))))
; Avoid creating SB-COLD's packages ahead of MAKE-PACKAGE. Keep unresolved
; names as private keys until the last required home package exists.
(defun li-publish ((s node)) unit
  (let ((pending (ci-get (at s 21) "pending-layout-symbols")))
    (when (and (found pending) (> (size pending) 0)
               (fold (i 0 (size pending)) (ready true)
                 (and ready (found (ci-package s (get (at pending i) 0))))))
      (let ((pairs (node "pairs")))
        (fold (i 0 (size pending)) (k 0)
          (let* ((parts (at pending i)) (name (ci-intern (ci-package s (get parts 0)) (get parts 1))))
            (push! pairs (dl-pair name (iv-num (li-popular-id i))))) k)
        (sv-special s (ci-intern (ci-package s "sb-kernel") "*popular-structure-types*") (dl-suffix pairs 0))
        (ci-put (at s 21) "pending-layout-symbols" (missing)) (progn0)))))
(defun li-install ((s node)) unit
  (let ((state (li-new)) (pkg (ci-package s "sb-kernel")) (names (node "names")))
    (ci-put (at s 21) "layout-id-state" state)
    (each (li-popular) (lambda ((key node)) unit (push! names (li-key-parts (tag key)))))
    (ci-put (at s 21) "pending-layout-symbols" names)
    (ci-global s (ci-key (ci-intern pkg "layout-id-type")) (ci-cl-symbol s "signed-byte"))
    (ci-put (at s 21) "constant:sb-kernel::layout-id-type" (ci-yes))
    (sv-special s (ci-intern pkg "*general-layout-uniqueid-counter*") (at state 2))
    (sv-special s (ci-intern pkg "*condition-layout-uniqueid-counter*") (at state 3))
    (sv-define s pkg "layout-id-vector-fixed-capacity" (iv-num 7))
    (xm-private s "sb-kernel" "layout-id" "choose-layout-id")
    (xm-private s "sb-vm" "layout-id" "struct-typep-bit-test-p")
    (xm-private s "lispect-sb" "layout-id" "cold-layout-id-words")
    (li-publish s)))
(defun li-allocate ((s node) (name node) (condition bool)) node
  (let* ((state (ci-get (at s 21) "layout-id-state"))
         (counter (if condition "sb-kernel::*condition-layout-uniqueid-counter*" "sb-kernel::*general-layout-uniqueid-counter*"))
         (old (ci-var s counter)) (slot (if condition 3 2)))
    (if (not (and (dl-kind name "symbolp") (li-id? old))) (ci-type-error s "layout-id counter or name")
      (progn
        (set-at! state slot old)
        (let ((id (li-choose state (ci-key name) condition)))
          (cond ((not (found id)) (ci-error s "error" "layout id exhausted"))
                ((not (same-node? (at state slot) old)) (ci-store s (missing) counter id))
                (else id)))))))
(defun li-host-id ((s node) (layout node)) node
  (let ((id (sd-value layout 1)))
    (if (not (ci-null id)) id
      (let* ((state (ci-get (at s 21) "layout-id-state")) (name (tp64-class-name layout))
             (known (if (found state) (ci-get (at state 1) (ci-key name)) (missing))))
        (if (found known) known (ci-nil))))))
(defun li-cold-words ((s node) (name node) (depth node) (flags node) (parents node)) node
  (if (not (and (integer? (tag depth)) (>= (pos depth) -1) (<= (pos depth) 7) (bn-count? flags 65535)
                (= (tag parents) "vector"))) (ci-type-error s "cold layout metadata")
    (let* ((structure (/= (logand (pos flags) 1) 0))
           (slots (li-pack-ids (pos depth) structure (ci-nil) parents)))
      (if (not (found slots)) (ci-type-error s "cold ancestor layout ids")
        (let ((id (li-allocate s name (/= (logand (pos flags) 8) 0))))
          (unless (ci-null id) (set-at! slots (dt-max 0 (- (pos depth) 2)) id))
          (two "values" (dl-vector (li-id-words slots)) id))))))
(defun li-call ((s node) (op str) (args node) (n i64) (x node) (y node) (z node)) node
  (cond ((and (= op "choose-layout-id") (= n 2)) (li-allocate s x (dl-truth y)))
        ((and (= op "struct-typep-bit-test-p") (= n 1))
         (let ((flag (tp64-layout-bit (ci-key (tp64-class-name x))))) (if (= flag 0) (ci-nil) (iv-num flag))))
        ((and (= op "cold-layout-id-words") (= n 4)) (li-cold-words s x y z (at args 3)))
        (else (ci-bad s op))))
