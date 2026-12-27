; SBCL 2.6.11 src/code/load.lisp FOPs 77-84. CMUCL, Carnegie
; Mellon University, public domain. See COPYING and CREDITS.
(defun fg-uninterned ((s node) (name str)) node
  (let ((fresh (ci-gen s (lower name))))
    (ci-exact-sym (lower name) (ci-key fresh) "" name)))
(defun fg-package ((s node) (name node)) node
  (let ((pkg (ci-package s (ci-name name))))
    (if (found pkg) pkg (ci-error s "package-error" (ci-name name)))))
(defun fg-internal ((s node) (pkg node) (text str)) node
  (let* ((name (lower text)) (ordinary (= text (dialect-upper text)))
         (slot (if ordinary (cat "=" name) (cat "exact:" text)))
         (existing (ci-get (at pkg 1) slot)))
    (cond ((found existing) existing)
          ((not (found (cs-intern pkg text false))) (cs-intern pkg text true))
          (else
           (let* ((home (get pkg 0)) (base (cat3 home "::" (if ordinary name (cat3 "|" text "|"))))
                  (sym (ci-exact-sym name (ci-intern-key pkg slot base) home text)))
             (ci-put (at pkg 1) slot sym))))))
(defun fg-name ((s node) (input node) (op i64) (key node)) node
  (cond ((= op 81)
         (let ((old (fg-ref s input key)))
           (if (and (ci-ok s) (dl-kind old "symbolp")) (fg-uninterned s (cs-spelling old))
             (ci-error s "invalid-fasl" "expected symbol table entry"))))
        (else
         (let* ((home (cond ((= op 77) (ci-package s "common-lisp"))
                            ((= op 78) (ci-package s "keyword"))
                            ((= op 80) (ci-nil))
                            (else (fg-ref s input (fg-var s input)))))
                (text (if (ci-ok s)
                        (fg-text s input (if (= (logand (pos key) 1) 1) 100 101) (shr (pos key) 1)) (ci-nil))))
           (cond ((not (ci-ok s)) (ci-nil))
                 ((= op 80) (fg-uninterned s (get text 0)))
                 ((/= (tag home) "pkg") (ci-error s "invalid-fasl" "missing package handle"))
                 ((= op 84) (fg-internal s home (get text 0)))
                 (else (cs-intern home (get text 0) true)))))))
(defun fg-symbol-op ((s node) (input node) (op i64)) unit
  (cond ((= op 82) (fg-push input (fg-package s (fg-pop s input))))
        ((= op 83)
         (let ((len (fg-var s input)))
           (when (ci-ok s)
             (let ((pkg (fg-package s (fg-text s input 101 (pos len)))))
               (when (ci-ok s) (push! (at input 4) pkg))))))
        (else
          (let ((key (fg-var s input)))
            (when (ci-ok s)
              (let ((sym (fg-name s input op key)))
                (when (ci-ok s) (push! (at input 4) sym) (fg-push input sym))))))))
