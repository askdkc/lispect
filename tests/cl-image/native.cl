;;; No reference CL or host compiler is called from these tests.
(assert (eq :cons (lispect:representation '(one two))))
(assert (eq :simple-vector (lispect:representation #(one two))))
(assert (eq :fixnum (lispect:representation -4611686018427387904)))
(assert (eq :bignum (lispect:representation 4611686018427387904)))
(assert (eq :bignum (lispect:representation -4611686018427387905)))
(assert (eq :complex (lispect:representation #c(3 4))))
(assert (eq :ratio (lispect:representation 3/4)))
(assert (eq :simple-bit-vector (lispect:representation #*0011)))
(assert (eq :simple-character-string (lispect:representation "abc")))
(assert (eq :character (lispect:representation #\雨)))
(assert (eq :symbol (lispect:representation 'example)))
(assert (eq :bignum (lispect:representation (1+ most-positive-fixnum))))
(assert (eq :bignum (lispect:representation (1- most-negative-fixnum))))
(let* ((symbol (make-symbol "MixedCase")) (name (symbol-name symbol)))
  (lispect:gc :minor)
  (lispect:gc :full)
  (assert (string= name "MixedCase"))
  (assert (eq name (symbol-name symbol))))
(assert (eq :nil (lispect:representation nil)))
(let* ((cell (cons 1 nil)) (v (vector cell cell)))
  (setf (cdr cell) v)
  (lispect:gc :full)
  (setf (car cell) (list #\雨 -4611686018427387904 4611686018427387904))
  (setf (aref v 1) (cons v cell))
  (lispect:gc :minor)
  (assert (eq (cdr (aref v 0)) v))
  (assert (eq (cdr (aref v 1)) cell))
  (assert (eq (car (aref v 1)) v))
  (assert (equal (car cell) '(#\雨 -4611686018427387904 4611686018427387904)))
  (lispect:gc :full)
  (assert (eq (aref v 0) cell)))
(let ((state (list 7)))
  (let ((f (compile nil (lambda (x)
                        (let* ((a (car state)) (b (+ x a)))
                          (lispect:gc :full)
                          (setq state (list b))
                          (if (> b 10) (values b a) (values a b)))))))
    (assert (compiled-function-p f))
    (assert (equal (lispect:code-info f) '(:arm64 0)))
    (assert (equal (multiple-value-list (funcall f 2)) '(7 9)))
    (lispect:gc :minor)
    (assert (equal (multiple-value-list (funcall f 5)) '(14 9)))
    (assert (equal state '(14)))))
(assert (equal (multiple-value-list
                (compile 'test-factorial '(lambda (n) (if (zerop n) 1 (* n (test-factorial (1- n)))))))
               '(test-factorial nil nil)))
(assert (= (test-factorial 10) 3628800))
(let ((fn (compile nil '(lambda (x) (cons x '(payload #\a))))))
  (lispect:gc :full)
  (assert (equal (funcall fn 42) '(42 payload #\a))))
(let* ((*default-pathname-defaults* (make-pathname :directory (pathname-directory *load-pathname*)))
       (file (compile-file "native-lib.cl")))
  (assert (not (fboundp 'test-compiled)))
  (lispect:gc :full)
  (load file)
  (delete-file file)
  (lispect:gc :full)
  (assert (compiled-function-p #'test-compiled))
  (assert (equal (lispect:code-info #'test-compiled) '(:arm64 0)))
  (assert (equal (multiple-value-list (test-compiled 10)) '(14 17))))
(let ((xs nil))
  (dotimes (i 18000) (push i xs))
  (lispect:gc :minor)
  (assert (= (length xs) 18000))
  (assert (= (car xs) 17999))
  (lispect:gc :full)
  (assert (= (car (last xs)) 0)))
(assert (plusp (getf (lispect:heap-statistics) :minor)))
(assert (plusp (getf (lispect:heap-statistics) :full)))
(assert (plusp (getf (lispect:heap-statistics) :forwarded)))
(assert (handler-case (defgeneric the (x)) (program-error () t)))
(assert (handler-case (loop for (x . x) in nil collect x) (program-error () t)))
(assert (handler-case (vector-push (vector)) (program-error () t)))
(let ((fn (compile nil '(lambda (x)
                         (block done
                           (return-from done (values (the integer x) (1+ x)))
                           (return-from done 0))))))
  (assert (equal (lispect:code-info fn) '(:arm64 0)))
  (assert (equal (multiple-value-list (funcall fn 5)) '(5 6))))
(let ((table (make-hash-table)) (count 0))
  (dotimes (i 150) (setf (gethash i table) (list i)))
  (maphash (lambda (k v)
             (assert (= k (car v)))
             (incf count)
             (remhash k table))
           table)
  (assert (= count 150))
  (assert (zerop (hash-table-count table))))
(defclass native-slot () ((x :initform 7)))
(let ((obj (allocate-instance (find-class 'native-slot))))
  (assert (eq (class-of obj) (find-class 'native-slot)))
  (assert (not (slot-boundp obj 'x)))
  (setf (slot-value obj 'x) (list 1 2))
  (lispect:gc :full)
  (assert (equal (slot-value obj 'x) '(1 2))))
(let ((tail (list 'a 'b 'c)))
  (assert (eq (cdr tail) (member-if (lambda (v) (eq v 'b)) tail)))
  (assert (eq tail (adjoin 'a tail))))
(assert (equal (rassoc-if-not #'evenp '(nil (a . 4) (b . 3))) '(b . 3)))
(assert (subsetp '(3 5) '((3) (4) (5)) :test (lambda (x y) (= x (car y)))))
(assert (equal (set-exclusive-or '(1) '(2) :test #'<) nil))
;; Large vectors can go directly into old space even when their
;; contents are still in the nursery.
(let* ((x (cons 1 2)) (v (make-array 10000 :initial-element x)))
  (lispect:gc :minor)
  (assert (eq x (aref v 9999)))
  (lispect:gc :full)
  (setf (aref v 9999) (cons v x))
  (lispect:gc :minor)
  (assert (eq (car (aref v 9999)) v))
  (assert (eq (cdr (aref v 9999)) (aref v 0))))
(lispect:gc :full)
(defparameter *native-live-code* (getf (lispect:heap-statistics) :code-components))
(dotimes (i 36)
  (assert (= (funcall (compile nil '(lambda (v) (+ v 1))) i) (1+ i))))
(lispect:gc :full)
(assert (= *native-live-code* (getf (lispect:heap-statistics) :code-components)))
(assert (= (test-factorial 5) 120))
(with-open-file (stream *load-pathname* :direction :input)
  (assert (equal (directory-namestring stream) (directory-namestring *load-pathname*)))
  (assert (equal (namestring stream) (namestring *load-pathname*))))
(let ((items (list 2 3 4)))
  (assert (eq (second (maplist #'identity items)) (cdr items)))
  (assert (eq items (mapl #'identity items)))
  (assert (equal (mapcon (lambda (tail) (list (car tail))) items) items)))
(let ((ring (list 1 2 3)))
  (setf (cdr (last ring)) ring)
  (assert (eq (adjoin 2 ring) ring))
  (assert (handler-case (adjoin 4 ring) (type-error () t))))
(princ "Native Common Lisp compiler and GC checks passed")
(terpri)
t

; Native paired-boundary binary-search idiom and a different recursive LABELS body.
(defun renamed-range-membership (item vector)
  (labels ((recurse (start end)
             (when (< start end)
               (let* ((i (+ start (truncate (- end start) 2)))
                      (index (* 2 i))
                      (elt1 (svref vector index))
                      (elt2 (svref vector (1+ index))))
                 (cond ((< item elt1) (recurse start i))
                       ((> item elt2) (recurse (+ 1 i) end))
                       (t item))))))
    (recurse 0 (/ (length vector) 2))))
(compile 'renamed-range-membership)
(assert (equal (lispect:code-info #'renamed-range-membership) '(:arm64 0)))
(assert (equal (loop for i from -5 to 30 collect (renamed-range-membership i #(-2 0 4 9 18 22)))
               (loop for i from -5 to 30 collect (if (or (<= -2 i 0) (<= 4 i 9) (<= 18 i 22)) i nil))))
(assert (null (renamed-range-membership 1 #())))
(assert (= (renamed-range-membership (ash 1 100) (vector (ash 1 100) (1+ (ash 1 100)))) (ash 1 100)))
(let ((v (vector 1 2 4 5))) (setf (aref v 2) 3) (assert (= (renamed-range-membership 3 v) 3)))
(assert (handler-case (progn (renamed-range-membership 1 #(0 A)) nil) (type-error () t)))

(let ((fn (compile nil '(lambda (item vector)
                         (labels ((recurse (start end)
                                    (when (< start end)
                                      (let* ((i (+ start (truncate (- end start) 2)))
                                             (index (* 2 i))
                                             (elt1 (svref vector index))
                                             (elt2 (svref vector (1+ index))))
                                        (cond ((< item elt1) (recurse start i))
                                              ((> item elt2) (recurse (+ 1 i) end))
                                              (t (- item)))))))
                           (recurse 0 (/ (length vector) 2)))))))
  (assert (equal (lispect:code-info fn) '(:arm64 0)))
  (assert (= (funcall fn 8 #(5 10)) -8)))

t
(let* ((p (make-package "RANGE-COMPILER-PRIVATE" :use '("COMMON-LISP")))
       (table (copy-readtable))
       (calls 0)
       (fn '(lambda (x) (labels ((f (n) (+ n 1))) (f x)))))
  (setf (readtable-case table) :preserve)
  (set-macro-character #\( (lambda (stream char) (declare (ignore stream char)) (incf calls) (error "compiler invoked user reader")) nil table)
  (let ((*package* p) (*readtable* table))
    (assert (null (find-symbol "ITEM" "RANGE-COMPILER-PRIVATE")))
    (assert (null (find-symbol "RECURSE" "RANGE-COMPILER-PRIVATE")))
    (assert (= (funcall (compile nil fn) 4) 5))
    (assert (= calls 0))
    (assert (eq (readtable-case *readtable*) :preserve))
    (assert (null (find-symbol "ITEM" "RANGE-COMPILER-PRIVATE")))
    (assert (null (find-symbol "RECURSE" "RANGE-COMPILER-PRIVATE")))))
t

; COND tests evaluate once, return only the primary value for a test-only
; clause, preserve body values, and propagate nonlocal return.
(defun native-conditional-probe (kind)
  (let ((n 0))
    (list (multiple-value-list
           (cond ((progn (incf n) nil) (error "unreachable"))
                 ((and (eq kind :bare) (values 5 6)))
                 ((eq kind :body) (incf n) (values 7 8))
                 ((eq kind :exit) (return-from native-conditional-probe :exited))
                 (t :default)))
          n)))
(compile 'native-conditional-probe)
(assert (equal (mapcar #'native-conditional-probe '(:bare :body :exit :default))
               '(((5) 1) ((7 8) 2) :exited ((:default) 1))))
(let ((f (compile nil '(lambda (x) (cond ((plusp x) (values 1 2)) ((minusp x) (values 3 4)) (t))))))
  (assert (equal (mapcar (lambda (x) (multiple-value-list (funcall f x))) '(1 -1 0)) '((1 2) (3 4) (t))))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
t

; FLET function templates are compiled once, but capture distinct runtime
; lexical environments; sibling bodies see the outer function binding.
(defun flet-probe-global (x) (* 10 x))
(defun native-flet-probe (x)
  (let ((n x))
    (flet ((flet-probe-global (y) (values (+ n y) n))
           (next (y) (flet-probe-global y)))
      (list (multiple-value-list (flet-probe-global 3))
            (next 2)
            (funcall #'flet-probe-global 9)))))
(compile 'native-flet-probe)
(assert (equal (native-flet-probe 4) '((7 4) 20 13)))
(let ((f (compile nil '(lambda (x) (flet ((local (y) (+ x y))) (local 3))))))
  (assert (= (funcall f 5) 8))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
(let* ((f (compile nil '(lambda (x) (flet ((get-x () x)) #'get-x))))
       (a (funcall f 5)) (b (funcall f 8)))
  (assert (= (funcall a) 5)) (assert (= (funcall b) 8)) (assert (= (funcall a) 5)))
t

; WHEN/UNLESS use the existing native IF branch, preserve body values,
; and return one NIL on the untaken path.
(let ((f (compile nil '(lambda (x) (when x (values :a :b)))))
      (g (compile nil '(lambda (x) (unless x (values :c :d))))))
  (assert (equal (multiple-value-list (funcall f t)) '(:a :b)))
  (assert (equal (multiple-value-list (funcall f nil)) '(nil)))
  (assert (equal (multiple-value-list (funcall g t)) '(nil)))
  (assert (equal (multiple-value-list (funcall g nil)) '(:c :d)))
  (assert (equal (lispect:code-info f) '(:arm64 0)))
  (assert (equal (lispect:code-info g) '(:arm64 0))))
t

; Ascending DO-only LOOP uses the existing range driver, isolated lexical
; loop cell, multiple body forms and implicit NIL block.
(defun native-counted-loop-probe (start end)
  (let ((acc 0))
    (list (loop for i from start to end do (incf acc i) (incf acc 1)) acc)))
(compile 'native-counted-loop-probe)
(assert (equal (list (native-counted-loop-probe 2 4)
                     (native-counted-loop-probe 5 4)
                     (native-counted-loop-probe -2 2))
               '((nil 12) (nil 0) (nil 5))))
(let ((f (compile nil '(lambda (n)
                         (loop for i from 0 to n do
                           (when (= i 2) (return-from nil :early)))))))
  (assert (eq (funcall f 3) :early))
  (assert (null (funcall f 1)))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
(let* ((f (compile nil '(lambda (n)
                          (let ((i :outer) (saved nil))
                            (loop for i from 0 to n do
                              (when (zerop i) (setq saved (lambda () i))))
                            (list i (funcall saved))))))
       (r (funcall f 3)))
  ; Closures and FINALLY observe the same last in-range lexical value.
  (assert (equal r '(:outer 3)))
  (assert (equal r (eval '(let ((i :outer) (saved nil))
                           (loop for i from 0 to 3 do
                             (when (zerop i) (setq saved (lambda () i))))
                           (list i (funcall saved)))))))
t

; Arithmetic LOOP steps from the visible variable, not a private counter.
(defun range-mutation-probe (n)
  (let ((seen nil) (closures nil))
    (loop for i below n for j = (+ i 10) do
      (push (list i j) seen)
      (push (lambda () (list i j)) closures)
      (when (= i 1) (setq i 3 j 99)))
    (list (reverse seen) (mapcar #'funcall (reverse closures)))))
(assert (equal (range-mutation-probe 5)
               '(((0 10) (1 11) (4 14)) ((4 14) (4 14) (4 14)))))
(compile 'range-mutation-probe)
(assert (equal (range-mutation-probe 5)
               '(((0 10) (1 11) (4 14)) ((4 14) (4 14) (4 14)))))
(assert (= (loop for i below 0 finally (return i)) 0))
(assert (equal (loop for i from 4 downto 0
                     do (when (= i 3) (setq i 1)) collect i)
               '(4 1 0)))
(let ((f (compile nil '(lambda (n)
                         (let ((out nil))
                           (loop for i from 0 to n do
                             (push (lambda () i) out)
                             (when (= i 1) (setq i 2)))
                           (mapcar #'funcall (reverse out)))))))
  (assert (equal (funcall f 4) '(4 4 4 4))))
t

; MULTIPLE-VALUE-LIST materializes the full native value packet, including
; zero and one value, without forcing its primary value at the hook boundary.
(let ((f (compile nil '(lambda (x) (multiple-value-list (values x 2 nil)))))
      (g (compile nil '(lambda () (multiple-value-list (values)))))
      (h (compile nil '(lambda () (multiple-value-list 5)))))
  (assert (equal (funcall f 3) '(3 2 nil)))
  (assert (null (funcall g)))
  (assert (equal (funcall h) '(5)))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
t

; Flat quasiquotes compile unquotes and allocate a new list per call.
(let* ((f (compile nil '(lambda (x) `(start ,(values x 9) 0 ,(+ x 1) end))))
       (a (funcall f 3)) (b (funcall f 4)))
  (setf (car a) 'changed)
  (assert (equal a '(changed 3 0 4 end)))
  (assert (equal b '(start 4 0 5 end)))
  (assert (equal (funcall f 3) '(start 3 0 4 end)))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
(let ((f (compile nil '(lambda (x) `(a ,@x (b ,(car x)) . tail)))))
  (assert (equal (funcall f '(3 4)) '(a 3 4 (b 3) . tail))))
t

; Hash SETF must capture its place before the value changes a lexical key.
(let* ((form '(lambda (key h)
                (setf (gethash key h) (progn (setq key :new) (values 42 99)))))
       (f (compile nil form)) (g (eval form)))
  (dolist (function (list f g))
    (let ((h (make-hash-table)))
      (assert (equal (multiple-value-list (funcall function :old h)) '(42)))
      (assert (= (gethash :old h) 42))
      (assert (null (gethash :new h)))
      (assert (= (hash-table-count h) 1))))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
t

; Short-circuit boolean forms retain the final value packet only.
(let ((forms (list '(lambda (x) (or (values x :a) (values :fallback :b)))
                   '(lambda (x) (and (values x :a) (values :last :b))))))
  (dolist (maker (list (lambda (form) (compile nil form)) #'eval))
    (let ((f (funcall maker (car forms))) (g (funcall maker (cadr forms))))
      (assert (equal (list (multiple-value-list (funcall f 3))
                            (multiple-value-list (funcall f nil))
                            (multiple-value-list (funcall g 3))
                            (multiple-value-list (funcall g nil)))
                     '((3) (:fallback :b) (:last :b) (nil)))))))
(let ((f (compile nil '(lambda () (list (and) (or)
                                        (and nil (error "not reached"))
                                        (or :yes (error "not reached")))))))
  (assert (equal (funcall f) '(t nil nil :yes))))
t
(let ((f (compile nil '(lambda (x) (and x (values :a :b)))))
      (g (compile nil '(lambda (x) (or x (values :a :b))))))
  (assert (equal (lispect:code-info f) '(:arm64 0)))
  (assert (equal (lispect:code-info g) '(:arm64 0))))
t

; The optional GETHASH default expression is evaluated exactly once even
; when the setter does not use its value.
(let ((form '(lambda (h)
               (let ((order nil))
                 (list (setf (gethash (progn (push :key order) :x)
                                      (progn (push :table order) h)
                                      (progn (push :default order) nil))
                             (progn (push :value order) 42))
                       (reverse order) (gethash :x h))))))
  (dolist (maker (list (lambda (form) (compile nil form)) #'eval))
    (assert (equal (funcall (funcall maker form) (make-hash-table))
                   '(42 (:key :table :default :value) 42)))))
t

; Recursive native short-circuit calls must report a Lisp condition rather
; than crashing the host on deep lists; the evaluator remains usable.
(defun native-depth-descend (x)
  (or (null x) (and (consp x) (not (not (native-depth-descend (cdr x)))))))
(compile 'native-depth-descend)
(assert (native-depth-descend (make-list 10)))
(assert (null (ignore-errors (native-depth-descend (make-list 1500)))))
(assert (native-depth-descend (make-list 10)))
t

; COPY-TREE copies even deep spines, shares atoms, and duplicates aliases
; independently. Deep native traversal must stop with a recoverable condition.
(let* ((x (make-list 1500 :initial-element 'a)) (y (copy-tree x))
       (leaf (list 'a 'b)) (tree (cons leaf leaf)) (out (copy-tree tree)))
  (assert (= (length y) 1500))
  (assert (eq (car (nthcdr 1499 y)) 'a))
  (assert (not (eq x y)))
  (assert (not (eq (car out) (cdr out))))
  (assert (equal (car out) leaf))
  (assert (equal (cdr out) leaf))
  (assert (not (eq (car out) leaf))))
t

; Fixed-position SETF resolves the original list before the RHS can rebind it.
(let* ((x (make-list 20 :initial-element nil)) (old x)
       (r (setf (tenth x) (progn (setq x (list :other)) (values :a :b)))))
  (assert (eq r :a))
  (assert (eq (nth 9 old) :a))
  (assert (equal x '(:other)))
  (assert (null (nth 8 old))))
(let ((x (list 0 1 2 3 4 5 6 7 8 9)))
  (setf (second x) :b (third x) :c (fourth x) :d (fifth x) :e (sixth x) :f
        (seventh x) :g (eighth x) :h (ninth x) :i (tenth x) :j)
  (assert (equal x '(0 :b :c :d :e :f :g :h :i :j))))
t


; The ordinary second of a multiple-value packet preserves the zero/one
; value case and exactly-once side effects, without materializing a list.
(let ((f (compile nil '(lambda (mode)
                         (let ((calls 0))
                           (list (second (multiple-value-list
                                           (progn (setq calls (+ calls 1))
                                             (cond ((= mode 0) (values))
                                                   ((= mode 1) (values :one))
                                                   (t (values :one :two :three))))))
                                 calls))))))
  (assert (equal (mapcar f '(0 1 2)) '((nil 1) (nil 1) (:two 1))))
  (assert (equal (lispect:code-info f) '(:arm64 0))))
t
; A locally rebound function still receives the materialized Lisp list.
(let ((f (compile nil '(lambda ()
                         (flet ((second (v) (list :shadow v)))
                           (second (multiple-value-list (values :a :b :c))))))))
  (assert (equal (funcall f) '(:shadow (:a :b :c)))))
t

; A finite proper list is not rejected by an arbitrary spine length cap.
(let ((xs (make-list 100001 :initial-element :entry)))
  (assert (= (length (copy-seq xs)) 100001))
  (assert (eq (car (copy-seq xs)) :entry)))
; Cyclic and dotted arguments still fail rather than hanging or truncating.
(let ((xs (list :a :b :c)))
  (setf (cdr (last xs)) (cdr xs))
  (assert (eq (handler-case (progn (copy-seq xs) :bad)
                (type-error () :rejected)) :rejected)))
(assert (eq (handler-case (progn (copy-seq '(a . b)) :bad)
              (type-error () :rejected)) :rejected))
t

; Conditional LOOP selects exactly one branch and END delimits nesting.
(assert (equal (loop for x in '(1 2 3 4) if (oddp x) append (list x x) else collect x)
               '(1 1 2 3 3 4)))
(assert (equal (loop for x in '(1 2 3 4) unless (oddp x) collect x else collect (- x) end)
               '(-1 2 -3 4)))
(assert (equal (loop for x in '(1 2 3 4)
                  if (oddp x) if (> x 1) collect :big else collect :one end
                  else collect :even end)
               '(:one :even :big :even)))
(let ((calls 0))
  (assert (equal (loop for x in '(1 2 3) if (progn (incf calls) (oddp x)) collect x else collect nil)
                 '(1 nil 3)))
  (assert (= calls 3)))
(assert (= (loop for x in '(1 3) if (evenp x) sum x else sum 0) 0))
t

; ELT captures arguments before the RHS, resolves the element after it.
(let* ((x (list :a :b :c)) (old x) (order nil))
  (setf (elt (progn (push :sequence order) x) (progn (push :index order) 1))
        (progn (push :value order) (setq x (list :new)) :done))
  (assert (equal (list old x (reverse order))
                 '((:a :done :c) (:new) (:sequence :index :value)))))
(let* ((x (list :a :b :c)) (old-tail (cdr x)))
  (setf (elt x 1) (progn (setf (cdr x) (list :new)) :done))
  (assert (equal (list x old-tail) '((:a :done) (:b :c)))))
(let ((v (vector 1 2 3)))
  (setf (elt v 1) 9)
  (assert (equal (list (elt v 0) (elt v 1) (elt v 2)) '(1 9 3))))
(assert (eq (handler-case (progn (setf (elt (list :a) 1) :bad) :bad)
              (type-error () :rejected)) :rejected))
t

;; Ascending bounded integer CAR keys: stable ties, radix boundaries and
;; fallback for keys outside the bounded path and user-defined callbacks.
(defun native-radix-data ()
  (loop for i below 320 collect (cons (mod (* 137 i) 17) i)))
(let* ((base (native-radix-data))
       (pairs (append base (list (cons 2048 :upper) (cons 2047 :lower)
                                 (cons 4194303 :max))))
       (actual (stable-sort pairs #'< :key #'car))
       (reference (stable-sort (append (native-radix-data)
                                  (list (cons 2048 :upper) (cons 2047 :lower)
                                        (cons 4194303 :max)))
                               (lambda (a b) (< a b)) :key #'car)))
  (assert (= (length actual) (length reference)))
  (assert (equal actual reference))
  (assert (equal (cdr (car (last actual))) :max)))
(let* ((actual (stable-sort (append (native-radix-data)
                                   (list (cons -1 :neg) (cons 4194304 :outside)))
                            #'< :key #'car)))
  (assert (eq (cdr (first actual)) :neg))
  (assert (eq (cdr (car (last actual))) :outside)))
(let ((calls 0))
  (flet ((other-key (x) (incf calls) (- (car x))))
    (let ((actual (stable-sort (native-radix-data) #'< :key #'other-key)))
      (assert (> calls 0))
      (assert (= (car (first actual)) 16))
      (assert (= (car (car (last actual))) 0)))))
t

; EQUAL compares full finite cons trees (including dotted tails) without
; arbitrary length/depth failure or mutation of either source.
(defun native-equal-nested (n tail)
  (dotimes (i n tail) (setq tail (cons tail nil))))
(let* ((a (make-list 100001 :initial-element :a))
       (b (make-list 100001 :initial-element :a)))
  (assert (equal a b))
  (setf (car (last b)) :b)
  (assert (not (equal a b)))
  (assert (eq (car (last a)) :a)))
(assert (equal (native-equal-nested 180 :a) (native-equal-nested 180 :a)))
(assert (not (equal (native-equal-nested 180 :a) (native-equal-nested 180 :b))))
(assert (equal '(a . b) '(a . b)))
(assert (not (equal '(a . b) '(a . c))))
(assert (equal (copy-seq "abc") "abc"))
(assert (not (equal (make-symbol "A") (make-symbol "A"))))
t

; Direct self-tail calls use a new lexical activation without accumulating
; native host frames; non-tail recursion retains the depth recovery check.
(defun native-tail-equal (xs ys)
  (cond ((eq xs ys) t)
        ((consp xs) (and (consp ys)
                          (native-tail-equal (car xs) (car ys))
                          (native-tail-equal (cdr xs) (cdr ys))))
        (t (eql xs ys))))
(compile 'native-tail-equal)
(assert (native-tail-equal (make-list 1500 :initial-element :x)
                          (make-list 1500 :initial-element :x)))
(assert (not (native-tail-equal (make-list 1500 :initial-element :x)
                               (append (make-list 1499 :initial-element :x) '(:y)))))
(defun native-tail-values (n)
  (if (zerop n) (values :a :b) (native-tail-values (1- n))))
(compile 'native-tail-values)
(assert (equal (multiple-value-list (native-tail-values 1500)) '(:a :b)))
t
; Self-tail activation captures fresh lexical cells; dynamic bindings and
; replacement of the named callee retain the ordinary invocation path.
(defun native-tail-capture (n acc)
  (if (zerop n) (mapcar #'funcall acc)
      (native-tail-capture (1- n) (cons (lambda () n) acc))))
(compile 'native-tail-capture)
(assert (equal (native-tail-capture 6 nil) '(1 2 3 4 5 6)))
(defparameter *native-tail-special* :outer)
(defun native-tail-special (n *native-tail-special*)
  (if (zerop n) *native-tail-special*
      (native-tail-special (1- n) (cons n *native-tail-special*))))
(compile 'native-tail-special)
(assert (equal (list (native-tail-special 4 nil) *native-tail-special*) '((1 2 3 4) :outer)))
(defun native-tail-replaced (x)
  (if (zerop x) :old
      (native-tail-replaced (progn (setf (symbol-function 'native-tail-replaced)
                                        (lambda (n) (list :new n))) (1- x)))))
(compile 'native-tail-replaced)
(assert (equal (native-tail-replaced 5) '(:new 4)))
(defparameter *native-tail-cleanup* nil)
(defun native-tail-cleanup (n)
  (if (zerop n) :done
      (unwind-protect (native-tail-cleanup (1- n)) (push n *native-tail-cleanup*))))
(compile 'native-tail-cleanup)
(assert (equal (list (native-tail-cleanup 5) *native-tail-cleanup*) '(:done (5 4 3 2 1))))
t

; Numeric dispatch rejects arity before checking the types of excess values.
(defun native-num-arity (fn args)
  (handler-case (progn (apply fn args) :accepted)
    (program-error () :program-error)
    (type-error () :type-error)))
(dolist (item (list (list #'abs '(0 0)) (list #'abs '(0 nil nil))
                   (list #'zerop '(0 1)) (list #'ash '(1))
                   (list #'expt '(1 2 3)) (list #'float '(1 2 3))
                   (list #'complex '(1 2 3)) (list #'random '(1 2 3))))
  (assert (eq (apply #'native-num-arity item) :program-error)))
(assert (equal (list (+) (*) (gcd) (lcm) (abs -3)) '(0 1 0 1 3)))
(assert (= (floor 3 2) 1))
(assert (= (min 3 2 1) 1))
t

; Unicode domain and integer bounds are explicit; invalid CODE-CHAR
; arguments carry their real datum and expected integer interval.
(assert (and (constantp 'char-code-limit) (= char-code-limit 1114112)))
(dolist (i '(0 127 128 2047 2048 65535 65536 1114111))
  (assert (= (char-code (code-char i)) i)))
(assert (null (code-char 55296)))
(dolist (x '(-1 1114112 18446744073709551616 1/2))
  (assert (handler-case (progn (code-char x) nil)
    (type-error (c) (and (eql x (type-error-datum c))
                        (not (typep x (type-error-expected-type c)))
                        (typep 0 (type-error-expected-type c)))))))
(assert (and (typep 5 '(integer 0 5)) (not (typep 5 '(integer 0 (5))))
             (typep 18446744073709551616 '(integer 1 *))
             (not (typep 18446744073709551616 '(integer * 5)))))
t

;; Random state copies own their limbs; the default is dynamically bound.
(let* ((a (make-random-state)) (b (make-random-state a)))
  (assert (and (random-state-p a) (typep a 'random-state) (not (eq a b))))
  (assert (not (random-state-p '(1 . 2))))
  (lispect:gc :full)
  (dotimes (i 24)
    (assert (= (random 1000000000000 a) (random 1000000000000 b))))
  (let* ((*random-state* (make-random-state a)) (c (make-random-state)))
    (assert (= (random 1000) (random 1000 c))))
  (assert (random-state-p (make-random-state t)))
  (let ((f (compile nil (lambda (state bound) (random bound state)))))
    (dolist (bound '(0.1 1.0 2.0d0 1.0d-100))
      (let ((v (funcall f a bound)))
        (assert (and (typep v (if (typep bound 'double-float) 'double-float 'single-float))
                     (<= 0 v) (< v bound)))))))
(assert (eq :type-error (handler-case (random 0) (type-error () :type-error))))
(assert (eq :type-error (handler-case (random 1/2) (type-error () :type-error))))
(assert (eq :type-error (handler-case (random 10 nil) (type-error () :type-error))))
(assert (eq :type-error (handler-case (make-random-state 1) (type-error () :type-error))))

(dolist (bad '(0 -1 0.0 -0.1 1/2 "bad"))
  (assert (handler-case (progn (random bad) nil)
    (type-error (c) (and (eql bad (type-error-datum c))
                         (not (typep bad (type-error-expected-type c)))
                         (typep 1 (type-error-expected-type c))
                         (typep 0.1 (type-error-expected-type c)))))))
t

;; Sequential IN/= drivers use shared lexical cells and compiled forms.
(defun ll-native (rows)
  (let ((out nil))
    (loop for (a . b) in rows for x = (+ a b)
          for (p q) = (list x (* x 2))
          unless (evenp p) do (setq out (cons (list p q) out)))
    out))
(compile 'll-native)
(assert (equal (lispect:code-info #'ll-native) '(:arm64 0)))
(assert (equal (ll-native '((1 . 2) (2 . 2) (3 . 4))) '((7 14) (3 6))))
(assert (null (ll-native nil)))
(let ((f (compile nil (lambda (rows)
                        (let ((cs nil))
                          (loop for a in rows for b = (+ a 1)
                                do (push (lambda () (list a b)) cs))
                          (lispect:gc :full)
                          (mapcar #'funcall cs))))))
  (assert (equal (funcall f '(1 2 3)) '((3 4) (3 4) (3 4)))))
(let ((f (compile nil (lambda (rows)
                        (loop for a in rows for b = (+ a 1)
                              unless (< b 4) do (return b))))))
  (assert (= (funcall f '(1 2 3 4)) 4))
  (assert (null (funcall f '(1 2)))))
t

;; Collecting the hash snapshot's fresh pairs must not alias the table.
(let ((h (make-hash-table)))
  (setf (gethash :a h) '(1 2) (gethash :b h) nil (gethash :c h) 3)
  (let* ((xs (loop for k being the hash-keys in h using (hash-value v) collect (cons k v)))
         (ys (loop for k being the hash-keys in h using (hash-value v) collect (cons k v))))
    (assert (= 3 (length xs)))
    (assert (every (lambda (p) (eq (cdr p) (gethash (car p) h))) xs))
    (assert (not (eq (car xs) (car ys))))
    (rplacd (car xs) :changed)
    (assert (not (eq (gethash (caar xs) h) :changed))))
  (assert (= 3 (length (loop for v being the hash-values in h using (hash-key k) collect (cons k v)))))
  (assert (= 1 (length (loop repeat 1 for k being the hash-keys in h using (hash-value v) collect (cons k v)))))
  ;; A lexical CONS changes the user-visible operation; never take the fast branch.
  (let ((called 0))
    (flet ((cons (a b) (setq called (1+ called)) (list a b)))
      (assert (= 3 (length (loop for k being the hash-keys in h using (hash-value v) collect (cons k v))))))
    (assert (= called 3))))
t

;; Floating quotient operators preserve the two-value rounding contract.
(assert (equal (multiple-value-list (ffloor 7 3)) '(2.0 1)))
(assert (equal (multiple-value-list (fceiling -7 3)) '(-2.0 -1)))
(assert (equal (multiple-value-list (fround 5 2)) '(2.0 1)))
(assert (equal (multiple-value-list (fround 7 2)) '(4.0 -1)))
(assert (equal (multiple-value-list (ftruncate -7 3)) '(-2.0 -1)))
(assert (equal (multiple-value-list (ffloor 1/10 0.1)) '(1.0 0.0)))
(assert (equal (multiple-value-list (fceiling 2.5d0 2)) '(2.0d0 -1.5d0)))
(assert (equal (multiple-value-list (ftruncate -1/2)) '(-0.0 -1/2)))
(dolist (op '(ffloor fceiling fround ftruncate))
  (assert (handler-case (funcall op 1 0) (division-by-zero () t)))
  (assert (handler-case (funcall op) (program-error () t)))
  (assert (handler-case (funcall op 1 2 3) (program-error () t)))
  (assert (handler-case (funcall op 'x) (type-error () t)))
  (assert (handler-case (funcall op (expt 10 100)) (floating-point-overflow () t))))
t
;; Floating division rounds before the integer rounding decision.
(assert (equal (multiple-value-list (ffloor 1.0 1/3)) '(3.0 0.0)))
(assert (equal (multiple-value-list (fround 16777217 3.0)) '(5592406.0 -2.0)))
(assert (equal (multiple-value-list (ffloor 0.1d0 0.1)) '(0.0d0 0.1d0)))
t

;; Integer square root returns floor, including exact bignum boundaries.
(dolist (x '(0 1 2 3 4 15 16 17 18446744073709551616 340282366920938463463374607431768211455))
  (let ((r (isqrt x))) (assert (and (integerp r) (<= (* r r) x) (> (* (1+ r) (1+ r)) x)))))
(let* ((x (expt 10 100)) (n (* x x)))
  (assert (= (isqrt n) x))
  (assert (= (isqrt (1- n)) (1- x)))
  (assert (= (isqrt (1+ n)) x)))
(dolist (x '(-1 1.0 1/2 #c(1 2) "x"))
  (assert (handler-case (progn (isqrt x) nil)
    (type-error (c) (and (equal x (type-error-datum c))
                        (typep 0 (type-error-expected-type c))
                        (not (typep x (type-error-expected-type c))))))))
(assert (handler-case (isqrt) (program-error () t)))
(assert (handler-case (isqrt 1 2) (program-error () t)))
t

;; Square root rounds from exact rational midpoint comparisons.
(assert (= (rational (sqrt 2)) 11863283/8388608))
(assert (= (rational (sqrt 2.0d0)) 6369051672525773/4503599627370496))
(assert (eql (sqrt 1/16) 0.25))
(assert (eql (sqrt -0.0d0) -0.0d0))
(assert (equal (sqrt -1) #c(0.0 1.0)))
(assert (equal (sqrt #c(3 4)) #c(2.0 1.0)))
(assert (equal (sqrt #c(-3 -4)) #c(1.0 -2.0)))
(assert (equal (sqrt #c(-4.0d0 -0.0d0)) #c(0.0d0 -2.0d0)))
(assert (and (typep (sqrt (expt 10 50)) 'single-float) (plusp (sqrt (expt 10 50)))))
(assert (handler-case (sqrt (expt 10 80)) (floating-point-overflow () t)))
(assert (handler-case (sqrt 'x) (type-error () t)))
(assert (handler-case (sqrt) (program-error () t)))
(assert (handler-case (sqrt 1 2) (program-error () t)))
t

;; EVAL error arity and cell errors retain the original symbol identity.
(assert (handler-case (eval) (program-error () t)))
(assert (handler-case (eval nil nil) (program-error () t)))
(let ((v (gensym)))
  (assert (handler-case (eval v) (unbound-variable (c) (eq (cell-error-name c) v))))
  (assert (handler-case (eval (list v)) (undefined-function (c) (eq (cell-error-name c) v)))))
t

;; LOOP symbol iteration distinguishes inherited, present and external symbols.
(assert (loop for x being the symbols of "KEYWORD" always (eq (eval x) x)))
(let* ((p (make-package "LOOP-TEST-P" :use nil))
       (q (make-package "LOOP-TEST-Q" :use nil))
       (a (intern "A" p)) (b (intern "B" p)) (c (intern "C" q)))
  (export a p)
  (export c q)
  (use-package q p)
  (let ((all (loop for x being each symbol of p collect x))
        (present (loop for x being the present-symbols of p collect x)))
    (assert (and (= 3 (length all)) (member a all) (member b all) (member c all)))
    (assert (equal (loop for x being the external-symbols in p collect x) (list a)))
    (assert (and (= 2 (length present)) (member a present) (member b present) (not (member c present))))))
t

;; CONSTANTP must reject wrong arity and recognize the actual PI constant.
(assert (handler-case (constantp) (program-error () t)))
(assert (handler-case (constantp nil nil nil) (program-error () t)))
(assert (and (constantp 'pi) (= (rational pi) 884279719003555/281474976710656)))
(assert (and (fboundp 'constantp) (fboundp 'macroexpand) (fboundp 'macroexpand-1)))
(assert (constantp '(+ 1 2)))
(assert (= 3 (sb-int:constant-form-value '(+ 1 2))))
(assert (not (constantp '(+ 1 unknown-variable))))
(assert (not (constantp '(/ 1 0))))
(assert (constantp '(quote (x))))
(assert (= (eval (macroexpand-1 '(when t 1))) 1))
t

;; Local SPECIAL declarations also apply to lambda parameters and &AUX.
(assert (= 11 (flet ((%f () (locally (declare (special *x*)) (incf *x*)))) ((lambda (*x*) (declare (special *x*)) (%f) *x*) 10))))
(assert (eq :good (let ((y :bad1)) (declare (ignore y)) (let ((y :bad2)) (declare (special y)) (flet ((%f () y)) ((lambda (x &aux (y :good)) (declare (special y) (ignore x)) (%f)) nil))))))
(assert (eq :good (let ((x :bad)) (declare (special x)) (flet ((%f () x)) ((lambda (x &aux (y (%f))) (declare (type t y) (special x)) y) :good)))))
(assert (equal '(:good :bad) (let ((x :bad)) (declare (special x)) (let ((f (compile nil (lambda (x) "docs" (declare (special x)) (locally (declare (special x)) x))))) (list (funcall f :good) x)))))
t

;; SUBTYPEP proves inclusion/exclusion only for these exact named types.
(assert (equal (mapcar (lambda (x) (mapcar (lambda (y) (multiple-value-list (subtypep x y))) '(null cons list atom))) '(null cons list atom))
               '(((t t) (nil t) (t t) (t t)) ((nil t) (t t) (t t) (nil t))
                 ((nil t) (nil t) (t t) (nil t)) ((nil t) (nil t) (nil t) (t t)))))
(dolist (pair '((package-error error) (reader-error parse-error) (reader-error stream-error) (simple-type-error simple-condition)))
  (assert (equal (multiple-value-list (subtypep (first pair) (second pair))) '(t t))))
(assert (equal (multiple-value-list (subtypep 'error 'warning)) '(nil t)))
(assert (equal (multiple-value-list (subtypep 'condition 'error)) '(nil t)))
(assert (equal (multiple-value-list (subtypep 'my-unrecognized-name 'condition)) '(nil nil)))
;; The public exclusive bounds match MAKE-ARRAY's actual limits.
(assert (and (>= array-dimension-limit 1024) (typep array-dimension-limit 'fixnum)))
(assert (and (>= array-total-size-limit 1024) (typep array-total-size-limit 'fixnum)))
(assert (equal (array-dimensions (make-array (list (1- array-dimension-limit) 0) :element-type nil))
               (list (1- array-dimension-limit) 0)))
(assert (= (array-total-size (make-array (1- array-total-size-limit) :element-type nil))
           (1- array-total-size-limit)))
(assert (handler-case (make-array (list array-dimension-limit 0) :element-type nil) (error () t)))
(assert (handler-case (make-array (list 2 (ceiling array-total-size-limit 2)) :element-type nil) (error () t)))

;; COPY-SEQ removes fill pointers and adjustability and preserves NIL arrays.
(dolist (kind '(t character bit nil))
  (let* ((x (if (eq kind nil) (make-array 2 :element-type nil)
                (make-array 4 :element-type kind :initial-element (if (eq kind 'character) #\a 1) :fill-pointer 2)))
         (y (copy-seq x)))
    (assert (and (not (eq x y)) (= (length y) 2) (eq (array-element-type y) kind)
                 (not (array-has-fill-pointer-p y)) (typep y 'simple-array)))))
(dolist (x (list 1 #2a((1 2))))
  (assert (handler-case (copy-seq x)
            (type-error (e) (and (eql (type-error-datum e) x)
                                (eq (type-error-expected-type e) 'sequence))))))

;; Sequence queries enforce per-operation keyword and input contracts.
(dolist (fn '(find position count find-if position-if count-if find-if-not position-if-not count-if-not))
  (let ((item (if (member fn '(find position count)) 'a #'symbolp)))
    (dolist (args (list (list item nil :bad t) (list item nil :bad t :allow-other-keys nil)
                       (list item nil 1 2)))
      (assert (handler-case (apply fn args) (program-error () t))))
    (assert (handler-case (funcall fn item 42)
              (type-error (e) (and (= (type-error-datum e) 42)
                                  (eq (type-error-expected-type e) 'sequence)))))))
(assert (handler-case (find 'e '(a b c . d))
          (type-error (e) (and (eq (type-error-datum e) 'd)
                              (eq (type-error-expected-type e) 'list)))))
(assert (equal (list (find 'a '(x a a) :from-end t) (position 'a '(x a a) :from-end t)
                     (count 'a '(a x a a) :start 1 :end 3)
                     (find-if #'numberp '(a 1 b 2) :from-end t)
                     (position-if-not #'numberp '(a 1 b 2) :from-end t))
                '(a 2 1 2 2)))

;; SEARCH and MISMATCH validate required arguments and keyword names first.
(dolist (fn '(search mismatch))
  (dolist (args '(nil ("a") ("a" "a" :key) ("a" "a" bad t)
                  ("a" "a" bad t :allow-other-keys nil) ("a" "a" 1 2)
                  ("a" "a" :test identity) ("a" "a" :test-not identity)
                  ("a" "a" :key cons)))
    (assert (handler-case (apply fn args) (program-error () t))))
  (assert (handler-case (funcall fn "a" 42)
            (type-error (e) (and (= (type-error-datum e) 42)
                                (eq (type-error-expected-type e) 'sequence))))))
(assert (equal (list (search "ab" "zababa" :from-end t) (search "" "abc" :from-end t)
                     (search '(a b) '(x a b a b) :from-end t)
                     (mismatch "zab" "ab" :from-end t)
                     (mismatch "AB" "ab" :test #'char-equal)
                     (search "a" "ba" :bad t :allow-other-keys t))
                '(3 3 3 1 nil 1)))

;; ELT setter rejects indexes past active fill pointer with structured errors.
(dolist (x (list (list 'a 'b) #(1 2)
                 (make-array 4 :initial-element 1 :fill-pointer 2 :adjustable t)
                 (make-array 4 :initial-element 1 :fill-pointer 2)
                 (make-array 4 :element-type 'character :initial-element #\a :fill-pointer 2)
                 "ab" #*01))
  (assert (handler-case (setf (elt x 2) 1)
            (type-error (e) (and (= (type-error-datum e) 2)
                                (not (typep (type-error-datum e) (type-error-expected-type e))))))))
(assert (handler-case (setf (elt 3 0) 1)
          (type-error (e) (and (= (type-error-datum e) 3) (eq (type-error-expected-type e) 'sequence)))))
(let ((x (make-array 4 :initial-element #\a :element-type 'character :fill-pointer 2)))
  (assert (char= (setf (elt x 1) #\b) #\b))
  (assert (equal (list (elt x 1) (aref x 2) (length x)) '(#\b #\a 2))))

;; Metadata queries share the array's shape, not its active sequence length.
(dolist (fn '(array-rank array-dimensions array-total-size adjustable-array-p))
  (assert (handler-case (funcall fn) (program-error () t)))
  (assert (handler-case (funcall fn #(1) nil) (program-error () t)))
  (assert (equal (handler-case (funcall fn '(a))
                   (type-error (e) (list (type-error-datum e) (type-error-expected-type e))))
                 '((a) array))))
(let ((a (make-array 5 :fill-pointer 2 :initial-element 1 :adjustable t)))
  (assert (equal (list (array-rank a) (array-dimensions a) (array-total-size a)
                       (adjustable-array-p a) (array-dimension a 0) (length a))
                 '(1 (5) 5 t 5 2))))
(assert (equal (list (array-dimensions #0a1) (array-rank #0a1) (array-total-size #0a1)
                     (array-dimensions "aあ") (array-dimension "aあ" 0))
                '(nil 0 1 (2) 2)))
(dolist (args '(nil (#(1)) (#(1) 0 nil)))
  (assert (handler-case (apply #'array-dimension args) (program-error () t))))

;; ARRAY-ELEMENT-TYPE preserves the argument and expected type in errors.
(assert (handler-case (apply #'array-element-type nil) (program-error () t)))
(assert (handler-case (apply #'array-element-type (list #(1) nil)) (program-error () t)))
(dolist (x (list nil 5 'foo '(a) #\a))
  (assert (equal (handler-case (array-element-type x)
                  (type-error (e) (list (eql x (type-error-datum e)) (type-error-expected-type e))))
                 '(t array))))
(assert (equal (mapcar #'array-element-type (list #(1 2) #*01 (make-array 2 :element-type 'character)))
               '(t bit character)))

;; Named vector, array and sequence types have definite relationships.
(dolist (pair '((vector array) (vector sequence) (simple-vector simple-array)
                 (simple-base-string simple-string) (simple-base-string array)
                 (simple-bit-vector sequence) (base-string vector)))
  (assert (equal (multiple-value-list (subtypep (first pair) (second pair))) '(t t))))
(dolist (pair '((array vector) (simple-array sequence) (string base-string)
                 (string simple-array) (simple-vector string) (bit-vector string)
                 (sequence array)))
  (assert (equal (multiple-value-list (subtypep (first pair) (second pair))) '(nil t))))
(assert (equal (multiple-value-list (subtypep 'vector 'unknown-type)) '(nil nil)))

(assert (handler-case (subtypep 'null) (program-error () t)))
(assert (handler-case (subtypep 'null 'list nil nil) (program-error () t)))
t

; SUBTYPEP distinguishes nonempty real types from unrestricted complex numbers.
(dolist (x '(complex (complex) (complex *)))
  (assert (equal (multiple-value-list (subtypep x 'complex)) '(t t)))
  (assert (equal (multiple-value-list (subtypep 'complex x)) '(t t)))
  (assert (equal (multiple-value-list (subtypep x 'number)) '(t t)))
  (assert (equal (multiple-value-list (subtypep 'number x)) '(nil t))))
(dolist (x '(bit unsigned-byte signed-byte integer rational ratio real float short-float single-float double-float long-float fixnum bignum (unsigned-byte 1) (signed-byte 100)))
  (assert (equal (multiple-value-list (subtypep x 'complex)) '(nil t)))
  (assert (equal (multiple-value-list (subtypep 'complex x)) '(nil t))))
(assert (equal (multiple-value-list (subtypep 'my-unrecognized-type 'complex)) '(nil nil)))
(assert (equal (multiple-value-list (subtypep '(signed-byte 0) 'complex)) '(nil nil)))

t

; Empty compound types are not nonempty merely because their syntax is a cons.
(dolist (x '(nil (and nil integer) (and integer nil) (and integer (not integer)) (and integer (not real))
             (and (function (t) t) (not function)) (and (function (t) integer) (not (function (t) real)))
             (or) (member) (not t)))
  (assert (equal (multiple-value-list (subtypep x nil)) '(t t))))
(dolist (x '(integer complex list null (member 1)))
  (assert (equal (multiple-value-list (subtypep x nil)) '(nil t))))
(assert (equal (multiple-value-list (subtypep '(and integer float) nil)) '(nil nil)))
(assert (equal (multiple-value-list (subtypep 'unrecognized-type nil)) '(nil nil)))
(assert (equal (multiple-value-list (subtypep '(function (t) integer) '(function (t) real))) '(t t)))
t

(dolist (x '(bit fixnum bignum integer unsigned-byte signed-byte rational ratio (unsigned-byte 1) (signed-byte 100)))
  (assert (eq (upgraded-complex-part-type x) 'rational)))
(assert (eq (upgraded-complex-part-type 'short-float) 'single-float))
(assert (eq (upgraded-complex-part-type 'long-float) 'double-float))
(assert (eq (upgraded-complex-part-type '(single-float 0.0 1.0)) 'single-float))
(assert (eq (upgraded-complex-part-type 'real) 'real))
(assert (null (upgraded-complex-part-type nil)))
(assert (equal (multiple-value-list (subtypep '(complex integer) '(complex rational))) '(t t)))
(assert (equal (multiple-value-list (subtypep '(complex double-float) '(complex float))) '(t t)))
(assert (equal (multiple-value-list (subtypep '(complex float) '(complex rational))) '(nil t)))
(assert (handler-case (upgraded-complex-part-type) (program-error () t)))
t

(assert (eq (upgraded-complex-part-type '(float (0.0) 1.0)) 'float))
(assert (handler-case (upgraded-complex-part-type '(float foo bar)) (error () t)))
(assert (equal (multiple-value-list (subtypep '(complex (single-float 1.0 0.0)) '(complex single-float))) '(nil nil)))
t

; Leading SPECIAL declarations also scope the result of iteration forms.
(assert (eq (let ((x :good)) (declare (special x)) (let ((x :bad)) (do-symbols (s "CL" x) (declare (special x))))) :good))
(assert (eq (let ((x :good)) (declare (special x)) (let ((x :bad)) (do-external-symbols (s "CL" x) (declare (special x))))) :good))
(assert (eq (let ((x :good)) (declare (special x)) (let ((x :bad)) (dolist (s '(1 2) x) (declare (special x))))) :good))
(assert (eq (let ((x :good)) (declare (special x)) (let ((x :bad)) (dotimes (s 2 x) (declare (special x))))) :good))
(assert (equal (let ((x :outside)) (declare (special x)) (list (dolist (x '(1 2) x) (declare (special x))) x)) '(nil :outside)))
(assert (equal (let ((x :outside)) (declare (special x)) (list (dotimes (x 3 x) (declare (special x))) x)) '(3 :outside)))
t

(defpackage "LISPECT-PACKAGE-DOC-TEST" (:use) (:documentation "initial"))
(assert (equal (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t) "initial"))
(assert (equal (setf (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t) "updated") "updated"))
(assert (equal (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t) "updated"))
(assert (handler-case (setf (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t) 7) (type-error () t)))
(assert (null (setf (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t) nil)))
(assert (null (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t)))
(defclass lispect-doc-probe-class () ())
(defmethod documentation ((x lispect-doc-probe-class) (kind (eql t))) "custom")
(assert (equal (documentation (make-instance 'lispect-doc-probe-class) t) "custom"))
(assert (null (documentation (find-package "LISPECT-PACKAGE-DOC-TEST") t)))
(delete-package "LISPECT-PACKAGE-DOC-TEST")
t

(assert (equal (package-name (defpackage #\H)) "H"))
(delete-package "H")
(assert (equal (package-nicknames (defpackage "LISPECT-NICKNAME-TEST" (:nicknames #\H))) (list "H")))
(delete-package "LISPECT-NICKNAME-TEST")
t

; Exact IEEE binary32/64 minimum constants, including subnormals.
(assert (= (rational least-positive-single-float) (/ 1 (expt 2 149))))
(assert (= (rational least-negative-normalized-single-float) (/ -1 (expt 2 126))))
(assert (= (rational least-positive-double-float) (/ 1 (expt 2 1074))))
(assert (= (rational least-negative-normalized-double-float) (/ -1 (expt 2 1022))))
(assert (= least-positive-short-float least-positive-single-float))
(assert (= least-negative-long-float least-negative-double-float))
t

; Bounded non-tail recursion through nested IF/LET evaluation forms.
(defun lispect-bounded-non-tail (n)
  (if (= n 0) 0 (let ((v (lispect-bounded-non-tail (1- n)))) (+ v 1))))
(assert (= (lispect-bounded-non-tail 60) 60))
t

; Native wrapper and nested non-tail calls share a bounded weighted budget.
(defun lispect-native-depth-wrapper (n) (lispect-bounded-non-tail n))
(compile 'lispect-native-depth-wrapper)
(assert (= (lispect-native-depth-wrapper 60) 60))
(assert (null (ignore-errors (lispect-native-depth-wrapper 1500))))
(assert (= (lispect-native-depth-wrapper 60) 60))
t


; TYPE-OF must describe the actual value and retain user-defined type identity.
(defstruct lispect-type-probe value)
(defclass lispect-type-class () ())
(let ((xs (list nil t :keyword 'ordinary 0 1 -2 4611686018427387904
                1/3 1.0 1d0 #c(1 2) #\A "x" #(1 2) #*01 (cons 1 2)
                (make-hash-table) (make-random-state) (find-package "CL")
                (make-pathname :name "x") (make-lispect-type-probe)
                (make-instance 'lispect-type-class)
                (make-condition 'type-error :datum 1 :expected-type 'string))))
  (assert (every (lambda (x) (typep x (type-of x))) xs)))
(assert (eq (type-of (make-lispect-type-probe)) 'lispect-type-probe))
(assert (eq (type-of (make-instance 'lispect-type-class)) 'lispect-type-class))
(assert (eq (type-of (make-condition 'type-error)) 'type-error))
(assert (eq (handler-case (type-of) (program-error () :arity)) :arity))
(assert (eq (handler-case (type-of nil nil) (program-error () :arity)) :arity))
t

; FIND-CLASS registers a built-in descriptor, not a user-defined condition model.
(let ((class (find-class 'arithmetic-error)))
  (assert (eq (type-of (make-condition 'arithmetic-error)) 'arithmetic-error))
  (assert (eq (type-of (make-condition class)) 'arithmetic-error))
  (assert (typep (make-condition class) 'condition)))
(let ((class (find-class 'package-error)))
  (let ((c (make-condition class :package "MISSING")))
    (assert (eq (type-of c) 'package-error))
    (assert (equal (package-error-package c) "MISSING"))))
t

; Registry/name changes preserve the identity of existing class and instances.
(defclass lispect-class-identity () ())
(let* ((class (find-class 'lispect-class-identity)) (obj (make-instance class)))
  (assert (eq (type-of obj) 'lispect-class-identity))
  (setf (class-name class) nil)
  (assert (eq (type-of obj) class))
  (assert (typep obj class))
  (assert (eq (find-class 'lispect-class-identity) class))
  (setf (find-class 'lispect-class-identity) nil)
  (assert (null (find-class 'lispect-class-identity nil)))
  (assert (eq (type-of (make-instance class)) class))
  (assert (typep (make-instance class) class)))
t

; Adding a specialized user method retains the built-in MAKE-INSTANCE methods
; and dispatches only on the required arguments.
(defclass lispect-instance-a () ((a :initarg :a)))
(defclass lispect-instance-b () ())
(defmethod make-instance ((x lispect-instance-a) &rest initargs &key &allow-other-keys) initargs)
(assert (typep (make-instance 'lispect-instance-b) 'lispect-instance-b))
(assert (typep (make-instance 'lispect-instance-a :a 1) 'lispect-instance-a))
(assert (null (make-instance (make-instance 'lispect-instance-a))))
(assert (equal (make-instance (make-instance 'lispect-instance-a) :a 1 :b 2) '(:a 1 :b 2)))
t

;; MAKE-SEQUENCE accepts built-in list classes and validates keyword pairs.
(dolist (args '((list 3 :bad t) (list 3 :bad t :allow-other-keys nil)
                (list 3 :initial-element) (list 3 0 0)))
  (assert (handler-case (apply #'make-sequence args) (program-error () t))))
(assert (equal (make-sequence 'list 3 :bad t :allow-other-keys t :initial-element 'a) '(a a a)))
(assert (equal (make-sequence (find-class 'list) 3 :initial-element 'a) '(a a a)))
(assert (equal (make-sequence (find-class 'cons) 3 :initial-element 'a) '(a a a)))
(assert (null (make-sequence (find-class 'null) 0)))
(assert (equalp (make-sequence (find-class 'vector) 3 :initial-element 'a) #(a a a)))

;; EQUALP is not EQUAL: compare nested arrays, numbers, and case-folded characters.
(assert (equalp '(#(1 2) "ab") '(#(1.0 2d0) "AB")))
(assert (equalp #*101 #(1 0 1)))
(assert (equalp #2a((1 2)) #2a((1.0 2))))
(assert (not (equalp #2a((1 2)) #(1 2))))
(assert (equalp (make-array 4 :initial-contents '(1 2 3 4) :fill-pointer 2) #(1 2)))
(assert (not (equalp #(1 2) #(1 3))))
(assert (simple-string-p "abc"))
(assert (not (simple-string-p (make-array 4 :element-type 'character :adjustable t))))
(assert (not (simple-string-p 42)))

;; Wrong lengths report the actual datum and the required length type.
(dolist (args '((null 1) ((vector * 4) 3) ((vector * 2) 3)
                ((string 4) 3) ((simple-string 2) 3) (cons 0)
                (list -1) (list a) (list 1.5)))
  (assert (handler-case (apply #'make-sequence args)
            (type-error (e) (and (eql (second args) (type-error-datum e))
                                (not (typep (type-error-datum e) (type-error-expected-type e))))))))
t

;; Invalid result types retain the rejected designator and a callable type predicate.
(dolist (x (list 'integer 'symbol 'array 'simple-array (find-class 'integer)))
  (assert (handler-case (make-sequence x 0)
            (type-error (e) (and (not (typep (type-error-datum e) (type-error-expected-type e)))
                                (typep 'vector (type-error-expected-type e)))))))
(assert (equalp (make-sequence '(array t (3)) 3 :initial-element 'a) #(a a a)))
t

(defstruct lispect-equalp-probe x y)
(defstruct lispect-equalp-other x y)
(assert (equalp (make-lispect-equalp-probe :x #(1 2) :y "a")
                (make-lispect-equalp-probe :x #(1.0 2) :y "A")))
(assert (not (equalp (make-lispect-equalp-probe :x 1 :y 2)
                     (make-lispect-equalp-other :x 1 :y 2))))
(assert (not (equalp (make-lispect-equalp-probe :x 1 :y 2)
                     (make-lispect-equalp-probe :x 1 :y 3))))
t

;; Hash key equality follows the specified test, not printed representation.
(dolist (test '(eq eql equal equalp))
  (let ((h (make-hash-table :test test))
        (a (copy-seq "abc")) (b (copy-seq "abc")))
    (setf (gethash a h) 1 (gethash b h) 2)
    (assert (eq (hash-table-test h) test))
    (assert (= (hash-table-count h) (if (member test '(eq eql)) 2 1)))
    (assert (= (gethash a h) (if (member test '(eq eql)) 1 2)))
    (assert (= (gethash b h) 2))))
(let ((h (make-hash-table :test #'eq)) (k (list 1)))
  (setf (gethash k h) 7 (car k) 2)
  (assert (= (gethash k h) 7))
  (assert (not (nth-value 1 (gethash (list 2) h))))
  (assert (remhash k h))
  (assert (not (remhash k h))))
(let ((a (make-hash-table :test #'equalp)) (b (make-hash-table :test 'equalp)))
  (assert (equalp a b))
  (assert (not (equalp a (make-hash-table :test 'equal))))
  (setf (gethash "ABC" a) '(1 #\a) (gethash "abc" b) '(1.0 #\A))
  (assert (equalp a b))
  (setf (gethash 1 a) nil)
  (assert (equal (multiple-value-list (gethash 1.0 a :missing)) '(nil t)))
  (assert (not (equalp a b)))
  (assert (remhash 1.0 a))
  (assert (equalp a b)))
t

;; Public hash operations enforce their argument counts and retain type-error slots.
(dolist (form '((gethash) (gethash 'a) (gethash 'a (make-hash-table) nil nil)
                (remhash) (remhash 'a) (remhash 'a (make-hash-table) nil)
                (clrhash) (clrhash (make-hash-table) nil) (hash-table-count)
                (hash-table-test) (hash-table-test (make-hash-table) nil)
                (make-hash-table :bad t) (make-hash-table :test)))
  (assert (handler-case (eval form) (program-error () t))))
(dolist (form '((gethash 'a 7) (remhash 'a 7) (clrhash 7) (hash-table-test 7)))
  (assert (handler-case (eval form)
            (type-error (e) (and (eql (type-error-datum e) 7)
                                (eq (type-error-expected-type e) 'hash-table))))))
t

;; ROTATEF and SHIFTF first capture every operand, then read and store.
(let ((x 1) (v (vector 2)))
  (assert (null (rotatef x (aref v (progn (setf x 3) 0)))))
  (assert (equalp (list x v) '(2 #(3)))))
(let ((v (vector 'a 'b 'c 'd)) (i 0))
  (rotatef (aref v (incf i)) (aref v (incf i)) (aref v (incf i)))
  (assert (= i 3)) (assert (equalp v #(a c d b))))
(let ((x 'a) (y 'b))
  (assert (eq (shiftf x y (progn (setf x :new) 'c)) 'a))
  (assert (equal (list x y) '(b c))))
(let ((x 85) (y 15) (z 0))
  (rotatef (ldb (byte 4 2) x) (ldb (byte 4 1) y) z)
  (assert (equal (list x y z) '(93 1 5))))
(let ((x (list 'a 'b 'c 'd 'e)) (y (list 'f 'g 'h 'i 'j)) (z '(10 11 12)))
  (rotatef (subseq x 1 4) (subseq y 2 5) z)
  (assert (equal (list x y z) '((a h i j e) (f g 10 11 12) (b c d)))))
(let ((a 1) (b 2) (c 3) (d 4))
  (rotatef (values a b) (values c d))
  (assert (equal (list a b c d) '(3 4 1 2))))
(let ((a 1) (b 2))
  (assert (equal (multiple-value-list (shiftf (values a b) (floor 10 3))) '(1 2)))
  (assert (equal (list a b) '(3 1))))
(assert (null (rotatef)))
(assert (handler-case (eval '(shiftf x)) (program-error () t)))
(let ((v (make-array 4 :initial-contents '(1 2 3 4) :fill-pointer 3)))
  (setf (subseq v 1 3) '(8 9))
  (assert (equalp v #(1 8 9)))
  (assert (= (aref v 3) 4)))
t

;; RATIONALIZE chooses a simple rational in the float rounding interval.
(assert (equal (mapcar #'rationalize '(1/3 5 0.0 -0.0d0 0.5 0.1 0.1d0 -0.1d0 1.2345 1.2345d0))
               '(1/3 5 0 0 1/2 1/10 1/10 -1/10 2469/2000 2469/2000)))
(assert (equal (mapcar #'float-digits '(0.0 1.0 0.0d0 1.0d0)) '(24 24 53 53)))
(assert (equal (mapcar #'float-precision
                 (list 0.0 0.0d0 1.0 1.0d0 least-positive-single-float least-positive-double-float
                       (* 3 least-positive-single-float) (* 3 least-positive-double-float)
                       least-positive-normalized-single-float least-positive-normalized-double-float))
               '(0 0 24 53 1 1 2 2 24 53)))
(dolist (x (list least-positive-single-float least-positive-double-float
                 most-positive-single-float most-positive-double-float
                 3.141592653589793d0 0.33333334))
  (assert (= (float (rationalize x) x) x)))
(assert (handler-case (rationalize 'a)
          (type-error (e) (and (eq (type-error-datum e) 'a)
                               (eq (type-error-expected-type e) 'real)))))
(assert (handler-case (float-precision 1)
          (type-error (e) (and (eql (type-error-datum e) 1)
                               (eq (type-error-expected-type e) 'float)))))
t

;; PSETF captures generalized places and values before storing; lexical bindings shadow symbol macros.
(assert (equalp (let ((x 0)) (list (symbol-macrolet ((x y)) (let ((y 1)) (psetf x 2) y)) x)) '(2 0)))
(assert (equalp (let ((w (list nil))) (list (symbol-macrolet ((x (car w))) (psetf x 2)) w)) '(NIL (2))))
(assert (equalp (symbol-macrolet ((x (aref a (incf i))) (y (aref a (incf i)))) (let ((a (copy-seq #(0 1 2 3 4 5 6 7 8 9))) (i 0)) (psetf x (aref a (incf i)) y (aref a (incf i))) (list a i))) '(#(0 2 2 4 4 5 6 7 8 9) 4)))
(assert (equalp (let ((x (copy-seq "abc")) (y (copy-seq "def"))) (psetf (schar x 1) #\X (schar y 2) #\Y) (list x y)) '("aXc" "deY")))
(assert (equalp (let ((x 433) (y 332)) (psetf (ldb (byte 5 1) x) 22 (ldb (byte 3 6) y) 2) (list x y)) '(429 140)))
(assert (equalp (let ((x 51925) (y 13638)) (psetf (mask-field (byte 3 1) x) 21869 (mask-field (byte 4 2) y) 15541) (list x y)) '(51933 13686)))
(assert (equalp (let ((a (list 'a 'b 'c 'd 'e)) (b (list 'f 'g 'h 'i 'j))) (psetf (subseq a 1 3) '(1 2) (subseq b 2 5) '(3 4 5)) (list a b)) '((A 1 2 D E) (F G 3 4 5))))
(assert (equalp (let ((a 1) (b 2) (c 3) (d 4)) (list (psetf (values a b) (values c d) (values c d) (values a b)) a b c d)) '(NIL 3 4 1 2)))
(assert (equalp (let ((a 1) (b 2)) (list (symbol-macrolet ((a b)) (list a (let ((a 3)) a))) a b)) '((2 3) 1 2)))
(assert (equalp (let ((a 1) (b 2)) (list (multiple-value-list (setf (values a b) (values 3 4))) a b)) '((3 4) 3 4)))
(assert (equalp (let ((i 0) (a (vector 1 2 3))) (psetf (aref a (incf i)) (progn (incf i) 7)) (list a i)) '(#(1 7 3) 2)))
(assert (equalp (let ((a 1) (b 2)) (catch 'end (psetf a 3 b (throw 'end nil))) (list a b)) '(1 2)))
t

;; PROGV binds dynamic symbol cells, restores on nonlocal exit, and retains lexical scope.
(assert (equalp (progv nil nil t) 'T))
(assert (equalp (let ((x 0)) (list (progv '(x) '(1) (symbol-value 'x)) x)) '(1 0)))
(assert (equalp (let ((x 0)) (declare (special x)) (list (progv '(x y) '(1) (list x (boundp 'y))) x)) '((1 NIL) 0)))
(assert (equalp (let ((x 0)) (declare (special x)) (list (progv '(x) nil (list (boundp 'x) (setq x 1))) x)) '((NIL 1) 0)))
(assert (equalp (let ((x 0)) (declare (special x)) (catch 'escape (progv '(x) '(1) (throw 'escape 2))) x) '0))
(assert (equalp (multiple-value-list (progv '(x y) '(1 2 3) (locally (declare (special x y)) (values x y)))) '(1 2)))
(assert (equalp (handler-case (progv '(1) '(2) t) (type-error () :type-error)) ':TYPE-ERROR))
(assert (equalp (let ((x 0) (y 0) (c 0)) (progv (progn (setf x (incf c)) nil) (progn (setf y (incf c)) nil) (list x y c))) '(1 2 2)))
t

;; Exhaustive case conditions carry both datum and accepted type; T and OTHERWISE are keys.
(defun lispect-check-case (x)
 (handler-case (ecase x (a 1) ((b c) 2) (t 3) (otherwise 4) (nil 5))
   (type-error (e) (list (eq x (type-error-datum e)) (typep x (type-error-expected-type e)) (typep 'b (type-error-expected-type e)) (typep nil (type-error-expected-type e))))))
(assert (equalp (mapcar #'lispect-check-case '(a b t otherwise nil 9)) '(1 2 3 4 (T NIL T NIL) (T NIL T NIL))))
(assert (equalp (handler-case (ecase 9) (type-error (e) (list (type-error-datum e) (typep 9 (type-error-expected-type e))))) '(9 NIL)))
(assert (equalp (handler-case (etypecase 1 (symbol :s) (string :str)) (type-error (e) (list (type-error-datum e) (typep 'a (type-error-expected-type e)) (typep "a" (type-error-expected-type e)) (typep 1 (type-error-expected-type e))))) '(1 T T NIL)))
(assert (equalp (multiple-value-list (ecase 1 (1 (values)))) 'NIL))
(assert (equalp (case nil (nil 'bad) ((nil) 'ok) (otherwise 'bad)) 'OK))
(assert (equalp (mapcar (lambda (f) (handler-case (funcall (macro-function f)) (program-error () :program-error))) '(case ecase typecase etypecase)) '(:PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR :PROGRAM-ERROR)))
t

;; CCASE and CTYPECASE have actual STORE-VALUE restarts and evaluate place operands once.
(assert (equalp (let ((x 'b)) (ccase x (a 1) (b 2))) '2))
(assert (equalp (let ((x 0)) (list (handler-bind ((type-error (lambda (c) (store-value 7 c)))) (ccase x (7 :good))) x)) '(:GOOD 7)))
(assert (equalp (let ((a (vector 'x 'b)) (i -1)) (list (handler-bind ((type-error (lambda (c) (invoke-restart (find-restart 'store-value c) 'a)))) (ccase (aref a (incf i)) (a :good))) a i)) '(:GOOD #(A B) 0)))
(assert (equalp (let ((x nil)) (list (handler-bind ((type-error (lambda (c) (store-value 42 c)))) (ctypecase x (integer (values x :ok)))) x)) '(42 42)))
(assert (equalp (let ((x 0)) (handler-case (ccase x (1 2)) (type-error (c) (list (type-error-datum c) (typep 1 (type-error-expected-type c)) (typep 0 (type-error-expected-type c)))))) '(0 T NIL)))
(assert (equalp (store-value :unused) 'NIL))
t

;; Sequence quantifiers validate the predicate even when sequences are empty.
(dolist (op '(every some notany notevery))
  (dolist (seq '(nil (a b c)))
    (assert (equalp
      (handler-case (funcall op 1 seq)
        (type-error (c)
          (list (type-error-datum c)
                (typep #'identity (type-error-expected-type c))
                (typep 'identity (type-error-expected-type c))
                (typep 1 (type-error-expected-type c)))))
      '(1 T T NIL)))))
(assert (equalp (list (every #'numberp '(1 2)) (some #'identity '(nil 3))
                     (notany #'numberp '(a b)) (notevery #'numberp '(1 b))) '(T 3 T T)))
t

;; Hash-table iteration is a lexical macro over live entries, not a list of stale values.
(assert (equalp (with-hash-table-iterator (iter-next (make-hash-table)) (multiple-value-list (iter-next))) '(NIL)))
(assert (equalp (let ((h (make-hash-table)) (n 0)) (setf (gethash 'a h) 1) (with-hash-table-iterator (iter-next (progn (incf n) h)) (list (multiple-value-list (iter-next)) (multiple-value-list (iter-next)) n))) '((T A 1) (NIL) 1)))
(assert (equalp (let ((h (make-hash-table))) (dotimes (i 100) (setf (gethash i h) (+ i 100))) (let ((n 0) (sum 0)) (with-hash-table-iterator (iter-next h) (block done (dotimes (i 101) (multiple-value-bind (ok k v) (iter-next) (unless ok (return-from done nil)) (incf n) (incf sum v) (remhash k h))))) (list n sum (hash-table-count h)))) '(100 14950 0)))
(assert (equalp (let ((h (make-hash-table))) (setf (gethash 'a h) nil) (with-hash-table-iterator (iter-next h) (macrolet ((expand-next (&environment e) (not (equal '(iter-next) (macroexpand '(iter-next) e))))) (list (expand-next) (multiple-value-list (iter-next)))))) '(T (T A NIL))))
(assert (equalp (handler-case (with-hash-table-iterator (iter-next 1) (iter-next)) (type-error (c) (list (type-error-datum c) (typep (make-hash-table) (type-error-expected-type c))))) '(1 T)))
t

;; Hash capacity queries describe the insertion policy; storage is allocated lazily.
(assert (equalp (let ((h (make-hash-table :size 100 :rehash-size 11 :rehash-threshold 0.8))) (list (>= (hash-table-size h) 100) (typep (hash-table-rehash-size h) '(or (integer 1 *) (float (1.0) *))) (typep (hash-table-rehash-threshold h) '(real 0 1)))) '(T T T)))
(assert (equalp (let ((h (make-hash-table :size 2 :rehash-size 3))) (dotimes (i 200) (setf (gethash i h) (+ i 1))) (list (>= (hash-table-size h) 200) (= (hash-table-count h) 200) (= (gethash 199 h) 200) (progn (clrhash h) (= (hash-table-count h) 0)))) '(T T T T)))
(assert (equalp (handler-case (hash-table-size 1) (type-error (c) (list (type-error-datum c) (type-error-expected-type c)))) '(1 HASH-TABLE)))
(assert (and (typep 1/2 '(real 0 1)) (not (typep 1 '(real 0 (1)))) (not (typep -1 '(real 0 *)))))
t

;; PARSE-INTEGER uses the active string view and returns character positions.
(assert (equal (multiple-value-list (parse-integer (make-array 10 :initial-contents "1234567890" :fill-pointer 3 :element-type 'character))) '(123 3)))
(assert (equal (multiple-value-list (parse-integer (make-array 3 :displaced-to (copy-seq "a123b") :displaced-index-offset 1 :element-type 'character))) '(123 3)))
(assert (equal (multiple-value-list (parse-integer "猫123犬" :start 1 :end 4)) '(123 4)))
(assert (equal (multiple-value-list (parse-integer "猫FF犬" :start 1 :radix 16 :junk-allowed t)) '(255 3)))
(assert (equal (multiple-value-list (parse-integer "  -x" :junk-allowed t)) '(NIL 3)))
(assert (equal (multiple-value-list (parse-integer "  " :junk-allowed t)) '(NIL 2)))
(assert (handler-case (progn (parse-integer "123" :bogus 1) nil) (program-error () t)))
(assert (handler-case (progn (parse-integer) nil) (program-error () t)))
(assert (handler-case (progn (parse-integer (concatenate 'string (string (code-char 0)) "1")) nil) (parse-error () t)))
t

;; LOOP arithmetic clauses evaluate their forms in source order and support exact numeric steps.
(assert (equal (loop for x downfrom 5 to 0 collect x) '(5 4 3 2 1 0)))
(assert (= (loop for x from 1.0 to 5.0 count x) 5))
(assert (equal (loop for x to 10 by 2 from 1 collect x) '(1 3 5 7 9)))
(assert (equal (loop for x by 2 to 10 collect x) '(0 2 4 6 8 10)))
(assert (equal (loop for x from 0 to 5 by 1/2 collect x) '(0 1/2 1 3/2 2 5/2 3 7/2 4 9/2 5)))
(assert (equal (loop for x above 6 from 14 by 2 collect x) '(14 12 10 8)))
(assert (equal (let ((n 0)) (loop for x to (+ n 5) from (incf n) collect x)) '(1 2 3 4 5)))
(assert (equal (let ((n 0)) (loop for x from (incf n) by (incf n) to (+ n 9) collect x)) '(1 3 5 7 9 11)))
(assert (equal (loop for i from 1 to 5 for c from #c(0 1) collect c) '(#c(0 1) #c(1 1) #c(2 1) #c(3 1) #c(4 1))))
t

;; SUBLIS uses an explicit traversal stack for long input, preserving matching
;; order, replacement NIL, dotted tails and the identity of untouched branches.
(assert (equal (sublis '((a . 1) (b . nil)) '(a (b . a) c)) '(1 (nil . 1) c)))
(assert (equal (sublis '((a . 1) (a . 2) nil) '(a b a)) '(1 b 1)))
(assert (equal (sublis '((2 . x)) '(1 2 3 4) :key (lambda (v) (if (numberp v) (mod v 3) v))) '(1 x 3 4)))
(assert (let ((x (list 'b 'c))) (eq x (sublis '((a . 1)) x))))
(assert (let ((x (sublis '((a . 1)) (make-list 4000 :initial-element 'a)))) (and (= (length x) 4000) (every (lambda (v) (= v 1)) x))))
t

;; Ignored arithmetic LOOP drivers keep independent counters without binding NIL.
(assert (equal (loop for nil from 10 below 15 collect 'a) '(a a a a a)))
(assert (equal (loop for nil from 5 downto 0 collect 'a) '(a a a a a a)))
(assert (equal (loop for nil from 1 to 4 for nil from 1 to 10 collect 'b) '(b b b b)))
(assert (equal (loop for i from 1 to 5 for nil from 0 to 2 collect i) '(1 2 3)))
(assert (equal (loop for i from 1 to 5 do (incf i) collect i) '(2 4 6)))
(assert (handler-case (progn (sublis '((a . 1) . bad) '(a b c)) nil) (type-error () t)))
t

;; SXHASH preserves similarity across array representations, numeric values,
;; cyclic lists and changes in a symbol's home package. No fixed SBCL hash value
;; is required; the equality/validity assertions check portable behavior.
(assert (typep (sxhash "abc") '(and unsigned-byte fixnum)))
(assert (= (sxhash "abc") (sxhash (make-array 5 :element-type 'character :fill-pointer 3 :initial-contents "abcde"))))
(assert (= (sxhash #*010) (sxhash (make-array 5 :element-type 'bit :fill-pointer 3 :initial-contents #*01011))))
(assert (= (sxhash "abc") (sxhash (make-array 3 :element-type 'character :displaced-to "xabcx" :displaced-index-offset 1))))
(assert (let ((a (list 'a)) (b (list 'a))) (setf (cdr a) a (cdr b) b) (= (sxhash a) (sxhash b))))
(assert (let* ((p (make-package "HASH-REGRESSION" :use nil)) (sym (intern "N" p)) (h (sxhash sym))) (unintern sym p) (and (= h (sxhash sym) (sxhash (make-symbol "N"))) (delete-package p))))
(assert (let* ((a (make-array 2)) (h (sxhash a))) (setf (aref a 1) 100) (= h (sxhash a))))
(assert (= (sxhash (expt 2 80)) (sxhash (+ (expt 2 79) (expt 2 79)))))
;; The pinned SBCL float hash includes the sign bit of a double zero.
(assert (/= (sxhash 0.0d0) (sxhash -0.0d0)))
(assert (/= (sxhash "abc") (sxhash "abd")))
(assert (handler-case (progn (sxhash) nil) (program-error () t)))
t

;; PROCLAIM/DECLAIM create global special declarations without making
;; a local DECLARE(SPECIAL ...) escape its lexical scope.
(assert (eq (let ((sym (gensym))) (proclaim `(special ,sym)) (eval `(flet ((%f () ,sym)) (let ((,sym :good)) (%f))))) :good))
(assert (eq (let ((sym (gensym))) (eval `(declaim (optimize) (special ,sym))) (eval `(flet ((%f () ,sym)) (let ((,sym :good)) (%f))))) :good))
(assert (handler-case (progn (proclaim) nil) (program-error () t)))
(assert (handler-case (progn (proclaim '(optimize) nil) nil) (program-error () t)))
(assert (handler-case (progn (proclaim '(type integer . foo)) nil) (error () t)))
(assert (handler-case (progn (proclaim '(special foo . bad)) nil) (error () t)))
(assert (null (let ((sym (gensym))) (eval `(let ((,sym 1)) (declare (special ,sym)) ,sym)) (eval `(flet ((%f () (boundp ',sym))) (let ((,sym :lexical)) (%f)))))))
(assert (eq (let ((sym (gensym))) (proclaim `(special ,sym)) (eval `(let ((,sym :outer)) (let ((,sym :inner)) ,sym) ,sym))) :outer))
t

;; MULTIPLE-VALUE-SETQ captures symbol-macro places before evaluating
;; values, writes left to right, pads omitted values, and returns one value.
(assert (= 1 (let (x) (symbol-macrolet ((y x)) (multiple-value-setq (y) (values 1 2)) x))))
(assert (equal '((6) (10) 6)
  (let ((x (list nil)) (z (list nil)) (i 0))
    (symbol-macrolet ((y (car (progn (incf i 3) x))) (w (car (progn (incf i i) z))))
      (multiple-value-setq (y w) (values i 10))) (list x z i))))
(assert (equal '((4) 4 nil) (let ((x nil) (y 9)) (list (multiple-value-list (multiple-value-setq (x y) (values 4))) x y))))
(assert (equal '((3) 1) (let ((i 0)) (list (multiple-value-list (multiple-value-setq () (progn (incf i) (values 3 4)))) i))))
(assert (= 2 (let ((x 0)) (multiple-value-setq (x x) (values 1 2)) x)))
t

;; A MACROEXPAND environment is explicit. Symbol macros respect lexical
;; shadowing, expand repeatedly or just once, and give the second value.
(assert (equal '((5 t) (b t))
  (symbol-macrolet ((a b) (b 5))
    (macrolet ((%m (&environment e)
                (list 'quote (list (multiple-value-list (macroexpand 'a e)) (multiple-value-list (macroexpand-1 'a e))))))
      (%m)))))
(assert (equal '(a nil)
  (symbol-macrolet ((a 9)) (let ((a 7))
    (macrolet ((%m (&environment e) (list 'quote (multiple-value-list (macroexpand 'a e))))) (%m))))))
(assert (equal '(((%m) nil) ((%m) nil))
  (macrolet ((%m () 42)) (list (multiple-value-list (macroexpand '(%m))) (multiple-value-list (macroexpand '(%m) nil))))))
(assert (equal '(5 t)
  (symbol-macrolet ((a b) (b 5))
    (macrolet ((%m (&environment e) (list 'quote (multiple-value-list (macroexpand 'a e))))) (%m)))))
t

;; SYMBOL-MACROLET validates SPECIAL and constant conflicts and honors
;; independent local SPECIAL declarations without converting lexical bindings.
(assert (eq :good (let ((x :good)) (declare (special x)) (let ((x :bad)) (symbol-macrolet nil (declare (special x)) x)))))
(assert (handler-case (eval '(symbol-macrolet ((x 10)) (declare (special x)) 20)) (program-error () t)))
(defconstant +native-symbol-macro-constant+ 9)
(assert (handler-case (eval '(symbol-macrolet ((+native-symbol-macro-constant+ 10)) +native-symbol-macro-constant+)) (program-error () t)))
(defvar *native-symbol-macro-special* 8)
(assert (handler-case (eval '(symbol-macrolet ((*native-symbol-macro-special* 10)) *native-symbol-macro-special*)) (program-error () t)))
(assert (= 3 (let ((x 2)) (declare (special x)) (symbol-macrolet ((x 3)) x))))
(assert (= 4 (let ((x 2)) (symbol-macrolet ((y x)) (setq y 4) x))))
t

;; The implicit named block encloses only the function body, not the
;; optional/key/auxiliary initialization forms. Restore dynamic cells
;; even when such an initializer exits to the caller.
(assert (eq :good (block %f (flet ((%f (&optional (x (return-from %f :good))) nil)) (%f) :bad))))
(assert (eq :good (block %f (flet ((%f (&key (x (return-from %f :good))) nil)) (%f) :bad))))
(assert (= 10 (block %f (labels ((%f (&aux (x (return-from %f 10))) 20)) (%f) :bad))))
(assert (equal '(:inner :outer) (block %f (flet ((%f () (return-from %f :inner))) (list (%f) :outer)))))
(assert (equal '(:inner :outer)
  (let ((x :outer)) (declare (special x))
    (list (block %f (flet ((%f (&optional (x :inner) (n (return-from %f x))) (declare (special x)) nil)) (%f) :bad)) x))))
t

;; Keyword parameter binding validates the entire keyword tail, honors
;; explicit symbol names and the leftmost :ALLOW-OTHER-KEYS argument.
(assert (handler-case (flet ((%f (&key a (b 0 bp)) (list a b bp))) (%f :c 4)) (program-error () t)))
(assert (handler-case (flet ((%f (&key a) a)) (%f :a)) (program-error () t)))
(assert (handler-case (flet ((%f (&key a) a)) (%f '(foo) 1)) (program-error () t)))
(assert (equal '(nil 10) (flet ((%f (&key ((foo bar) nil)) bar)) (list (%f) (%f 'foo 10)))))
(assert (handler-case (flet ((%f (&key) :bad)) (%f nil nil)) (program-error () t)))
(assert (= 3 (flet ((%f (&key a &allow-other-keys) a)) (%f :unknown 1 :a 3))))
(assert (= 3 (flet ((%f (&key a) a)) (%f :unknown 1 :allow-other-keys t :a 3 :a 4))))
(assert (handler-case (flet ((%f (&key a) a)) (%f :unknown 1 :allow-other-keys nil :allow-other-keys t)) (program-error () t)))
(assert (equal '((:a 3) 5) (flet ((%f (&optional (x 1) &rest r &key a &aux (z (+ x a))) (list r z))) (%f 2 :a 3))))
(assert (= 5 (macrolet ((%m (&key a) (list 'quote a))) (%m :a 5))))
t

;; A compound (SETF symbol) function name has a distinct lexical binding
;; and is usable both as a place writer and as a FUNCTION designator.
(assert (equal '(a 2) (flet (((setf %f) (x y) (setf (car y) x))) (let ((z (list 1 2))) (setf (%f z) 'a) z))))
(assert (equal '(a 2) (labels (((setf %f) (x y) (setf (car y) x))) (let ((z (list 1 2))) (setf (%f z) 'a) z))))
(assert (= 5 (flet (((setf %f) (x y) (declare (ignore y)) (+ x 1))) (funcall #'(setf %f) 4 nil))))
(assert (equal '(2 3) (flet (((setf %f) (x y) (declare (ignore y)) (1+ x)) ((setf %g) (x y) (declare (ignore y)) (+ x 2))) (list (setf (%f nil) 1) (setf (%g nil) 1)))))
(defun (setf %native-global-setter) (x y) (setf (car y) x))
(assert (equal '(9 2) (let ((z (list 1 2))) (setf (%native-global-setter z) 9) z)))
(assert (equal '((2 1) 2) (flet (((setf %f) (x y) (list x y))) (let ((i 0)) (list (setf (%f (incf i)) (incf i)) i)))))
t

;; Function namespace allows NIL/T names, and lexical function bindings
;; shadow outer macro bindings in expansion as well as direct calls.
(assert (eq 'a (flet ((nil () 'a)) (nil))))
(assert (eq 'b (flet ((t () 'b)) (t))))
(assert (eq :b (labels ((nil (x) (if (zerop x) :a (t (1- x)))) (t (x) (if (zerop x) :b (nil (1- x))))) (nil 5))))
(defmacro %native-scope-test () :bad)
(assert (eq :good (flet ((%native-scope-test () :good)) (%native-scope-test))))
(assert (eq :inner (flet ((%native-scope-test () :good)) (macrolet ((%native-scope-test () :inner)) (%native-scope-test)))))
(assert (eq :inner (macrolet ((%native-scope-test () :outer)) (flet ((%native-scope-test () :inner)) (%native-scope-test)))))
(assert (equal '((%native-scope-test) nil) (flet ((%native-scope-test () :good))
  (macrolet ((%m (&environment e) (list 'quote (multiple-value-list (macroexpand '(%native-scope-test) e))))) (%m)))))
(assert (eq :returned (flet ((nil () (return-from nil :returned) :bad)) (nil))))
t

;; Destructuring binds patterns from optional/key/rest/body arguments,
;; and &ENVIRONMENT is visible before initialization regardless of order.
(assert (equal '((a 2 3 nil) (a b c t)) (macrolet ((%m (x &optional ((y z) '(2 3) p)) `'(,x ,y ,z ,p))) (list (%m a) (%m a (b c))))))
(assert (equal '(1 2 3) (macrolet ((%m (&rest (x y z)) `'(,x ,y ,z))) (%m 1 2 3))))
(assert (equal '(1 2 3) (macrolet ((%m (&body (x y z)) `'(,x ,y ,z))) (%m 1 2 3))))
(assert (equal '((t 2 1) (t 2 1) (nil 4 3)) (macrolet ((%m (&key ((:a (b c)) '(3 4) p)) `'(,p ,c ,b))) (list (%m :a (1 2)) (%m :a (1 2) :a (10 11)) (%m)))))
(assert (equal '((%m 1 2) 1 2) (macrolet ((%m (&whole whole c d) `'(,whole ,c ,d))) (%m 1 2))))
(assert (= 1 (macrolet ((foo () 1)) (macrolet ((%f (&optional (x (macroexpand '(foo) env)) &environment env) x)) (%f)))))
(assert (eq :good (let ((x :good)) (declare (special x)) (let ((x :bad)) (macrolet nil (declare (special x)) x)))))
t

;; MAKE-STRING accepts a length and its own keywords, not array shapes.
(assert (handler-case (progn (make-string) nil) (program-error () t)))
(assert (handler-case (progn (make-string 10 :bad t) nil) (program-error () t)))
(assert (handler-case (progn (make-string 10 :bad t :allow-other-keys nil) nil) (program-error () t)))
(assert (handler-case (progn (make-string 10 :initial-element) nil) (program-error () t)))
(assert (handler-case (progn (make-string 10 1 1) nil) (program-error () t)))
(assert (handler-case (progn (make-string 10 :element-type) nil) (program-error () t)))
(assert (equal "aaaaa" (make-string 5 :allow-other-keys t :bad t :initial-element #\a)))
(assert (equal "bbb" (make-string 3 :initial-element #\b :initial-element #\c)))
(assert (equal "aa" (make-string 2 :initial-element #\a :element-type 'standard-char)))
(assert (equal "" (make-string 0 :element-type nil)))
(assert (handler-case (progn (make-string '(2 3)) nil) (type-error () t)))
(assert (equal "aaa" (make-string 3 :initial-element #\a :fill-pointer 1 :allow-other-keys t)))
t

;; Case transformation respects the string designator, subrange, shared
;; storage and character boundaries; destructive calls preserve identity.
(assert (equal "A" (string-upcase #\a)))
(assert (equal "abc" (string-downcase '|AbC|)))
(assert (equal "aBCDe" (string-upcase "aBcde" :start 2 :end 4)))
(assert (equal "ABcde" (string-downcase "ABCDe" :start 2 :end 4)))
(assert (equal "hi-There 2ab" (string-capitalize "hi-THERE 2AB" :start 3)))
(assert (equal "ÉAb" (string-upcase "éAb" :start 0 :end 1)))
(assert (equal '(t "ABcD") (let* ((s (copy-seq "abcD")) (r (nstring-upcase s :end 2))) (list (eq s r) s))))
(assert (equal '(t "abcDef") (let* ((s (make-array 6 :element-type 'character :initial-contents "aBCDef" :fill-pointer 3)) (r (nstring-downcase s))) (setf (fill-pointer s) 6) (list (eq s r) (copy-seq s)))))
(assert (equal "zzAbcdzz" (let* ((s (copy-seq "zzabCDzz")) (v (make-array 4 :element-type 'character :displaced-to s :displaced-index-offset 2))) (nstring-capitalize v) s)))
(assert (handler-case (progn (string-upcase "abc" :bad t) nil) (program-error () t)))
(assert (handler-case (progn (nstring-upcase 'foo) nil) (type-error () t)))
(assert (equal "" (string-upcase (make-array 0 :element-type nil))))
t

;; Separate FOR clauses expose prior initial arithmetic bindings,
;; whereas FOR ... AND evaluates initial forms in the outer scope.
(assert (equal '((5 2)) (loop for i from 5 to 100 by 17 for j from 2 to i by 19 collect (list i j))))
(assert (equal '((2 1) (3 2) (4 3)) (let ((outer 9)) (loop for outer from 2 to 4 and j from 1 to outer collect (list outer j)))))
(assert (equal '((3 3) (4 9)) (loop for i from 3 to 4 for j in (list i 9) collect (list i j))))
(assert (equal '((3 nil) (4 9)) (loop for x in '(3 4) for y in (list x 9) collect (list x y))))
(assert (equal '((3 nil) (4 9)) (loop for x = 3 then (1+ x) for y in (list x 9) collect (list x y))))
(assert (equal '(:bound :start) (let (log) (loop for i from 1 below 0 for j from (progn (push :start log) 0) to (progn (push :bound log) 5) do (push :body log)) log)))
(assert (null (let (log) (loop for i from 1 below 0 for j = (progn (push :compute log) 4) do (push :body log)) log)))
(assert (equal '(3 4 5 6 7 8 9 10 11) (let ((i 11)) (loop for i from 3 to i collect i))))
(assert (null (loop for i from 5 to 10000 by 17 for j from 2 to i by 19 for r = (/ i j) unless (and (not (= r (1+ r))) (not (= r 0)) (not (= r (- r))) (= r r)) collect r)))
t

;; LOOP IN must reject a dotted tail when it reaches it, whereas ON
;; returns the final cons tail; an initial atom is invalid for either.
(assert (handler-case (progn (loop for x in '(a . b) collect x) nil) (type-error () t)))
(assert (equal '((a . b)) (loop for x on '(a . b) collect x)))
(assert (handler-case (progn (loop for x in 3 collect x) nil) (type-error () t)))
(assert (handler-case (progn (loop for x on 3 collect x) nil) (type-error () t)))
(assert (equal '(a c) (loop for x in '(a b c) by #'cddr collect x)))
(assert (equal '((a b c) (c)) (loop for x on '(a b c) by #'cddr collect x)))
t

;; Every definition and closure, including recursively bound local
;; functions, must have native code before its first invocation.
(defun native-choice (offset)
  (labels ((even-call (n) (if (zerop n) offset (odd-call (1- n))))
           (odd-call (n) (if (zerop n) (- offset) (even-call (1- n)))))
    (list #'even-call #'odd-call)))
(assert (compiled-function-p #'native-choice))
(let* ((a (native-choice 7)) (b (native-choice 5)))
  (assert (every #'compiled-function-p a))
  (lispect:gc :full)
  (assert (= 7 (funcall (car a) 12)))
  (assert (= -5 (funcall (car b) 11))))
(assert (compiled-function-p (eval '(lambda (x) (1+ x)))))
(let* ((log nil)
       (fn (compile nil
             (lambda (k)
               (catch k
                 (unwind-protect
                     (throw k (multiple-value-call #'values (values 1 2) (values) (values 3)))
                   (push :cleanup log)))))))
  (assert (equal '(:arm64 0) (lispect:code-info fn)))
  (assert (equal '(1 2 3) (multiple-value-list (funcall fn :end))))
  (assert (equal '(:cleanup) log)))
(assert (eq :replacement (catch 'exit (unwind-protect (throw 'exit :discard) (throw 'exit :replacement)))))
(assert (= 30 (let ((n 0)) (dotimes (i 10 n) (when (oddp i) (go skip)) (incf n (+ i 2)) skip))))
(assert (equal '(1 2) (multiple-value-list (multiple-value-prog1 (values 1 2) (lispect:gc :minor)))))
(assert (= 6 (multiple-value-bind (a b c) (values 1 2 3) (+ a b c))))
(assert (handler-case (progn (compile nil '(lambda () (if t))) nil) (program-error () t)))
(assert (handler-case (progn (compile nil '(lambda () (catch))) nil) (program-error () t)))
(assert (null (eval '(eval-when (:load-toplevel) 5))))
(assert (= 5 (eval '(eval-when (:execute) 5))))
;; A deep expression should span regions without overflowing the source
;; reader, and a large call should preserve left-to-right evaluation.
(let ((form 0))
  (dotimes (i 100) (setq form (list '+ i form)))
  (assert (= 4950 (eval form))))
(let* ((vars (loop repeat 1023 collect (gensym)))
       (def (list 'lambda vars (cons '+ vars)))
       (fn (compile nil def)))
  (assert (= 1023 (apply fn (make-list 1023 :initial-element 1)))))
(let ((args (loop for n from 1 to 180 collect (list 'values n))))
  (assert (= 16290 (eval (list* 'multiple-value-call '(function +) args)))))
t


;; Class precedence orders direct supers before indirect supers, resolves
;; a diamond once, and rejects incompatible local precedence orders.
(defclass nc-base () ((key :initarg :key :initform 9)))
(defclass nc-left (nc-base) ())
(defclass nc-right (nc-base) ((key :initform 11)))
(defclass nc-diamond (nc-left nc-right) ())
(assert (= (slot-value (make-instance 'nc-diamond) 'key) 11))
(assert (= (slot-value (make-instance 'nc-left :key 31) 'key) 31))
(assert (handler-case (progn (make-instance 'nc-left :oops t) nil) (program-error () t)))
(assert (typep (make-instance 'nc-left :oops t :allow-other-keys t) 'nc-base))
(defclass nc-a (nc-left nc-right) ())
(defclass nc-b (nc-right nc-left) ())
(assert (handler-case (progn (defclass nc-conflict (nc-a nc-b) ()) (make-instance 'nc-conflict) nil) (error () t)))
(assert (= 25 (slot-value (make-instance 'nc-diamond :key 25) 'key)))
(assert (member '&environment lambda-list-keywords))
(assert (= internal-time-units-per-second 1000000))
(assert (<= (get-internal-run-time) (get-internal-run-time)))
(assert (<= (get-internal-real-time) (get-internal-real-time)))
(assert (plusp (get-universal-time)))
(assert (= 2 (block nil (dolist (x (return 1))) 2)))
(assert (= 2 (block nil (dotimes (i (return 1))) 2)))
(let ((x 0))
  (macrolet ((bump (v) (list 'incf v))) (bump x))
  (assert (= 1 x)))
(defun nc-first (x) (car x))
(defun nc-write-first (x v) (rplaca x v) v)
(defsetf nc-first nc-write-first)
(let ((cell (list 1)))
  (setf (nc-first cell) 9)
  (assert (= 9 (car cell))))
t

;; A destructuring dotted tail is an object, not a proper-list requirement.
(defmacro nc-dotted-default (&optional ((x . y) '(a . b)))
  `(list ',x ',y))
(assert (equal (nc-dotted-default) '(a b)))
(assert (equal (nc-dotted-default (c d)) '(c (d))))
(assert (equal (nc-dotted-default (c . d)) '(c d)))
(assert (equal (destructuring-bind (&whole (a . b) c . d) '(1 . 2) (list a b c d))
               '(1 2 1 2)))
(assert (equal (destructuring-bind (&whole w a b . c) '(1 2 3 . 4) (list w a b c))
               '((1 2 3 . 4) 1 2 (3 . 4))))
(assert (equal (destructuring-bind (a nil b) '(1 nil 2) (list a b)) '(1 2)))
(assert (handler-case (progn (destructuring-bind (a nil b) '(1 2 3) nil) nil)
          (program-error () t)))
t

;; Variable documentation uses symbol identity, not the binding's value.
(assert (null (documentation 'nc-doc-unknown 'variable)))
(defvar *nc-doc-var* 1 "first")
(assert (equal (documentation '*nc-doc-var* 'variable) "first"))
(defvar *nc-doc-var* (error "must not initialize twice") "second")
(assert (= *nc-doc-var* 1))
(assert (equal (documentation '*nc-doc-var* 'variable) "second"))
(defparameter *nc-doc-var* 2 "third")
(assert (= *nc-doc-var* 2))
(assert (equal (documentation '*nc-doc-var* 'variable) "third"))
(defconstant nc-doc-constant 42 "constant")
(assert (equal (documentation 'nc-doc-constant 'variable) "constant"))
(setf (documentation '*nc-doc-var* 'variable) nil)
(assert (null (documentation '*nc-doc-var* 'variable)))
(let ((a (make-symbol "SAME")) (b (make-symbol "SAME")))
  (setf (documentation a 'variable) "only a")
  (assert (equal (documentation a 'variable) "only a"))
  (assert (null (documentation b 'variable))))
(assert (handler-case (progn (setf (documentation 'nc-doc-unknown 'variable) 42) nil)
          (error () t)))
t

;; Function docs belong to closure identity, not the symbol or shared code.
(defun nc-fdoc (x) "first" x)
(let ((old (symbol-function 'nc-fdoc)))
  (assert (equal (documentation old t) "first"))
  (setf (documentation old 'function) "updated")
  (assert (equal (documentation 'nc-fdoc 'function) "updated"))
  (eval '(defun nc-fdoc (x) "second" (1+ x)))
  (assert (equal (documentation old t) "updated"))
  (assert (equal (documentation 'nc-fdoc 'function) "second"))
  (assert (= (funcall old 1) 1))
  (assert (= (nc-fdoc 1) 2)))
(defun nc-fdoc-maker (x) (lambda () "shared source" x))
(let ((a (nc-fdoc-maker 1)) (b (nc-fdoc-maker 2)))
  (setf (documentation a t) "first only")
  (assert (equal (documentation b t) "shared source"))
  (assert (handler-case (progn (setf (documentation a t) 42) nil) (error () t)))
  (assert (equal (documentation a t) "first only"))
  (setf (documentation a t) nil)
  (assert (null (documentation a 'function))))
(defun nc-fdoc-lone () "literal")
(assert (null (documentation #'nc-fdoc-lone t)))
(assert (equal (nc-fdoc-lone) "literal"))
(defun nc-fdoc-declare (x) (declare (ignore x)) "after declaration" 7)
(assert (equal (documentation #'nc-fdoc-declare t) "after declaration"))
(assert (= (nc-fdoc-declare 0) 7))
(defmacro nc-fdoc-m () "macro" nil)
(assert (equal (documentation (macro-function 'nc-fdoc-m) t) "macro"))
(assert (equal (documentation 'nc-fdoc-m 'function) "macro"))
(defun (setf nc-fdoc-setter) (x y) "setter" (list x y))
(setf (documentation '(setf nc-fdoc-setter) 'function) "new setter")
(assert (equal (documentation (fdefinition '(setf nc-fdoc-setter)) t) "new setter"))
t
