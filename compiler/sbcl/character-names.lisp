; SBCL src/code/target-unicode.lisp *BASE-CHAR-NAME-ALIST* and the
; hexadecimal path through NAME-CHAR. CMUCL, Carnegie Mellon University,
; public domain. See COPYING, CREDITS and LICENSE-unicode.
(defun su-base-names ((out node)) unit
  (each (read-all "(0 \"Nul\") (1 \"Soh\") (2 \"Stx\") (3 \"Etx\") (4 \"Eot\") (5 \"Enq\")
    (6 \"Ack\") (7 \"Bel\") (8 \"Backspace\") (9 \"Tab\") (10 \"Newline\") (11 \"Vt\")
    (12 \"Page\") (13 \"Return\") (14 \"So\") (15 \"Si\") (16 \"Dle\") (17 \"Dc1\")
    (18 \"Dc2\") (19 \"Dc3\") (20 \"Dc4\") (21 \"Nak\") (22 \"Syn\") (23 \"Etb\")
    (24 \"Can\") (25 \"Em\") (26 \"Sub\") (27 \"Esc\") (28 \"Fs\") (29 \"Gs\")
    (30 \"Rs\") (31 \"Us\") (32 \"Space\") (127 \"Rubout\")
    (130 \"Break-Permitted\") (131 \"No-Break-Permitted\") (133 \"Next-Line\")
    (134 \"Start-Selected-Area\") (135 \"End-Selected-Area\") (136 \"Character-Tabulation-Set\")
    (137 \"Character-Tabulation-With-Justification\") (138 \"Line-Tabulation-Set\")
    (139 \"Partial-Line-Forward\") (140 \"Partial-Line-Backward\") (141 \"Reverse-Linefeed\")
    (142 \"Single-Shift-Two\") (143 \"Single-Shift-Three\") (144 \"Device-Control-String\")
    (145 \"Private-Use-One\") (146 \"Private-Use-Two\") (147 \"Set-Transmit-State\")
    (148 \"Cancel-Character\") (149 \"Message-Waiting\") (150 \"Start-Guarded-Area\")
    (151 \"End-Guarded-Area\") (152 \"Start-String\") (154 \"Single-Character-Introducer\")
    (155 \"Control-Sequence-Introducer\") (156 \"String-Terminator\")
    (157 \"Operating-System-Command\") (158 \"Privacy-Message\") (159 \"Application-Program-Command\")")
    (lambda ((r node)) unit (set-at! out (pos (at r 0)) (at (at r 1) 0)))))
(defun su-alias-code ((key str)) i64
  (cond ((and (= (bytes key) 2) (= (byte-at key 0) 94))
         (let ((c (byte-at (dialect-upper key) 1)))
           (if (and (>= c 64) (<= c 95)) (- c 64) -1)))
        ((= key "null") 0) ((= key "bs") 8) ((= key "ht") 9)
        ((ci-has " linefeed lf nl " key) 10)
        ((ci-has " form formfeed ff np " key) 12) ((= key "cr") 13)
        ((ci-has " escape altmode alt " key) 27) ((= key "sp") 32)
        ((ci-has " delete del " key) 127) (else -1)))
(defun su-name-hex ((key str)) i64
  (let ((start (if (= (peek key 1) 43) 2 1)))
    (if (<= (bytes key) start) -1
      (fold (i start (bytes key)) (code 0)
        (let ((digit (cr-radix-digit (byte-at key i))))
          (if (or (< digit 0) (>= digit 16) (< code 0) (>= code (/ (ca-code-limit) 16)))
            -1 (+ (* code 16) digit)))))))
(defun cs-code ((s node) (name str)) i64
  (let* ((key (lower name)) (names (at s 26)) (hex (if (begins key "u") (su-name-hex key) -1))
         (alias (su-alias-code key)))
    (cond ((< (bytes key) 2) -1) ((>= hex 0) hex) ((>= alias 0) alias)
          (else (fold (i 0 (size names)) (k -1)
                  (if (and (found (at names i)) (= key (lower (get names i)))) i k))))))
(defun sm-character ((s node) (spelling str)) node
  (if (and (> (bytes spelling) 0) (= (sp-next-char spelling 0) (bytes spelling)))
    (one "char" (node spelling))
    (let ((v (ca-char-scalar s (iv-num (cs-code s spelling)))))
      (if (ci-null v) (ci-error s "reader-error" (cat "unknown character name " spelling)) v))))
