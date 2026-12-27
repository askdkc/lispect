; SBCL 2.6.11 src/compiler/generic/{vm-ir2tran,vm-macs}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; A plan holds the allocator, base size, header, lowtag, extra length,
; and a sequence of stores. A missing extra denotes fixed allocation.
(defun vi-plan ((name node) (words node) (header node) (low node) (extra node)) node
  (add (add (add (add (two "allocation" name words) header) low) extra) (node "stores")))
(defun vi-plan-size ((s node) (plan node) (extra node) (constant node)) unit
  (cond ((not (found constant)) (set-at! plan 4 extra))
        ((bn-count? constant (- 2097152 (pos (at plan 1))))
         (set-at! plan 1 (iv-num (+ (pos (at plan 1)) (pos constant)))))
        (else (ci-type-error s "allocation size") (progn0))))
(defun vi-writer ((type node)) str
  (let ((name (ci-name type)))
    (cond ((= name "t") "set-slot")
          ((ci-has " word signed-word " name) (cat "%raw-instance-set/" name))
          ((= name "single-float") "%raw-instance-set/single")
          ((= name "double-float") "%raw-instance-set/double")
          ((= name "complex-single-float") "%raw-instance-set/complex-single")
          ((= name "complex-double-float") "%raw-instance-set/complex-double")
          (else ""))))
(defun vi-store-plan ((s node) (plan node) (kind str) (type node) (idx node) (value node) (zero bool) (dx bool)) unit
  (let* ((writer (if (= kind "slot") (vi-writer type) "set-slot"))
         (offset (if (and (= writer "set-slot") (= kind "slot") (bn-count? idx 2097151))
                   (iv-num (+ 1 (pos idx))) idx)))
    (cond ((or (= writer "") (not (ci-has " slot arg dd unbound null " kind))
               (not (bn-count? idx 2097151)) (not (bn-count? offset 2097151))
               (and (not (found (at plan 4)))
                    (>= (+ (pos offset) (cond ((= writer "set-slot") 0)
                                              ((= writer "%raw-instance-set/complex-double") 2)
                                              (else 1))) (pos (at plan 1)))))
           (ci-type-error s "invalid allocator slot") (progn0))
          ((and zero (not dx) (or (= kind "arg") (and (= kind "slot") (ci-has " t word " (ci-name type)))))
           (progn0))
          (else (push! (at plan 5) (add (add (two "init" (node writer) offset) (node kind)) value))))))
(defun vi-allocator ((plan node) (dx bool)) str
  (cond ((found (at plan 4)) "var-alloc") (dx "fixed-alloc-to-stack") (else "fixed-alloc")))
(defun vi-allocation-info ((plan node) (dx bool)) node
  (dl-pair (at plan 0) (dl-pair (at plan 1) (dl-pair (at plan 2) (ci-two (at plan 3) (dl-bool dx))))))
(defun vi-inits ((s node) (slots node)) node
  (let ((inits (node "inits")))
    (each slots (lambda ((slot node)) unit
      (let ((init (pv-option slot ":init")))
        (when (found init)
          (push! inits (dl-pair (ci-keyword s (slice (tag init) 1 (bytes (tag init)))) (at slot 1)))))))
    (dl-suffix inits 0)))
