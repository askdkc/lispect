; SBCL 2.6.11 src/compiler/generic/utils.lisp and
; src/compiler/arm64/{alloc,macros}.lisp. CMUCL, Carnegie Mellon
; University, public domain. See COPYING and CREDITS.
(defun ao64-rank ((rank i64)) i64 (logand (- rank 1) 255))
(defun ao64-length-shift ((widetag i64)) i64 (if (= widetag 57) 10 8))
(defun ao64-header ((words i64) (widetag i64)) i64
  (let ((high (cond ((or (= widetag 129) (>= widetag 233)) (shl (ao64-rank (- words 7)) 8))
                    ((or (= widetag 45) (= widetag 93)) 0)
                    (else (shl (- words 1) (ao64-length-shift widetag))))))
    (logior high widetag)))
(defun ao64-region-pair ((slot i64)) i64
  (+ 2839543808 (shl slot 15) (shl 30 10) (shl 21 5) 9))
(defun ao64-publish ((slot i64) (rd i64)) i64
  (+ 4177526784 (shl slot 10) (shl 21 5) rd))
; PSEUDO-ATOMIC stores the low 32 bits of NULL in the atomic flag,
; and reads the interrupted flag at byte 4 only after clearing it.
(defun ao64-begin () i64 (+ 3103784960 (shl 10 10) (shl 21 5) 26))
(defun ao64-end ((sync bool)) node (ao64-end-reg sync 30))
(defun ao64-end-reg ((sync bool) (flag i64)) node
  (let ((out (node "words")))
    (when sync (push! out (iv-num 3573758655)))
    (push! out (iv-num (+ 3103784960 (shl 10 10) (shl 21 5) 31)))
    (push! out (iv-num (+ 3107979264 (shl 11 10) (shl 21 5) flag)))
    (push! out (iv-num (+ 3019898944 flag))) (push! out (iv-num 3558867232)) out))
(defun ao64-adjust ((rd i64) (rn i64) (bytes0 i64) (scratch i64)) node
  (cond ((s64-add-immediate? bytes0) (one "words" (iv-num (ar-add rd rn bytes0))))
        (else (add (mv-wide scratch bytes0 false) (iv-num (s64-alu "add" true rd rn scratch))))))
(defun ao64-stack ((rd i64) (bytes0 i64) (lowtag i64) (aligned bool)) node
  (let ((words (node "words")))
    (if aligned
      (push! words (iv-num (s64-alu "orr" true 9 31 27)))
      (progn
        (push! words (iv-num (ar-add 9 27 15)))
        (push! words (iv-num (s64-logical-imm 64 0 9 9 (s64-logical-code -16 64))))))
    (each (ao64-adjust 27 (if aligned 27 9) bytes0 rd) (lambda ((w node)) unit (push! words w)))
    (push! words (iv-num (ar-add rd 9 lowtag))) words))
(defun ao64-tramp ((list0 bool) (system bool)) str
  (if list0 (if system "sys-list-alloc-tramp" "list-alloc-tramp")
    (if system "sys-alloc-tramp" "alloc-tramp")))
(defun ao64-system? ((s node) (env node)) bool
  (let ((force (ci-var s "sb-c::*force-system-tlab*")) (p (dl-box env)) (choice (dl-box (missing))))
    (while (and (ir-kind? (at p 0) "sb-kernel::lexenv") (not (found (at choice 0))) (ci-budget s))
      (let ((data (dl-box (at (at p 0) 11))))
        (while (and (ci-more data) (not (found (at choice 0))) (ci-budget s))
          (let ((item (ci-pop data)))
            (when (and (= (ci-kw (ci-car item)) "declare") (= (ci-key (ci-first item 1)) "sb-c::tlab"))
              (set-at! choice 0 (ci-first item 2)))))
        (set-at! p 0 (at (at p 0) 12))))
    (or (and (found force) (dl-truth force)) (= (ci-kw (at choice 0)) "system"))))
