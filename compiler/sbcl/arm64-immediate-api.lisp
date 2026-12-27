; ARM64 assembler package bindings, src/compiler/arm64/insts.lisp.
(defun s64-install-immediates ((s node)) unit
  (each (read-all "sb-arm64-asm sb-vm") (lambda ((home node)) unit
    (xm-private s (tag home) "arm64-immediate"
      "encode-logical-immediate fixnum-encode-logical-immediate add-sub-immediate-p
       fixnum-add-sub-immediate-p negative-add-sub-immediate-p")))
  (xm-private s "sb-arm64-asm" "arm64-immediate" "decode-logical-immediate find-pattern sequence-of-ones-p"))
(defun s64-code-values ((code i64)) node
  (if (< code 0) (add (two "values" (ci-nil) (ci-nil)) (ci-nil))
    (add (two "values" (iv-num (shr code 12)) (iv-num (logand (shr code 6) 63)))
         (iv-num (logand code 63)))))
(defun s64-immediate-call ((s node) (op str) (n i64) (x node) (y node) (z node)) node
  (cond ((= op "decode-logical-immediate")
         (cond ((/= n 3) (ci-bad s op))
               ((not (and (bn-count? x 1) (bn-count? y 63) (bn-count? z 63))) (ci-type-error s op))
               (else
                 (let ((code (+ (shl (pos x) 12) (shl (pos y) 6) (pos z))))
                   (if (s64-valid-logical? code)
                     (sx-integer (shx-unsigned-word (s64-decode-logical code)))
                     (ci-bad s "reserved logical immediate"))))))
        ((or (= op "encode-logical-immediate") (= op "find-pattern"))
         (cond ((or (< n 1) (> n 2)) (ci-bad s op))
               ((or (not (dl-number? x)) (and (= n 2) (not (ci-has " 32 64 " (tag y))))) (ci-type-error s op))
               (else
                 (let ((word (cn-low-word x)) (width (if (= n 2) (pos y) 64)))
                   (if (= op "find-pattern")
                     (let ((period (s64-pattern-size word width)))
                       (two "values" (iv-num period) (sx-integer (shx-unsigned-word (logand word (sb_lane_mask period))))))
                     (s64-code-values (s64-logical-code word width)))))))
        ((/= n 1) (ci-bad s op))
        ((= op "sequence-of-ones-p") (dl-bool (and (dl-number? x) (s64-ones? (cn-low-word x)))))
        ((= op "fixnum-encode-logical-immediate")
         (if (sx-fixnum? x) (s64-code-values (s64-logical-code (shl (pos x) 1) 64)) (ci-nil)))
        ((= op "fixnum-add-sub-immediate-p") (dl-bool (and (sx-fixnum? x) (s64-add-immediate? (shl (pos x) 1)))))
        ((= op "negative-add-sub-immediate-p")
         (dl-bool (and (integer? (tag x)) (< (pos x) 0) (s64-add-immediate? (- (pos x))))))
        (else (dl-bool (and (integer? (tag x)) (s64-add-immediate? (pos x)))))))
