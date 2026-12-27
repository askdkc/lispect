; SBCL 2.6.11 src/code/primordial-extensions.lisp.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; WITH-TURTLE's initial lag of 2 bits moves the checkpoint at steps
; 7, 15, 31, ... . Compare the two conses before touching the next cdr.
(defun pe-length ((x node) (limit i64)) i64
  (let ((slow (dl-box x)) (fast (dl-box x)) (n (iv-num 0)))
    (while (and (ci-more fast) (or (< limit 0) (<= (pos n) limit))
                (or (= (pos n) 0) (not (same-node? (at slow 0) (at fast 0)))))
      (let ((step (+ (pos n) 3)))
        (when (= (logand step (+ step 1)) 0) (dl-store slow (at fast 0))))
      (ci-next fast) (move n (+ (pos n) 1)))
    (if (ci-null (at fast 0)) (pos n) -1)))
(defun pe-length-between? ((x node) (low node) (high node)) bool
  (and (not (dl-neg? (tag high)))
       (let ((n (pe-length x (if (integer? (tag high)) (pos high) -1))))
         (and (>= n 0) (if (= n 0) (= (tag low) "0") (>= (dl-cmp (iv-num n) low) 0))
              (<= (dl-cmp (iv-num n) high) 0)))))
(defun pe-singleton ((x node)) node
  (if (and (ci-pair x) (ci-null (ci-cdr x))) x (ci-nil)))
(defun pe-ensure-list ((x node)) node (if (dl-kind x "listp") x (ci-one x)))
(defun pe-recons ((old node) (a node) (d node)) node
  (if (and (se-eq a (ci-car old)) (se-eq d (ci-cdr old))) old (dl-pair a d)))
(defun pe-search ((s node) (item node) (xs node) (alist bool)) node
  (let ((p (dl-box xs)) (answer (dl-box (missing))))
    (while (and (ci-more p) (not (found (at answer 0))) (ci-budget s))
      (let ((entry (ci-car (at p 0))))
        (cond ((not alist) (when (se-eq item entry) (dl-store answer (at p 0))))
              ((ci-pair entry) (when (se-eq item (ci-car entry)) (dl-store answer entry)))
              ((not (ci-null entry)) (ci-type-error s "assq") (progn0))
              (else (progn0))))
      (ci-next p))
    (cond ((found (at answer 0)) (at answer 0))
          ((not (ci-null (at p 0))) (ci-type-error s "improper list"))
          (else (ci-nil)))))
; NAMED-LET binds a recursive local function before the initial call.
(defun pe-named-let ((s node) (cl (fn (str) node)) (name node) (binds node) (body node)) node
  (let ((vars (node "vars")) (vals (node "initial")))
    (each binds (lambda ((binding node)) unit
      (if (= (pe-length binding 2) 2)
        (progn (push! vars (ci-car binding)) (push! vals (ci-first binding 1)))
        (progn (ci-bad s "malformed named-let binding") (progn0)))))
    (let ((def (dl-pair name (dl-pair (dl-suffix vars 0) body))))
      (dl-pair (funcall cl "labels") (ci-two (ci-one def) (dl-pair name (dl-suffix vals 0)))))))
(defun pe-dx ((cl (fn (str) node)) (flet bool) (binds node) (body node)) node
  (let ((vars (node "vars")))
    (each binds (lambda ((b node)) unit
      (push! vars (if flet (ci-two (funcall cl "function") (ci-car b)) (sd-first b)))))
    (let* ((dx (dl-pair (funcall cl "dynamic-extent") (dl-suffix vars 0)))
           (decl (ci-two (funcall cl "declare") dx)))
      (dl-pair (funcall cl (if flet "flet" "let")) (dl-pair (dl-suffix binds 0) (dl-pair decl body))))))
(defun pe-enum ((cl (fn (str) node)) (start node) (step node) (ids node)) node
  (let ((forms (node "forms")))
    (fold (i 0 (size ids)) (n start)
      (let ((id (at ids i)))
        (push! forms (if (ci-null id) (ci-nil)
                       (dl-pair (funcall cl "defconstant")
                         (dl-pair (sd-first id) (dl-pair n (ci-cdr id))))))
        (dl-add n step)))
    (dl-pair (funcall cl "progn") (dl-suffix forms 0))))
(defun pe-awhen ((cl (fn (str) node)) (it node) (test node) (body node)) node
  (dl-pair (funcall cl "let") (ci-two (ci-one (ci-two it test))
    (dl-pair (funcall cl "when") (dl-pair it body)))))
(defun pe-acond ((cl (fn (str) node)) (it node) (fresh node) (op node) (clauses node)) node
  (if (ci-null clauses) (ci-nil)
    (let* ((clause (ci-car clauses)) (body (ci-cdr clause))
           (decl (ci-two (funcall cl "declare") (ci-two (funcall cl "ignorable") it)))
           (yes (if (ci-null body) fresh
                  (dl-pair (funcall cl "let") (dl-pair (ci-one (ci-two it fresh)) (dl-pair decl body)))))
           (branch (dl-pair (funcall cl "if") (dl-pair fresh (ci-two yes (dl-pair op (ci-cdr clauses)))))))
      (dl-pair (funcall cl "let") (ci-two (ci-one (ci-two fresh (ci-car clause))) branch)))))
