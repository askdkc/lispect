;;; -*- lexical-binding: t; -*-
;; Call through actual subrs. Evaluating (car x) etc. could use byte codes.
(require 'cl-lib)
(require 'bytecomp)
(defconst lp-predicates
  '(null consp atom listp nlistp bare-symbol-p symbol-with-pos-p symbolp
    vectorp recordp stringp multibyte-string-p char-table-p vector-or-char-table-p
    bool-vector-p arrayp sequencep bufferp markerp user-ptrp subrp closurep
    byte-code-function-p interpreted-function-p module-function-p char-or-string-p
    integerp integer-or-marker-p numberp number-or-marker-p floatp threadp mutexp
    condition-variable-p hash-table-p overlayp windowp window-configuration-p
    characterp processp obarrayp treesit-parser-p treesit-node-p treesit-compiled-query-p))
(defconst lp-all (append lp-predicates
                        '(eq identity car car-safe cdr cdr-safe setcar setcdr remove-pos-from-symbol
                          safe-length proper-list-p memq assq rassq
                          length length< length> length= string-bytes)))
(cl-assert (= 63 (length (delete-dups (copy-sequence lp-all)))))
(dolist (name lp-all)
  (let ((subr (symbol-function name)))
    (cl-assert (subrp subr))
    (prin1 (list name (subr-arity subr) (documentation subr t)))
    (terpri)))
(defun lp-direct (name &rest args)
  (apply (symbol-function name) args))
