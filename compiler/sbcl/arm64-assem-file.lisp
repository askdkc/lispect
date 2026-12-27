; SBCL src/assembly/{master,assemfile}.lisp, threaded ARM64.
; CMUCL, Carnegie Mellon University, public domain. See COPYING and CREDITS.
; Order follows MASTER and each DEFINE-ASSEMBLY-ROUTINE. The arithmetic
; source in this revision contains only the switch to package SB-VM.
(defun ma64-symbol ((s node) (name str)) node
  (let ((home (cond ((= name "throw") "common-lisp")
                    ((ci-has " return-multiple tail-call-variable unwind " name) "sb-c")
                    ((begins name "%data-vector-") "sb-kernel")
                    (else "sb-vm"))))
    (ci-intern (ci-package s home) name)))
(defun ma64-export ((s node) (entries node) (name str) (offset i64)) unit
  (if (found (lookup entries name)) (progn (ci-error s "error" "duplicate assembly entry") (progn0))
    (push! entries (two name (ma64-symbol s name) (iv-num offset)))))
(defun ma64-align ((words node)) unit
  (while (/= (rem (size words) 4) 0) (push! words (iv-num 0))))
(defun ma64-append ((s node) (module node) (name str) (r node)) unit
  (let* ((code (at module 0)) (entries (at module 1)) (notes (at module 2)) (refs (at module 3))
         (start (size code)) (offset (* start 4)))
    (ma64-export s entries name offset)
    (when (= name "call-symbol") (ma64-export s entries "tail-call-symbol" (+ offset 4)))
    (when (ci-ok s)
      (each (at r 0) (lambda ((w node)) unit (push! code w)))
      (ma64-align code)
      (cond ((= (tag r) "linked-routine")
             (each (at r 1) (lambda ((site node)) unit (push! refs (two "fix" (iv-num start) site)))))
            ((= (size r) 3)
             (let* ((index (+ start (pos (at r 1)))) (value (at r 2)) (foreign (= (tag value) "text"))
                    (flavor (ci-keyword s (if foreign "foreign" "assembly-routine")))
                    (note (fx-note (ci-keyword s "uncond-branch") (fx-new value flavor (iv-num 0)) (iv-num (* 4 index)))))
               (set-at! notes 0 (dl-pair note (at notes 0)))))
            (else (progn0))))))
(defun ma64-resolve ((s node) (module node)) unit
  (let ((words (at module 0)) (entries (at module 1)))
    (each (at module 3) (lambda ((ref node)) unit
      (let* ((site (at ref 1)) (index (+ (pos (at ref 0)) (pos (at site 0))))
             (ep (lookup entries (get site 2))))
        (if (not (found ep)) (progn (ci-error s "error" (cat "unknown assembly entry " (get site 2))) (progn0))
          (let ((address (+ (pos (at ep 1)) (* 4 (pos (at site 3))))))
            (s64-fixup words 0 (* index 4) address (get site 1) 0))))))))
(defun ma64-assemble ((s node) (names node)) node
  (let* ((words (one "words" (iv-num 1))) (entries (node "entry-points"))
         (notes (dl-box (ci-nil))) (out (node "octets"))
         (module (add (add (two "assembly-file" words entries) notes) (node "sites"))))
    (ma64-align words)
    (each names (lambda ((name node)) unit
      (when (ci-ok s)
        (let ((r (tr64-routine s (tag name))))
          (when (ci-ok s) (ma64-append s module (tag name) r))))))
    (when (ci-ok s) (ma64-resolve s module))
    (if (not (ci-ok s)) (ci-nil)
      (progn
        (each words (lambda ((w node)) unit (nf-put out (pos w) 4)))
        ; ASSEMBLE-SECTIONS with zero SIMPLE-FUN entries.
        (nf-put out 0 8) (nf-put out 0 4) (nf-put out 12 2) (nf-put out 4 2)
        (add (two "assembly-file" out entries) (at notes 0))))))
