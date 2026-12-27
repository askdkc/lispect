; SBCL src/compiler/dump.lisp OPEN-FASL-OUTPUT and src/code/load.lisp
; CHECK-FASL-HEADER, 2.6.11. CMUCL, Carnegie Mellon University, public
; domain. See COPYING and CREDITS. ARM64 has 8-byte words.
(defun fh-features ((features node)) str
  (let ((out (node "names")))
    (each (read-all "gencgc mark-region-gc msan sb-safepoint sb-thread sb-unicode")
      (lambda ((name node)) unit
        (when (fold (i 0 (size features)) (yes false)
                (or yes (= (ci-kw (at features i)) (tag name))))
          (put out (dialect-upper (tag name))))))
    (cat3 "(" (join out " ") ")")))
(defun fh-write ((out node) (text str) (counted bool)) unit
  (when counted (nf-put out (bytes text) 4))
  (fold (i 0 (bytes text)) (k 0) (push! out (iv-num (byte-at text i))) k)
  (progn0))
(defun fh-header ((where str) (version str) (features str)) node
  (let ((out (node "octets")))
    (fh-write out (cat3 "# FASL\n  compiled from " where "\n  using SBCL version ") false)
    (fh-write out (cat version "\n") false)
    (push! out (iv-num 255))
    (fh-write out "ARM64" true) (nf-put out 78 8)
    (fh-write out version true) (fh-write out features true) out))
(defun fh-version ((version str)) str
  (let ((end (bytes version)))
    (if (and (> end 4) (= (slice version (- end 4) end) "-WIP"))
      (slice version 0 (- end 4)) version)))
(defun fh-counted ((s node) (src node) (p node)) str
  (let ((offset (+ (pos p) 4)))
    (if (> offset (size src)) (progn (ci-error s "end-of-file" "truncated FASL string count") "")
      (let* ((n (nf-read src (pos p) 4)) (end (+ offset n)) (parts (node "bytes")))
        (if (> end (size src)) (progn (ci-error s "end-of-file" "truncated FASL string") "")
          (progn
            (fold (i offset end) (k 0)
              (let ((code (at src i)))
                (if (and (integer? (tag code)) (> (pos code) 0) (< (pos code) 128))
                  (push! parts (at (at s 19) (pos code)))
                  (progn (ci-error s "invalid-fasl-header" "non-ASCII compatibility field") (progn0)))) k)
            (move p end) (join parts "")))))))
(defun fh-prefix ((s node) (src node) (p node)) node
  (let ((magic "# FASL") (text (node "octets")))
    (when (and (< (+ 1 (pos p)) (size src)) (= (get src (pos p)) "35") (= (get src (+ 1 (pos p))) "33"))
      (while (and (< (pos p) (size src)) (/= (get src (pos p)) "10")) (move p (+ 1 (pos p))))
      (when (< (pos p) (size src)) (move p (+ 1 (pos p)))))
    (let ((start (pos p)))
      (while (and (< (pos p) (size src)) (/= (get src (pos p)) "255") (ci-ok s))
        (let ((i (- (pos p) start)) (v (at src (pos p))))
          (when (and (< i (bytes magic)) (/= (pos v) (byte-at magic i)))
            (ci-error s "invalid-fasl-header" "expected # FASL") (progn0))
          (when (> i 0) (push! text v))
          (move p (+ 1 (pos p)))))
      (cond ((not (ci-ok s)) (ci-nil))
            ((>= (pos p) (size src)) (ci-error s "end-of-file" "unterminated FASL header"))
            ((< (- (pos p) start) (bytes magic)) (ci-error s "invalid-fasl-header" "short FASL magic"))
            (else (move p (+ 1 (pos p))) text)))))
(defun fh-read ((s node) (src node) (cursor node) (version str) (features str)) node
  (let* ((p (iv-num (pos cursor))) (description (fh-prefix s src p))
         (impl (if (ci-ok s) (fh-counted s src p) "")))
    (cond ((not (ci-ok s)) (ci-nil))
          ((/= impl "ARM64") (ci-error s "invalid-fasl-implementation" impl))
          ((> (+ (pos p) 8) (size src)) (ci-error s "end-of-file" "truncated FASL version"))
          (else
           (let ((format0 (nf-read src (pos p) 8)))
             (move p (+ 8 (pos p)))
             (let* ((compiler (if (<= format0 76) "1.0.11.18" (fh-counted s src p)))
                    (flags (if (ci-ok s) (fh-counted s src p) "")))
               (cond ((not (ci-ok s)) (ci-nil))
                     ((/= (fh-version compiler) (fh-version version)) (ci-error s "invalid-fasl-version" compiler))
                     ((/= flags features) (ci-error s "invalid-fasl-features" flags))
                     (else
                      (move cursor (pos p))
                      (let ((items (add (add (two "args" (dl-text impl) (dl-text compiler))
                                             (iv-num format0)) (dl-text flags))))
                        (two "values" (dl-suffix items 0) description))))))))))
