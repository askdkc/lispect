; SBCL 2.6.11 src/code/defstruct.lisp PARSE-DEFSTRUCT-OPTIONS and
; DD-DEFAULT-CONSTRUCTOR. CMUCL, Carnegie Mellon University, public domain.
; See COPYING and CREDITS. Keyword constructors precede BOA constructors.
(defun sd-ctors ((s node) (options node) (default (fn () node))) node
  (let ((keyword (node "ctors")) (boa (node "ctors")) (disabled (missing)))
    (each options (lambda ((opt node)) unit
      (when (and (ci-ok s) (= (ci-kw (sd-first opt)) "constructor"))
        (let* ((args (ci-pack s (ci-cdr opt))) (n (size args))
               (name (if (= n 0) (funcall default) (at args 0))))
          (cond ((> n 2) (ci-bad s "DEFSTRUCT :constructor") (progn0))
                ((ci-null name) (set-tag! disabled "yes"))
                ((/= (tag name) "sym") (ci-bad s "invalid constructor name") (progn0))
                ((= n 2) (push! boa (two "boa" name (at args 1))))
                (else (push! keyword (two "keyword" name (missing)))))))))
    (cond ((found disabled)
           (when (> (+ (size keyword) (size boa)) 0)
             (ci-error s "error" "conflicting DEFSTRUCT constructors") (progn0))
           (node "ctors"))
          (else
            (when (= (+ (size keyword) (size boa)) 0) (push! keyword (two "keyword" (funcall default) (missing))))
            (each boa (lambda ((ctor node)) unit (push! keyword ctor))) keyword))))
(defun sd-default-ctor ((ctors node)) node
  (if (and (> (size ctors) 0) (= (get ctors 0) "keyword")) (at (at ctors 0) 0) (missing)))
; src/code/sharpm.lisp SHARP-S. The reader passes values as data and
; leaves validation of unknown keywords to the normal constructor.
(defun sd-sharp-args ((s node) (tail node) (as-key (fn (node) node))) node
  (let ((xs (ci-pack s tail)) (args (node "args")))
    (cond ((not (ci-ok s)) (ci-take s) (ci-error s "reader-error" "improper #S argument list"))
          ((/= (rem (size xs) 2) 0) (ci-error s "reader-error" "odd #S argument list"))
          (else
            (fold (i 0 (/ (size xs) 2)) (k 0)
              (when (ci-ok s)
                (let* ((j (* 2 i)) (key (at xs j)))
                  (push! args (if (ci-keyword? key) key (funcall as-key key)))
                  (push! args (at xs (+ j 1))))) 0)
            args))))
; src/code/target-defstruct.lisp %DEFAULT-STRUCTURE-UGLY-PRINT.
(defun sd-render ((name str) (n i64) (limit i64) (field (fn (i64) str)) (value (fn (i64) str))) str
  (let ((parts (one "parts" (node name))) (count (if (< limit 0) n (dt-min limit n))))
    (fold (i 0 count) (k 0)
      (put parts (cat ":" (funcall field i))) (put parts (funcall value (+ i 1))) 0)
    (when (< count n) (put parts "..."))
    (cat3 "#S(" (join parts " ") ")")))
