; SBCL 2.6.11 src/compiler/{type-vop-macros,arm64/type-vops}.lisp.
; Derived from CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
; The lowtags for fixnums are represented together by 0. A single-float
; bridges the two real header intervals only when both neighbours are present.
(defun tp64-has ((xs node) (code i64)) bool
  (fold (i 0 (size xs)) (yes false) (or yes (= (pos (at xs i)) code))))
(defun tp64-ranges ((xs node)) node
  (let ((out (node "ranges")) (end (iv-num -4)))
    (fold (i 0 64) (n 0)
      (let ((code (+ 1 (* 4 i))))
        (when (tp64-has xs code)
          (if (= (+ (pos end) 4) code)
            (set-at! (at out (- (size out) 1)) 1 (iv-num code))
            (push! out (two "range" (iv-num code) (iv-num code))))
          (move end code))) n)
    out))
(defun tp64-headers ((codes node)) node
  (let ((headers (node "codes")) (bridge (and (tp64-has codes 21) (tp64-has codes 29))))
    (each codes (lambda ((v node)) unit
      (let ((code (pos v)))
        (when (and (> code 15) (/= code 81) (or (/= code 25) bridge)) (push! headers v)))))
    (tp64-ranges headers)))

(defun tp64-list ((ranges node)) node
  (fold (i 0 (size ranges)) (xs (ci-nil))
    (let* ((entry (at ranges (- (- (size ranges) 1) i))) (lo (at entry 0)) (hi (at entry 1)))
      (dl-pair (if (= (tag lo) (tag hi)) lo (dl-pair lo hi)) xs))))
(defun tp64-exceptions ((ranges node)) node
  (if (and (= (size ranges) 2)
           (= (+ (pos (at (at ranges 0) 1)) 8) (pos (at (at ranges 1) 0)))
           (>= (- (pos (at (at ranges 1) 1)) (pos (at (at ranges 0) 0))) 12))
    (two "values" (ci-one (dl-pair (at (at ranges 0) 0) (at (at ranges 1) 1)))
                  (ci-one (iv-num (+ 4 (pos (at (at ranges 0) 1))))))
    (two "values" (tp64-list ranges) (ci-nil))))
(defun tp64-other? ((codes node)) bool
  (fold (i 0 (size codes)) (ok true)
    (let ((v (pos (at codes i))))
      (and ok (> v 15) (/= v 25) (/= v 81) (or (< v 61) (> v 69))))))
