; SBCL src/code/numbers.lisp and src/compiler/fndb.lisp specify
; different shift domains for one and two words. See COPYING and CREDITS.
(defun bn-install ((s node)) unit
  (let ((kernel (ci-package s "sb-kernel")))
    (each (read-all "ash-right ash-left-add ash-right-two-words")
      (lambda ((name node)) unit
        (ci-put (at s 18) (ci-key (ci-export-name kernel (tag name))) (one "word-shift" name)) (progn0)))
    (ci-put (at s 18) "sb-c::mask-signed-field" (one "word-shift" (node "mask-signed-field"))) (progn0)))
(defun bn-count? ((x node) (max-count i64)) bool
  (and (integer? (tag x)) (>= (pos x) 0) (<= (pos x) max-count)))
(defun bn-call ((s node) (op str) (n i64) (x node) (y node) (z node)) node
  (cond ((/= n (if (ci-has " ash-right mask-signed-field " op) 2 3)) (ci-bad s op))
        ((not (and (dl-number? x) (dl-number? y))) (ci-type-error s op))
        ((= op "mask-signed-field")
         (cond ((dl-neg? (tag x)) (ci-type-error s op))
               ((not (integer? (tag x))) y)
               (else (bn-mask-signed y (pos x)))))
        ((= op "ash-right")
         (if (bn-count? y 63) (sp-shift x (dl-neg y)) (ci-type-error s op)))
        ((= op "ash-left-add")
         (if (and (bn-count? y 64) (sa-element-fits? "(unsigned-byte 64)" z))
           (dl-add (sp-shift x y) z) (ci-type-error s op)))
        ((and (bn-count? z 64) (sa-element-fits? "(unsigned-byte 64)" x)
              (sa-element-fits? "(unsigned-byte 64)" y))
         (shx-unsigned-word (bn-two-words (cn-low-word x) (cn-low-word y) (pos z))))
        (else (ci-type-error s op))))
