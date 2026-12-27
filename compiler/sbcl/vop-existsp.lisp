; SBCL src/compiler/vop-existsp.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. A typed translation query only
; accepts fixed-arity templates with :OR primitive-type restrictions.
(defun vp-member? ((list0 node) (x node)) bool
  (let ((p (dl-box list0)) (yes (missing)))
    (while (and (ci-more p) (not (found yes)))
      (when (se-eq (ci-pop p) x) (set-tag! yes "yes")))
    (found yes)))
(defun vp-accepts? ((types node) (restrictions node) (more node)) bool
  (and (ci-null more) (= (size types) (size restrictions))
       (fold (i 0 (size types)) (ok true)
         (let ((spec (at restrictions i)))
           (and ok (ci-pair spec) (= (ci-kw (ci-car spec)) "or")
                (vp-member? (ci-cdr spec) (at types i)))))))
(defun vp-expansion ((cl (fn (str) node)) (runtime node) (op str) (query node) (name node)
                     (body node) (yes bool) (host bool)) node
  (cond ((= op "vop-existsp")
         (if (and host (not yes))
           (dl-pair runtime (ci-two (ci-two (funcall cl "quote") name) query))
           (dl-bool yes)))
        ((= op "if-vop-existsp") (ci-first body (if yes 0 1)))
        ((= yes (= op "when-vop-existsp")) (dl-pair (funcall cl "progn") body))
        (else (ci-nil))))
; VMDEF.LISP SC-ALLOWED-BY-PRIMITIVE-TYPE tests alternative and
; constant storage classes of each allowed SC in addition to itself.
(defun vp-allowed? ((sc node) (number node) (allowed node) (related (fn (node node) bool))) bool
  (fold (i 0 (size allowed)) (yes false)
    (or yes (ci-eql number (at allowed i)) (funcall related (at allowed i) sc))))
