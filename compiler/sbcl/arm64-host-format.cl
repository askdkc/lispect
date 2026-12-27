; Native host bridge for a leading ~/name/ on existing source-host images.
; SBCL src/code/{format,target-format,defstruct}.lisp.
; See compiler/sbcl/COPYING and CREDITS. Keep the original printer and
; delegate the rest of the control string to the host's FORMAT.
(in-package "COMMON-LISP-USER")
(defun lispect-format-leading-call (destination printer suffix object &rest more)
  (flet ((emit (out)
           (funcall printer out object nil nil)
           (apply #'format out suffix more)))
    (cond ((null destination) (with-output-to-string (s) (emit s)))
          ((stringp destination) (with-output-to-string (s destination) (emit s)) nil)
          (t (emit (if (eq destination t) *standard-output* destination)) nil))))

(defun lispect-leading-printer (token)
  (let* ((separator (position #\: token))
         (package (if separator (subseq token 0 separator) "COMMON-LISP-USER"))
         (start (and separator (1+ separator)))
         (name (if start
                   (subseq token (if (and (< start (length token))
                                          (char= (char token start) #\:))
                                     (1+ start) start))
                   token)))
    (or (find-symbol name package)
        (error "Unknown FORMAT function ~A" token))))

(defun lispect-lower-leading-printer (form)
  (cond ((or (atom form) (eq (car form) 'quote)) form)
        ((and (eq (car form) 'format) (stringp (third form))
              (eql 0 (search "~/" (third form))))
         (let* ((control (third form))
                (end (position #\/ control :start 2))
                (printer (lispect-leading-printer (string-upcase (subseq control 2 end)))))
           (assert (and end (cdddr form)))
           `(lispect-format-leading-call ,(lispect-lower-leading-printer (second form))
              #',printer ,(subseq control (1+ end))
              ,@(mapcar #'lispect-lower-leading-printer (cdddr form)))))
        (t (mapcar #'lispect-lower-leading-printer form))))

(defun lispect-host-leading-printers (name)
  (let* ((source (lispect-function-source name))
         (lowered (lispect-lower-leading-printer source)))
    (unless (equal source lowered)
      (lispect-compile-host-function name lowered))))
(lispect-host-leading-printers 'sb-kernel::write-structure-definitions-as-text)
