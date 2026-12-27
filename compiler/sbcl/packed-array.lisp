; CL headers keep a single rooted reference to the unboxed data vector.
; A displaced header keeps the original array instead; CA-ADDRESS resolves
; its accumulated offset before these accessors are called.
(defun sa-numeric-storage ((s node) (kind str) (items node)) node
  (let ((data (sb-packed-raw (sa-data-tag kind) (size items) 0 0)))
    (sa-initialize s kind items (lambda ((i i64) (bits i64)) unit (sb-lane-set-raw data i bits)))
    (if (ci-ok s) (one kind data) (ci-nil))))
(defun sa-read-packed ((storage node) (index i64)) node
  (let* ((data (at storage 0)) (kind (sb-kind-raw data)))
    (if (= kind 221)
      (two "complex" (cn-make-float "double" (sb-lane-get-raw data (* index 2)))
                     (cn-make-float "double" (sb-lane-get-raw data (+ (* index 2) 1))))
      (sx-integer (sa-decode-lane kind (sb-lane-get-raw data index))))))
(defun sa-write-packed ((storage node) (index i64) (v node)) node
  (let ((data (at storage 0)))
    (sa-emit-element (sb-kind-raw data) index v
      (lambda ((i i64) (bits i64)) unit (sb-lane-set-raw data i bits)))
    v))

(defun sa-filled-storage ((s node) (kind str) (n i64) (initial node)) node
  (if (not (sa-element-fits? kind initial)) (ci-type-error s "numeric array initial element")
    (let* ((key (sa-data-tag kind)) (wide (= key 221))
           (lo (if wide (cn-float-bits (at initial 0)) (sa-encode-lane key initial)))
           (hi (if wide (cn-float-bits (at initial 1)) 0)))
      (one kind (sb-packed-raw key n lo hi)))))
(defun sa-make-numeric ((s node) (shape node) (kind str) (count i64) (items node)
                         (initial node) (args node)) node
  (let* ((adjust (ci-opt args 1 "adjustable" (ci-nil)))
         (fill (ca-managed-fill s shape (ci-opt args 1 "fill-pointer" (ci-nil)) count))
         (data (cond ((not (ci-ok s)) (ci-nil))
                     ((found items) (sa-numeric-storage s kind items))
                     (else (sa-filled-storage s kind count initial)))))
    (cond ((not (ci-ok s)) (ci-nil))
          ((and (ci-null fill) (ci-null adjust)) (two "array" shape data))
          (else (ca-header shape data (ci-nil) (iv-num 0) fill adjust)))))

(defun sa-packed-storage? ((v node)) bool
  (and (sa-numeric-kind? (tag v)) (= (size v) 1) (= (get v 0) "numeric-data")
       (= (sb-kind-raw (at v 0)) (sa-data-tag (tag v)))))
(defun sa-dump-storage ((v node)) node
  (let ((raw (at v 0)))
    (nf-dump-vector (sb-kind-raw raw) (size raw) (lambda ((i i64)) i64 (sb-lane-get-raw raw i)))))
(defun sa-load-storage ((s node) (r node)) node
  (let* ((info (nf-vector-info r)) (kind (pos (at info 0))) (n (pos (at info 1)))
         (raw (sb-packed-raw kind n 0 0)))
    (if (nf-load-vector r info (lambda ((i i64) (v i64)) unit (sb-lane-set-raw raw i v)))
      (one (sa-storage-kind kind) raw)
      (ci-error s "file-error" "invalid numeric vector element"))))

(defun sa-simple-packed? ((v node) (kind str)) bool
  (and (= (tag v) "array") (= (size v) 2) (= (get v 0) "vector")
       (= (size (at v 0)) 1) (= (get v 1) kind) (sa-packed-storage? (at v 1))
       (= (get (at v 0) 0) (decimal (size (sa-raw-data v))))))
