; /SHOW is switched at expansion time. */SHOW* is checked at run time.
(defun ss-install ((s node)) unit
  (let ((pkg (ci-package s "sb-int")))
    (sv-special s (ci-intern pkg "*/show*") (ci-yes))
    (pe-macros s "sb-int" "show-expand" "/show /noshow /show0 /noshow0")))
(defun ss-feature? ((xs node) (key str)) bool
  (fold (i 0 (size xs)) (yes false)
    (or yes (= (ci-kw (at xs i)) key))))
(defun ss-show-label ((s node) (x node)) str
  (let ((saved (at s 4)))
    (set-at! s 4 (ci-env saved "*print-pretty*" (ci-nil)))
    (let ((label (ci-print-value s x true 0)))
      (set-at! s 4 saved) label)))
(defun ss-expand ((s node) (op str) (form node)) node
  (let* ((features (ci-pack s (ci-var s "*features*"))) (impl (ci-package s "sb-int"))
         (mode (ss-show-mode op (ss-feature? features "sb-show") (ss-feature? features "sb-xc-host")))
         (args (ci-pack s (ci-cdr form))))
    (cond ((and (= mode "off") (/= op "/show0")) (ci-nil))
          ((= mode "show")
           (fold (i 0 (size args)) (k 0)
             (let ((x (at args i)))
               (when (and (ci-ok s) (/= (tag x) "text") (cf-string-object? x))
                 (set-at! args i (cf-string-text s x))) k))
           (ss-show-body (lambda ((n str)) node (ci-cl-symbol s n)) (lambda ((n str)) node (ci-keyword s n))
              (ci-intern impl ".stream.") (ci-intern impl "*/show*") args
              (lambda ((x node)) str (ss-show-label s x))))
          (else
           (let ((pieces (node "parts")) (sys (ci-package s "sb-sys")))
             (each args (lambda ((x node)) unit
               (when (ci-ok s)
                 (let ((v (sp-text s x))) (when (ci-ok s) (put pieces (get v 0)))))))
             (if (not (ci-ok s)) (ci-nil)
               (let ((text (join pieces "")))
                 (if (and (= mode "primitive")
                          (fold (i 0 (bytes text)) (bad false) (or bad (> (byte-at text i) 127))))
                   (ci-type-error s "simple-base-string")
                   (ss-show0 mode text (ci-intern impl "/show")
                     (if (found sys) (ci-intern sys "%primitive")
                       (ci-sym "%primitive" "sb-sys::%primitive" "sb-sys"))
                     (ci-cl-symbol s "print"))))))))))

(defun pr-install ((s node)) unit
  (let* ((v (pr-print-template s (ch64-costs s "0 4" true false) (ch64-costs s "0" false false)))
         (name (at v 1)) (key (get (at v 21) 0)))
    (ci-put (at s 18) key (one "print-generator" (node "print")))
    (cf-hash-set s (ci-var s "sb-c::*backend-template-names*") name v) (progn0)))
(defun pr-print ((s node) (vop node)) node
  (let ((regs (vg-registers s vop)) (dest (ci-var s "sb-assem::*current-destination*")))
    (if (not (and (= (size regs) 6) (mv-gpr? (at regs 0)) (mv-gpr? (at regs 1))
                  (ch64-boxed? (mv-sc (at regs 0))) (= (mv-sc (at regs 1)) "descriptor-reg")))
      (ci-type-error s "PRINT VOP registers")
      (pr-print-body s dest (vg-reg s regs 0) (vg-reg s regs 1) (pk-current-nfp s vop)))))
