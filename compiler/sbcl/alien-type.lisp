; SBCL 2.6.11 src/code/alieneval.lisp, DEFINE-ALIEN-TYPE-CLASS and
; DEFINE-CACHING-CONSTRUCTORS. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. Class ID occupies bits 57..61.
(defun ax-alignment ((bits node)) node
  (cond ((ci-null bits) bits) ((> (dl-cmp bits (iv-num 32)) 0) (iv-num 64))
        ((> (dl-cmp bits (iv-num 16)) 0) (iv-num 32)) ((> (dl-cmp bits (iv-num 8)) 0) (iv-num 16))
        ((> (dl-cmp bits (iv-num 1)) 0) (iv-num 8)) (else (iv-num 1))))
(defun ax-align ((offset node) (alignment node)) node
  (dl-add offset (dl-div (dl-neg offset) alignment "mod")))
(defun ax-classes () node
  (read-all "root integer boolean enum float single-float double-float system-area-pointer
             alien-value pointer mem-block array record fun values c-string"))
(defun ax-class-id ((name str)) i64
  (let ((names (ax-classes)))
    (fold (i 0 (size names)) (k -1) (if (= name (get names i)) i k))))
(defun ax-id ((ty node)) i64 (logand (shr (pos (at ty 1)) 57) 31))
(defun ax-home ((class str)) str
  (if (ci-has " c-string alien-value mem-block system-area-pointer " class) "sb-alien" "sb-alien-internals"))
(defun ax-type-name ((class str)) str
  (if (= class "root") "alien-type" (cat3 "alien-" class "-type")))
(defun ax-type-key ((class str)) str (cat3 (ax-home class) "::" (ax-type-name class)))
(defun ax-type? ((ty node)) bool
  (and (= (tag ty) "struct") (>= (size ty) 4) (integer? (get ty 1)) (< (ax-id ty) 16)
       (= (get ty 0) (ax-type-key (get (ax-classes) (ax-id ty))))))
(defun ax-hash-size ((x node)) i64 (if (ci-null x) (shx-symbol "NIL") (shx-cross-number x)))
(defun ax-hash-types ((s node) (items node)) i64
  (let ((p (dl-box items)) (h (iv-num 17799791)))
    (while (and (ci-more p) (ci-budget s))
      (move h (shx-mix (pos (at (ci-pop p) 1)) (pos h))))
    (pos h)))
(defun ax-hash ((id i64) (bits node) (align node) (data i64)) node
  (let* ((size0 (shx-mix (ax-hash-size bits) (ax-hash-size align)))
         (low (cond ((or (= id 5) (= id 6) (= id 7) (= id 12)) data)
                    (else (shx-mix size0 data)))))
    (iv-num (logior (shl id 57) (logand low 144115188075855871)))))
(defun ax-list-eq? ((s node) (x node) (y node)) bool
  (let ((p (dl-box x)) (q (dl-box y)) (yes (node "yes")))
    (while (and (ci-more p) (ci-more q) (found yes) (ci-budget s))
      (unless (ci-eql (ci-pop p) (ci-pop q)) (set-tag! yes "")))
    (and (found yes) (ci-null (at p 0)) (ci-null (at q 0)))))
(defun ax-cache-equal? ((s node) (x node) (y node)) bool
  (and (= (get x 0) (get y 0)) (= (get x 1) (get y 1))
       (ci-eql (at x 2) (at y 2)) (ci-eql (at x 3) (at y 3))
       (let ((id (ax-id x)))
         (cond ((= id 12) (and (ci-eql (at x 4) (at y 4)) (ax-equivalent? s x y)))
               ((= id 13) (and (ci-eql (at x 9) (at y 9)) (ci-eql (at x 6) (at y 6))
                               (ci-eql (at x 4) (at y 4)) (ax-list-eq? s (at x 5) (at y 5))))
               ((= id 11) (and (ci-eql (at x 4) (at y 4)) (ax-list-eq? s (at x 5) (at y 5))))
               ((= id 15) (and (ci-eql (at x 5) (at y 5)) (ci-eql (at x 6) (at y 6)) (ci-eql (at x 7) (at y 7))))
               ((or (= id 5) (= id 6) (= id 7)) true)
               (else (ci-eql (at x 4) (at y 4)))))))
(defun ax-intern ((s node) (ty node)) node
  (let* ((key (cat "alien-cache:" (get ty 1))) (table (at s 21)) (old (ci-get table key))
         (bucket (if (found old) old (ci-put table key (node "types"))))
         (hit (fold (i 0 (size bucket)) (p (missing))
                (if (or (found p) (not (ax-cache-equal? s ty (at bucket i)))) p (at bucket i)))))
    (if (found hit) hit (progn (push! bucket ty) ty))))
(defun ax-new ((class str) (bits node) (align node) (data i64) (slots node)) node
  (let* ((a (if (ci-null align) (ax-alignment bits) align)) (id (ax-class-id class))
         (ty (two "struct" (node (ax-type-key class)) (ax-hash id bits a data))))
    (push! ty bits) (push! ty a)
    (each slots (lambda ((v node)) unit (push! ty v))) ty))
(defun ax-integer ((s node) (bits node) (signed bool) (boolean bool)) node
  (if (not (and (dl-number? bits) (> (dl-cmp bits (iv-num 0)) 0))) (ci-type-error s "alien integer width")
    (ax-intern s (ax-new (if boolean "boolean" "integer") bits (ci-nil) (if signed 1 0) (one "slots" (dl-bool signed))))))
(defun ax-singleton ((s node) (name str)) node
  (let ((slots (if (= name "system-area-pointer") (node "slots") (one "slots" (ci-cl-symbol s name)))))
    (ax-intern s (ax-new name (iv-num (if (= name "single-float") 32 64))
                         (ci-nil) (shx-symbol-name (dialect-upper name)) slots))))
(defun ax-pointer ((s node) (to node)) node
  (ax-intern s (ax-new "pointer" (iv-num 64) (ci-nil)
                       (if (ci-null to) 2989 (pos (at to 1))) (one "slots" to))))
(defun ax-array ((s node) (element node) (dims node)) node
  (let* ((align (at element 3)) (bits (at element 2)) (h (iv-num (pos (at element 1))))
         (width (if (or (ci-null bits) (ci-null align)) (ci-nil) (ax-align bits align)))
         (total (dl-box width)) (p (dl-box dims)))
    (while (and (ci-more p) (ci-budget s))
      (let* ((first (same-node? (at p 0) dims)) (n (ci-pop p)))
        (cond ((and first (ci-null n)) (set-at! total 0 (ci-nil)) (move h (shx-mix 0 (pos h))))
              ((and (sx-fixnum? n) (>= (pos n) 0))
               (move h (shx-mix (pos n) (pos h)))
               (unless (ci-null (at total 0)) (set-at! total 0 (dl-mul (at total 0) n))))
              (else (ci-type-error s "alien array dimension") (progn0)))))
    (if (ci-ok s) (ax-intern s (ax-new "array" (at total 0) align (pos h) (two "slots" element dims))) (ci-nil))))
(defun ax-values ((s node) (types node)) node
  (ax-intern s (ax-new "values" (ci-nil) (ci-nil) (ax-hash-types s types) (one "slots" types))))
(defun ax-function ((s node) (ret node) (args node) (varargs node) (convention node)) node
  (let* ((v (if (dl-number? varargs) (shx-cross-number varargs) (shx-symbol (cs-spelling varargs))))
         (c (shx-symbol-name (cs-spelling convention)))
         (h (shx-mix (shx-mix (shx-mix (pos (at ret 1)) (ax-hash-types s args)) v) c))
         (slots (add (two "slots" ret args) varargs)))
    (push! slots (ci-nil)) (push! slots (ci-nil)) (push! slots convention)
    (ax-intern s (ax-new "fun" (ci-nil) (ci-nil) h slots))))
