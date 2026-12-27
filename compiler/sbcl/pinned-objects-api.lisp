; SBCL src/compiler/generic/pinned-objects.lisp. See COPYING and CREDITS.
(defun pn-install ((s node)) unit
  (sv-special s (ci-intern (ci-package s "sb-vm") "*pinned-objects*") (ci-nil))
  (sv-special s (ci-intern (ci-package s "sb-kernel") "*gc-pin-code-pages*") (iv-num 0))
  ; SB-SYS can be introduced by the cold loader after image startup.
  (each (read-all "sb-sys::with-pinned-objects sb-sys::with-code-pages-pinned sb-vm::with-pinned-object-iterator")
    (lambda ((name node)) unit
      (let* ((key (tag name)) (hook (cat "%expand:" key)) (parts (li-key-parts key)))
        (ci-put (at s 2) key (one "macro-hook" (one "builtin" (node hook))))
        (ci-put (at s 18) hook (one "pin-macro" (at parts 1))) (progn0))))
  (sb-watch-raw s))
(defun pn-expand ((s node) (op str) (args node)) node
  (let* ((cl (lambda ((name str)) node (ci-cl-symbol s name))) (body (ci-cdr args))
         (pins (ci-intern (ci-package s "sb-vm") "*pinned-objects*"))
         (spec (ci-pack s (ci-car args))))
    (cond ((or (not (ci-ok s)) (not (ci-pair args))) (ci-bad s op))
          ((= op "with-pinned-objects") (pn-objects cl pins spec body))
          ((/= (size spec) 1) (ci-bad s op))
          ((and (= op "with-pinned-object-iterator") (= (get spec 0) "sym"))
           (pn-iterator cl pins (at spec 0) (ci-gen s "pin-cell") (ci-gen s "object") body))
          ((and (= op "with-code-pages-pinned") (= (ci-kw (at spec 0)) "dynamic"))
           (pn-code cl (ci-intern (ci-package s "sb-kernel") "*gc-pin-code-pages*") body))
          (else (ci-bad s op)))))
