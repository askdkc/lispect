; Escape a text file for an HTML text node.
(defun escape-html ((text str)) str
  (fold (i 0 (bytes text)) (out "")
    (cat out
      (let ((c (byte-at text i)))
        (cond ((= c 38) "&amp;")
              ((= c 60) "&lt;")
              ((= c 62) "&gt;")
              (else (slice text i (+ i 1))))))))
(write (escape-html (read-file (arg 0))))
