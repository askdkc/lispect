; SBCL 2.6.11 src/code/defstruct.lisp MAKE-LOAD-FORM-SAVING-SLOTS and
; DSD-PRIMITIVES. CMUCL, Carnegie Mellon University. See COPYING, CREDITS.
; Use primitive slot accessors rather than overridable structure readers.
(defun ml-accessor ((kind i64)) str
  (cond ((= kind 0) "%instance-ref") ((= kind 185) "%raw-instance-ref/word")
        ((= kind 205) "%raw-instance-ref/signed-word") ((= kind 209) "%raw-instance-ref/single")
        ((= kind 213) "%raw-instance-ref/double") ((= kind 217) "%raw-instance-ref/complex-single")
        ((= kind 221) "%raw-instance-ref/complex-double")
        (else (error "unknown raw instance slot") "")))
(defun ml-include? ((selected node) (name node) (instance bool)) bool
  (if (not (found selected)) instance
    (fold (i 0 (size selected)) (yes false) (or yes (se-eq name (at selected i))))))
(defun ml-store ((cl (fn (str) node)) (place node) (v node)) node
  (dl-pair (funcall cl "setf") (ci-two place (ci-two (funcall cl "quote") v))))
(defun ml-packet ((cl (fn (str) node)) (alloc node) (inits node)) node
  (two "values" alloc (dl-pair (funcall cl "progn") (dl-suffix inits 0))))
(defun ml-structure ((cl (fn (str) node)) (kernel (fn (str) node)) (name node)
                     (obj node) (fields node) (descs node) (selected node) (read (fn (i64) node))) node
  (let ((inits (node "inits"))
        (alloc (ci-two (funcall kernel "allocate-struct") (ci-two (funcall cl "quote") name))))
    (fold (i 0 (size fields)) (k 0)
      (when (ml-include? selected (sd-first (at fields i)) true)
        (let* ((desc (at descs i)) (op (funcall kernel (ml-accessor (pos desc))))
               (place (dl-pair op (ci-two obj (at desc 0)))))
          (push! inits (ml-store cl place (funcall read (+ i 1)))))) 0)
    (ml-packet cl alloc inits)))
(defun ml-object-init ((cl (fn (str) node)) (obj node) (name node) (v node)) node
  (let ((args (ci-two obj (ci-two (funcall cl "quote") name))))
    (if (found v) (ml-store cl (dl-pair (funcall cl "slot-value") args) v)
      (dl-pair (funcall cl "slot-makunbound") args))))
