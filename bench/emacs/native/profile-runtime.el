;;; -*- lexical-binding: t; -*-
(let ((gc-cons-threshold most-positive-fixnum) (case-fold-search nil)
      (searchp (equal (getenv "MEASURE") "search")))
  (with-temp-buffer
    (dotimes (i 25000) (insert "TODO 123 alpha beta\n"))
    (garbage-collect)
    (let ((start (float-time)) (n 0))
      (while (< (- (float-time) start) 4.3)
        (unless (if searchp (= (how-many "TODO [0-9]+" (point-min) (point-max)) 25000)
                  (= (count-words (point-min) (point-max)) 100000))
          (error "Wrong result"))
        (setq n (1+ n)))
      (princ (list searchp n (* 1000 (/ (- (float-time) start) n)))))))
