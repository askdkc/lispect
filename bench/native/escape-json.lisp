; Encode a printable TSV report, including tabs and line endings, as a JSON string.
(defun quote-report ((text str)) str
  (fold (i 0 (bytes text)) (out "")
    (cat out
      (let ((c (byte-at text i)))
        (cond ((= c 9) "\\t")
              ((= c 10) "\\n")
              ((= c 13) "\\r")
              ((= c 34) "\\\"")
              ((= c 92) "\\\\")
              (else (slice text i (+ i 1))))))))
(write "\"")
(write (quote-report (read-file (arg 0))))
(write "\"")
