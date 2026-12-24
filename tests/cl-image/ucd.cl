
;; The definitions are extracted verbatim from the selected SBCL tree.
;; Exercise the parser and range boundaries without rebuilding Unicode.
(prin1 (split-string "a;;b;" #\;))
(terpri)
(prin1 (list (parse-codepoints "  0041 1F642  ")
             (parse-codepoints "3042" :singleton-list nil)
             (parse-codepoint-range "0041..005A ")
             (parse-codepoint-range "10FFFF")))
(terpri)
(let ((ranges #(0 2 10 12 50 51)))
  (prin1 (mapcar (lambda (x) (ordered-ranges-member x ranges))
                 '(-1 0 2 3 9 10 12 13 49 50 51 52)))
  (terpri))
(defparameter *bidi-classes* (make-hash-table :test #'equal))
(dolist (kind '("AL" "R" "BN" "ET" "L"))
  (setf (gethash kind *bidi-classes*) kind))
(prin1 (mapcar #'unallocated-bidi-class '(0 #x590 #x600 #x20a0 #x20d0 #xFDD0 #x10ffff)))
(terpri)
t

;; HASH-MISC interns equal records once. Verify the zero index as well
;; as the last allowed insertion and the upstream overflow condition.
(defparameter *misc-hash* (make-hash-table :test #'equal))
(defparameter *misc-table* (make-array 2 :fill-pointer 0))
(let ((first (hash-misc 1 2 3 4 5 6 7 8 9))
      (again (hash-misc 1 2 3 4 5 6 7 8 9))
      (next (hash-misc 1 2 3 4 5 6 7 8 10)))
  (assert (equal (list first again next) '(0 0 1)))
  (assert (= (fill-pointer *misc-table*) 2))
  (assert (eq (aref *misc-table* first) (aref *misc-table* again)))
  (assert (handler-case (progn (hash-misc 1 2 3 4 5 6 7 8 11) nil) (error () t)))
  (prin1 (list first again next (aref *misc-table* next)))
  (terpri))
t
