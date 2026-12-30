; The Lispect text ABI cannot contain NUL. Use an unused Unicode private
; code point only during parsing. Record it in the module for a lossless
; projection. All searches on the hex stream stay on byte boundaries.
(defun ez-find ((hex str) (part str) (i i64)) i64
  (if (> (+ i (bytes part)) (bytes hex)) -1
    (if (and (= (byte-at hex i) (byte-at part 0))
             (= (byte-at hex (+ i 1)) (byte-at part 1))
             (or (= (bytes part) 2) (= (slice hex i (+ i (bytes part))) part)))
      i (ez-find hex part (+ i 2)))))
(defun ez-replace ((hex str) (from str) (to str)) str
  (let ((p (iv-num 0)) (out (node "")))
    (while (< (pos p) (bytes hex))
      (let ((i (ez-find hex from (pos p))))
        (if (< i 0)
          (progn (put out (slice hex (pos p) (bytes hex))) (move p (bytes hex)))
          (progn (put out (slice hex (pos p) i)) (put out to) (move p (+ i (bytes from)))))))
    (join out "")))
(defun ez-octet ((x i64)) str (cat (hex-digit (shr x 4)) (hex-digit (logand x 15))))
(defun ez-private ((n i64)) str
  (cat3 (ez-octet (+ 224 (shr n 12))) (ez-octet (+ 128 (logand (shr n 6) 63))) (ez-octet (+ 128 (logand n 63)))))
(defun ez-marker ((hex str) (n i64)) str
  (require (< n 63744) "E_ELISP_IR: cannot transport zero byte")
  (let ((m (ez-private n)))
    (if (< (ez-find hex m 0) 0) m (ez-marker hex (+ n 1)))))
(defun ez-input ((hex str)) node
  (let ((marker (if (< (ez-find hex "00" 0) 0) "" (ez-marker hex 57344))))
    (one marker (node (console "decode-hex" (if (= marker "") hex (ez-replace hex "00" marker)))))))
(defun ez-module ((text str) (marker str)) str
  (if (= marker "") text
    (progn
      (require (begins text "(elisp-module 1)\n") "E_ELISP_IR: invalid module header")
      (cat3 "(elisp-module 1)\n;lispect-zero " marker (slice text 16 (bytes text))))))
(defun ez-decode ((source0 str)) node
  (let ((prefix0 "(elisp-module 1)\n;lispect-zero "))
    (if (not (begins source0 prefix0)) (one "" (node source0))
      (let* ((p (bytes prefix0)) (end (+ p 6)) (m (slice source0 p end)))
        (require (and (= (peek source0 end) 10) (= (console "encode-hex" (console "decode-hex" m)) m)
                      (>= (hex-number (cat "0x" m)) 15630464) (<= (hex-number (cat "0x" m)) 15705023)
                      (>= (byte-at (console "decode-hex" m) 1) 128) (<= (byte-at (console "decode-hex" m) 1) 191)
                      (>= (byte-at (console "decode-hex" m) 2) 128) (<= (byte-at (console "decode-hex" m) 2) 191))
                 "E_ELISP_IR: invalid zero-byte marker")
        (one m (node (cat "(elisp-module 1)" (slice source0 end (bytes source0)))))))))
(defun ez-write ((path str) (s str) (marker str)) unit
  (let* ((plain (= marker "")) (payload (if plain s (ez-replace (console "encode-hex" s) marker "00")))
         (n (if plain (bytes payload) (shr (bytes payload) 1))))
    (require (= (console (if plain "write-text-new" "write-hex-new") (cat3 path "\n" payload)) (decimal n))
             (cat "E_ELISP_IR: cannot write " path))))

; Inspect file-local controls while the decoded source is resident.
; Only a comment at column zero can request a source-only installation.
(defun ez-next-line ((s str) (i i64)) i64
  (if (or (>= i (bytes s)) (= (byte-at s i) 10)) i (ez-next-line s (+ i 1))))
(defun ez-candidate ((s str) (i i64)) i64
  (cond ((> (+ i 16) (bytes s)) -1)
        ((and (= (byte-at s i) 110) (= (byte-at s (+ i 1)) 111)
              (= (byte-at s (+ i 2)) 45) (= (slice s i (+ i 16)) "no-byte-compile:")) i)
        (else (ez-candidate s (+ i 1)))))
(defun ez-source-only ((s str) (start i64)) bool
  (let ((i (ez-candidate s start)))
    (if (< i 0) false
      (let* ((b (if (= i 0) 0 (byte-at s (- i 1))))
             (p (iv-num i)) (value (space-end s (+ i 16))))
        (while (and (> (pos p) 0) (/= (byte-at s (- (pos p) 1)) 10)) (move p (- (pos p) 1)))
        (or (and (= (peek s (pos p)) 59) (= (peek s value) 116)
                 (not (or (and (>= b 65) (<= b 90)) (and (>= b 97) (<= b 122))))
                 (< value (ez-next-line s i)))
            (ez-source-only s (+ i 16)))))))
