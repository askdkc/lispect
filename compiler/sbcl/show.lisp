; SBCL 2.6.11 src/code/show.lisp. CMUCL, Carnegie Mellon University,
; public domain. See COPYING and CREDITS. /SHOW never needs FORMAT.
(defun ss-show-body ((cl (fn (str) node)) (keyword (fn (str) node)) (stream node)
                     (flag node) (items node) (spelling (fn (node) str))) node
  (let* ((preamble (and (> (size items) 1) (= (get items 0) "text")))
         (leading (if preamble (cat3 "/" (get (at items 0) 0) " ") "/"))
         (forms (one "forms" (ci-two (funcall cl "fresh-line") stream))))
    (fold (i (if preamble 1 0) (size items)) (k 0)
      (let* ((x (at items i)) (literal (= (tag x) "text"))
             (prefix (if (= (size forms) 1) leading " "))
             (label (if literal (get x 0) (cat (funcall spelling x) "="))))
        (push! forms (dl-pair (funcall cl "write-string") (ci-two (dl-text (cat prefix label)) stream)))
        (unless literal
          (push! forms (dl-pair (funcall cl "write") (dl-pair x (ci-two (funcall keyword "stream") stream))))) 0))
    (push! forms (ci-two (funcall cl "terpri") stream))
    (let* ((binding (ci-two stream (funcall cl "*trace-output*")))
           (body (dl-pair (funcall cl "let") (dl-pair (ci-one binding) (dl-suffix forms 0)))))
      (dl-pair (funcall cl "when") (ci-two flag body)))))
(defun ss-show-mode ((op str) (enabled bool) (host bool)) str
  (cond ((or (= op "/noshow") (= op "/noshow0")) "off")
        ((= op "/show0") (cond (host "host") (enabled "primitive") (else "off")))
        (enabled "show") (else "off")))

; The target reader keeps PRINT unevaluated as the VOP name.
(defun ss-show0 ((mode str) (text str) (show node) (primitive node) (print-name node)) node
  (cond ((= mode "host") (ci-two show (dl-text text)))
        ((= mode "primitive") (dl-pair primitive (ci-two print-name (dl-text (cat "/" text)))))
        (else (ci-nil))))
