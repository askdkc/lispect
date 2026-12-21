; Build the image's character database from the UnicodeData bundled with
; the same SBCL checkout. Do not depend on the host's locale at run time.
(defun su-hex ((s str)) i64
  (fold (i 0 (bytes s)) (v 0)
    (let ((c (byte-at s i)))
      (require (or (and (>= c 48) (<= c 57)) (and (>= c 65) (<= c 70))) "bad UCD numeral")
      (+ (* v 16) (if (>= c 65) (- c 55) (- c 48))))))
(defun su-line ((text str) (start i64) (end i64)) node
  (let ((fields (node "")))
    (fold (i start (+ end 1)) (from start)
      (if (or (= i end) (= (byte-at text i) 59))
        (progn (put fields (slice text from i)) (+ 1 i)) from))
    (require (= (size fields) 15) "bad UnicodeData record") fields))
(defun su-ranges ((src str)) node
  (let* ((table (node "")) (first (iv-num -1)) (last (node "")))
    (fold (i 0 (+ 1 (bytes src))) (from 0)
      (if (and (< i (bytes src)) (/= (byte-at src i) 10)) from
        (progn
          (when (> i from)
            (let* ((fields (su-line src from i)) (code (su-hex (get fields 0)))
                   (name (get fields 1)) (cat0 (get fields 2)) (letter (begins cat0 "L")) (digit (= cat0 "Nd")))
              (when (or letter digit)
                (if (repl-contains name ", First>") (move first code)
                  (let* ((start (if (repl-contains name ", Last>") (pos first) code))
                         (upper (get fields 12)) (lowercase (get fields 13))
                         (attrs (cat4 (if digit "13 " "0 ")
                           (decimal (if (= upper "") 0 (- (su-hex upper) code))) " "
                           (cat3 (decimal (if (= lowercase "") 0 (- (su-hex lowercase) code))) " "
                             (decimal (if digit (- code (integer (get fields 6))) -1))))))
                    (require (and (>= start 0) (<= start code)) "bad UCD range")
                    (if (and (found last) (= attrs (tag last)) (= start (+ 1 (pos (at (at table (- (size table) 1)) 1)))))
                      (move (at (at table (- (size table) 1)) 1) code)
                      (progn (push! table (two attrs (iv-num start) (iv-num code))) (set-tag! last attrs)))
                    (move first -1))))))
          (+ i 1))))
    table))
; Six seven-digit fields per row, offset to accommodate negative deltas.
; The runtime can binary-search the string without reading a Lisp form.
(defun su-pack ((v node)) str
  (let ((str (decimal (+ (pos v) 1114112))))
    (require (= (bytes str) 7) "Unicode field overflow") str))
(defun su-emit ((root str)) unit
  (let* ((table (su-ranges (read-file (cat root "/../tools-for-build/UnicodeData.txt")))) (rows (node "")))
    (each table (lambda ((r node)) unit
      (put rows (su-pack (at r 0))) (put rows (su-pack (at r 1)))
      (each (read-all (tag r)) (lambda ((x node)) unit (put rows (su-pack x))))))
    (require (and (> (size table) 1000) (= (size rows) (* 6 (size table)))) "incomplete Unicode data")
    (print "; Derived from SBCL tools-for-build/UnicodeData.txt. See LICENSE-unicode.")
    (print (cat4 "(defun sp-unicode () node (two " (dialect-literal (decimal (size table)))
                 " (node (cat " (cat (dialect-literal (join rows "")) " \"\")) (ci-table 255)))")))))
