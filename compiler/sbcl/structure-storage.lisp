; SBCL src/code/target-defstruct.lisp %MAKE-STRUCTURE-INSTANCE and
; COPY-STRUCTURE. CMUCL, Carnegie Mellon University. See COPYING, CREDITS.
; Keep logical field numbers stable for accessors and LPCF graphs. Only
; the header references the raw payload. No word in that vector is traced.
(defun sd-layout ((s node) (parent node) (fields node)) node
  (let* ((base (if (found parent) (at parent 2) (missing)))
         (first (if (found parent) (size (at parent 1)) 0))
         (types (fold (i first (size fields)) (xs (node "types"))
                  (add xs (sd-slot-type s (at fields i))))))
    (let ((layout (sr-layout base types)))
      ; A refined type changes checks, never the parent's offsets or RSD.
      (fold (i 0 first) (k 0)
        (unless (same-node? (at fields i) (at (at parent 1) i))
          (let ((d (copy (at (at base 0) i))))
            (set-at! d 2 (sd-slot-type s (at fields i)))
            (set-at! (at layout 0) i d))) 0)
      layout)))
; Shared descriptor creation for ordinary DEFSTRUCT and preinstalled
; classes. Do not invalidate an existing FIND-CLASS binding on redefinition.
(defun sd-describe ((s node) (name node) (parent-key str) (parent node) (fields node) (ctor node)) unit
  (let ((key (ci-key name)) (info (two "structure-info" (node parent-key) fields)))
    (push! info (sd-layout s parent fields))
    (push! info ctor)
    (ci-put (at s 21) (cat "structure:" key) info)
    (ci-put (at s 21) (cat "type:" key) name)
    (unless (found (ci-get (at s 20) key))
      (ci-put (at s 20) key (two "class" (node key) name)) (progn0))))
(defun sd-header ((key str) (layout node)) node
  (let ((count (pos (at layout 2))))
    (if (= count 0) (node key) (two key layout (sb-packed-raw 185 count 0 0)))))
(defun sd-shell ((key str) (info node)) node
  (fold (i 0 (size (at info 1))) (v (one "struct" (sd-header key (at info 2)))) (add v (ci-nil))))
(defun sd-desc ((header node) (index i64)) node
  (at (at (at header 0) 0) (- index 1)))
(defun sd-value ((obj node) (index i64)) node
  (let ((h (at obj 0)))
    (if (= (size h) 0) (at obj index)
      (let ((d (sd-desc h index)))
        (if (= (pos d) 0) (at obj index)
          (sx-integer (sr-load (pos d) (pos (at d 1))
            (lambda ((i i64)) i64 (sb-lane-get-raw (at h 1) i)))))))))
(defun sd-set-raw ((s node) (h node) (d node) (v node)) node
  (if (and (sr-fits? d v) (or (/= (ci-key (ci-car (at d 2))) "and") (cf-type s v (at d 2))))
    (progn (sr-store (pos d) (pos (at d 1)) v
             (lambda ((i i64) (bits i64)) unit (sb-lane-set-raw (at h 1) i bits)))
           v)
    (ci-exit s "error" (node "type-error")
      (add (add (two "condition" (node "type-error") (node "raw structure slot")) v) (at d 2)))))
(defun sd-store ((s node) (obj node) (index i64) (v node)) node
  (let ((h (at obj 0)))
    (if (or (= (size h) 0) (= (pos (sd-desc h index)) 0))
      (progn (set-at! obj index v) v)
      (sd-set-raw s h (sd-desc h index) v))))
(defun sd-initialize ((s node) (obj node) (args node)) node
  (fold (i 1 (size args)) (k 0)
    (when (ci-ok s)
      (let ((v (at args i)) (h (at obj 0)))
        ; INSTANCE-CONSTRUCTOR-FORM omits raw &AUX slots without an initform.
        (unless (and (= (tag v) "unbound-definition") (> (size h) 0) (/= (pos (sd-desc h i)) 0))
          (sd-store s obj i v) (progn0)))) 0)
  (if (ci-ok s) obj (ci-nil)))
(defun sd-copy-payload ((src node) (dest node)) unit
  (sr-copy-words (size (at src 1))
    (lambda ((i i64)) i64 (sb-lane-get-raw (at src 1) i))
    (lambda ((i i64) (bits i64)) unit (sb-lane-set-raw (at dest 1) i bits))))
(defun sd-copy ((obj node)) node
  (let ((h (at obj 0)) (out (copy obj)))
    (when (> (size h) 0)
      (let ((dest (sd-header (tag h) (at h 0))))
        (sd-copy-payload h dest)
        (set-at! out 0 dest)))
    out))
