;; Exact upstream SPLIT-STRING implementation from tools-for-build/ucd.lisp.
(defun split-string (line character)
  (loop for prev-position = 0 then (1+ position)
     for position = (position character line :start prev-position)
     collect (subseq line prev-position position)
     do (unless position
          (loop-finish))))
(dolist (text '("" ";" ";;" ";a;" "a;b;c" "日本;語" "a𠮷b𠮷" "é・あ・・"))
  (dolist (sep '(#\; #\𠮷 #\・ #\Space #\é #\a))
    (assert (equal (split-string text sep) (lispect:ucd-split-string text sep)))))
(assert (equal '("a" "" "b" "") (lispect:ucd-split-string "a;;b;" #\;)))
(assert (handler-case (progn (lispect:ucd-split-string 1 #\;) nil) (type-error () t)))
t
