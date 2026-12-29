; Case deltas for U+01C4..01C6 and U+03A3, U+03C2..03C3
; from the pinned tools-for-build/UnicodeData.txt.
(defun test-deltas ((s node) (n i64) (up i64) (down i64)) unit
  (set-at! (at s 33) (logand n 255)
    (add (add (add (two "range" (iv-num n) (iv-num n)) (iv-num 0)) (iv-num up)) (iv-num down))))
(let ((s (fold (i 0 33) (v (node "state")) (add v (node "")))))
  (push! s (ci-table 255))
  (test-deltas s 452 0 2) (test-deltas s 453 -1 1) (test-deltas s 454 -2 0)
  (test-deltas s 931 0 32) (test-deltas s 962 -31 0) (test-deltas s 963 -32 0)
  (assert (sp-two-char-equal s 65 97))
  (assert (not (sp-two-char-equal s 91 123)))
  (assert (not (sp-two-char-equal s 931 962)))
  (assert (sp-two-char-equal s 453 454))
  (assert (sp-two-char-equal s 454 453))
  (assert (sp-two-char-equal s 452 453))
  (assert (not (sp-two-char-equal s 962 931)))
  (assert (not (sp-compare-codes "-lessp" (two "codes" (iv-num (sp-equal-char-code s 65))
                                                       (iv-num (sp-equal-char-code s 91))) false))))
