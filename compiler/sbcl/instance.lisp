; SBCL 2.6.11 src/code/target-defstruct.lisp, ARM64 instance operations.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Convert a physical DSD word index to the logical slot containing it.
; In particular, the imaginary half of a complex double is not a new slot.
(defun si-slot ((layout node) (index i64)) i64
  (let* ((slots (at layout 0)) (lo (iv-num 0)) (hi (iv-num (size slots))))
    (while (< (pos lo) (pos hi))
      (let ((mid (/ (+ (pos lo) (pos hi)) 2)))
        (if (<= (pos (at (at slots mid) 0)) index)
          (move lo (+ mid 1)) (move hi mid))))
    (pos lo)))
(defun si-layout ((s node) (obj node)) node
  (let ((h (at obj 0)))
    (if (> (size h) 0) (at h 0)
      (let ((info (cf-structure-info s (tag h))))
        (if (found info) (at info 2) (ci-error s "error" "unknown instance layout"))))))
(defun si-allocate ((s node) (name node)) node
  (let* ((key (ci-key name)) (info (cf-structure-info s key)))
    (if (not (found info)) (ci-type-error s "unknown structure type")
      (let ((obj (sd-shell key info)) (slots (at (at info 2) 0)))
        (fold (i 0 (size slots)) (k 0)
          (when (= (pos (at slots i)) 0) (set-at! obj (+ i 1) (node "unbound-definition"))) 0)
        obj))))
(defun si-raw ((s node) (data node) (offset i64) (kind i64) (write bool) (v node)) node
  (cond ((not write)
         (sx-integer (sr-load kind offset (lambda ((i i64)) i64 (sb-lane-get-raw data i)))))
        ((not (sa-element-fits? (sa-storage-kind kind) v)) (ci-type-error s "raw instance value"))
        (else
          (sr-store kind offset v (lambda ((i i64) (bits i64)) unit (sb-lane-set-raw data i bits)))
          v)))
(defun si-access ((s node) (obj node) (idx node) (kind i64) (write bool) (v node)) node
  (let ((layout (si-layout s obj)))
    (cond ((not (ci-ok s)) (ci-nil))
          ((or (not (integer? (tag idx))) (< (pos idx) 1) (>= (pos idx) (pos (at layout 1))))
           (ci-type-error s "instance index"))
          (else
            (let* ((slot (si-slot layout (pos idx))) (d (at (at layout 0) (- slot 1)))
                   (delta (- (pos idx) (pos (at d 0)))))
              (cond ((and (= kind 0) (= (pos d) 0))
                     (if write (progn (set-at! obj slot v) v) (at obj slot)))
                    ((or (= kind 0) (= (pos d) 0) (> (+ delta (sr-width kind)) (sr-width (pos d))))
                     (ci-type-error s "incompatible instance slot"))
                    (else (si-raw s (at (at obj 0) 1) (+ (pos (at d 1)) delta) kind write v))))))))
(defun si-call ((s node) (entry node) (n i64) (x node) (y node) (z node)) node
  (let* ((op (get entry 0)) (setter (= op "setter")) (obj (if setter y x)))
    (cond ((/= n (pos (at entry 1))) (ci-bad s "instance primitive arity"))
          ((or (= op "%copy-instance") (= op "%copy-instance-slots"))
           (si-copy-into s x y (= op "%copy-instance")))
          ((= op "allocate-struct") (si-allocate s x))
          ((ci-has " layout-bitmap %layout-bitmap layout-length " op)
           (cond ((/= (tag x) "layout") (ci-type-error s "layout"))
                 ((= op "layout-length") (at x 1))
                 (else (sx-integer (sr-bitmap x "unspecific")))))
          ((/= (tag obj) "struct") (ci-type-error s "expected structure instance"))
          ((= op "%instance-layout") (si-layout s obj))
          ((= op "%instance-length") (let ((layout (si-layout s obj))) (if (ci-ok s) (at layout 1) (ci-nil))))
          (else
            (let ((answer (si-access s obj (if setter z y) (pos (at entry 2)) (/= op "reader") (if setter x z))))
              (if (and (ci-ok s) (= op "writer")) (node "values") answer))))))
; %COPY-INSTANCE copies the header too. %COPY-INSTANCE-SLOTS and
; copies between compatible classes retain the destination layout. Check
; compatibility before changing the destination, including raw widths.
(defun si-compatible? ((a node) (b node)) bool
  (and (= (size a) (size b))
       (fold (i 0 (size a)) (ok true) (and ok (= (get a i) (get b i))))))
(defun si-copy-into ((s node) (to node) (from node) (header bool)) node
  (cond ((or (/= (tag to) "struct") (/= (tag from) "struct"))
         (ci-type-error s "expected two structure instances"))
        ((or (/= (size to) (size from)) (/= (size (at to 0)) (size (at from 0)))
             (and (> (size (at from 0)) 0)
                  (not (si-compatible? (at (si-layout s to) 0) (at (si-layout s from) 0)))))
         (ci-type-error s "incompatible instance layouts"))
        (else
          (let ((src (at from 0)) (dest (at to 0)))
            (when (> (size src) 0)
              (sd-copy-payload src dest))
            (when header
              (set-at! to 0 (if (= (size src) 0) src (two (tag src) (at src 0) (at dest 1)))))
            (fold (i 1 (size from)) (k 0) (set-at! to i (at from i)) 0)
            to))))
; DO-LAYOUT-BITMAP uses the signed bitmap returned by LAYOUT-BITMAP.
; LOGBITP gives the same sign extension as consuming the final mask word.
(defun si-loop ((cl (fn (str) node)) (index node) (flag node) (bits node) (end node)
                (bitmap node) (count node) (body node)) node
  (let* ((initial (ci-two (ci-two bits bitmap) (ci-two end count)))
         (advance (ci-two (funcall cl "1+") index))
         (counter (dl-pair index (ci-two (iv-num 1) advance)))
         (stop (dl-pair (funcall cl ">=") (ci-two index end)))
         (test (dl-pair (funcall cl "logbitp") (ci-two index bits)))
         (work (dl-pair (funcall cl "let") (dl-pair (ci-one (ci-two flag test)) body)))
         (loop-form (dl-pair (funcall cl "do") (dl-pair (ci-one counter) (ci-two (ci-one stop) work)))))
    (dl-pair (funcall cl "let") (ci-two initial loop-form))))