(let* ((bare 'lp-name)
       (pos (position-symbol bare 17))
       (other (position-symbol bare 31))
       (mutex (make-mutex))
       (proc (make-pipe-process :name "lp-defun" :noquery t))
       (samples
        (list nil t 'a :abc bare pos other (position-symbol 'nil 1)
              -1 0 1 127 128 #x10ffff #x3fffff #x400000 most-positive-fixnum
              most-negative-fixnum (1+ most-positive-fixnum) (1- most-negative-fixnum)
              0.0 -1.5 (list 1 2) (cons 'a 'b) [] [1 2] (record 'r 1 2)
              (string-as-multibyte "abc") "" "日本語" (unibyte-string 0 128 255)
              (make-bool-vector 3 t) (make-char-table 'lp-ct) (current-buffer)
              (point-marker) (make-overlay 1 1) (selected-window) (selected-frame)
              (current-window-configuration) (make-hash-table) (obarray-make)
              (current-thread) mutex (make-condition-variable mutex) proc
              (treesit-query-compile 'lp-test "(_) @value")
              (symbol-function 'car) (lambda (x) x) (byte-compile (lambda (x) (1+ x))))))
  (unwind-protect
      (progn
        (garbage-collect)
        (dolist (enabled '(nil t))
          (let ((symbols-with-pos-enabled enabled))
            (dolist (a samples)
              (cl-assert (eq (lp-direct 'identity a) a))
              (dolist (name lp-predicates)
                (princ (if (lp-direct name a) "1" "0")))
              (cl-assert (eq (lp-direct 'characterp a t) (lp-direct 'characterp a)))
              (dolist (b samples) (princ (if (lp-direct 'eq a b) "1" "0")))
              (terpri))
            (cl-assert (eq bare (lp-direct 'remove-pos-from-symbol pos)))
            (cl-assert (eq enabled (lp-direct 'eq pos other)))
            (cl-assert (eq enabled (lp-direct 'symbolp pos)))))
        (dolist (name '(car cdr car-safe cdr-safe))
          (dolist (x '(nil (1 . 2) (a b) 1 :keyword [1] "abc"))
            (prin1 (condition-case err (lp-direct name x) (error err)))))
        (dolist (name '(setcar setcdr))
          (dolist (x '(nil 7 :keyword [1] "abc"))
            (prin1 (condition-case err (lp-direct name x 3) (error err)))))
        (let ((pair (cons 1 2)) (v (vector 'value)))
          (cl-assert (eq v (lp-direct 'setcar pair v)))
          (cl-assert (eq pair (lp-direct 'setcdr pair pair)))
          (garbage-collect)
          (cl-assert (eq pair (lp-direct 'cdr-safe pair)))
          (cl-assert (eq v (lp-direct 'car-safe pair)))
          (lp-direct 'setcdr pair nil)))
    (delete-process proc)))
;; Compare both the observable count and the exact offending list cell.
(dolist (size '(1 2 3 5 6 7 14 15 30 31 61 62 63 257 65534 65535 65536 131071))
  (let* ((xs (make-list size 'a)) (last (last xs)))
    (cl-assert (= size (lp-direct 'safe-length xs) (lp-direct 'proper-list-p xs)))
    (setcdr last 'dotted)
    (cl-assert (= size (lp-direct 'safe-length xs)))
    (cl-assert (null (lp-direct 'proper-list-p xs)))
    (dolist (fn '(memq assq rassq))
      (condition-case err
          (progn (lp-direct fn 'missing xs) (error "Missed dotted tail"))
        (wrong-type-argument
         (cl-assert (and (eq (cadr err) 'listp) (eq (caddr err) xs))))))
    (dolist (start (list 0 (/ size 2) (1- size)))
      (setcdr last (nthcdr start xs))
      (cl-assert (null (lp-direct 'proper-list-p xs)))
      (prin1 (list size start (lp-direct 'safe-length xs)))
      (dolist (fn '(memq assq rassq))
        (condition-case err
            (progn (lp-direct fn 'missing xs) (error "Missed cycle"))
          (circular-list
           (prin1 (cl-loop for i below size for p = xs then (cdr p)
                           when (eq p (cadr err)) return i)))))
      (setcdr last nil))))
(dolist (enabled '(nil t))
  (let* ((symbols-with-pos-enabled enabled)
         (key 'lp-needle) (position (position-symbol key 42))
         (entry (cons position position)) (tail (list position entry))
         (list (cons 'skip tail)))
    (cl-assert (eq (lp-direct 'memq key list) (and enabled tail)))
    (dolist (fn '(assq rassq))
      (cl-assert (eq (lp-direct fn key list) (and enabled entry)))
      (cl-assert (eq (lp-direct fn position list) entry)))))
;; Compare subr results without byte-compiler open coding. Include int
;; truncation boundaries in length_internal and non-fixnum error precedence.
(defun lp-length-result (fn &rest args)
  (condition-case err
      (apply #'lp-direct fn args)
    (wrong-type-argument (list 'wrong-type-argument (cadr err)))
    (circular-list 'circular-list)))
(dolist (seq (list nil '(a) '(a b c) '(a b . tail) [nil t] (record 'lp 1 2 3)
                   (make-bool-vector 129 t) (make-char-table 'lp-size)
                   (lambda (x) x) (byte-compile (lambda (x) x))
                   "" "a\0b" (unibyte-string 255 0 1) "日本語🙂"
                   1 'not-a-sequence))
  (prin1 (list (lp-length-result 'length seq) (lp-length-result 'string-bytes seq)))
  (dolist (n (list -1 0 1 2 3 4 5 129 4194304 2147483647 2147483648 4294967297
                   most-negative-fixnum most-positive-fixnum (1+ most-positive-fixnum) nil 1.5))
    (dolist (op '(length< length> length=))
      (prin1 (lp-length-result op seq n)))))
(let ((circle (list 'a 'b 'c)))
  (setcdr (last circle) circle)
  (unwind-protect
      (progn
        (cl-assert (eq (lp-length-result 'length circle) 'circular-list))
        (dolist (n '(65533 65534 65535 65536 65537))
          (dolist (op '(length< length> length=))
            (prin1 (lp-length-result op circle n)))))
    (setcdr (nthcdr 2 circle) nil)))
(princ "\n63 primitive registrations, dynamic calls, errors and mutations passed\n")
