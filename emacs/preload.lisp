; Append to the hosted compiler definitions, exactly as for editor.lisp.
; Emit the 28 depth-two through depth-four car/cdr compositions.
(print ";;; -*- lexical-binding: t; -*-")
(let ((seen (node "")))
  (each (em-forms (read-file (cat (arg 0) "/lisp/subr.el")))
    (lambda ((entry node)) unit
      (let ((x (at entry 0)))
        (when (and (= (head x) "defun") (>= (size x) 4))
          (let* ((name (get x 1)) (n (bytes name)))
            (when (and (>= n 4) (<= n 6) (= (peek name 0) 99) (= (peek name (- n 1)) 114)
                       (fold (i 1 (- n 1)) (ok true)
                         (and ok (or (= (peek name i) 97) (= (peek name i) 100)))))
              (require (not (found (lookup seen name))) "duplicate list selector")
              (put seen name)
              (print (tag entry))))))))
  (require (= (size seen) 28) "missing list selectors in subr.el"))
