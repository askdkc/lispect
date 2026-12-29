;;; library-packets.el --- Keep initialization instructions for Lispect -*- lexical-binding: t; -*-

(require 'bytecomp)

(defun lispect--output-packet (old &optional effect output-type)
  ;; Emacs 31's final LAP pass decompiles small file-level calls into
  ;; interpreted forms. Request the instruction representation at this
  ;; last step, after expansion, lexical analysis and optimization.
  ;; Defalias sites must retain their own syntax for the definition
  ;; collector, including definitions copied from a compile-time provider.
  (let ((packet (and (eq output-type 'file)
                     byte-compile-current-file
                     (not (and (assq 'defalias byte-compile-constants)
                               (let ((first (car (last byte-compile-output))))
                                 (and (eq (car-safe first) 'byte-constant)
                                      (eq (car-safe (cdr first)) 'defalias)))))
                     (or effect
                         (cdr byte-compile-output)
                         (not (eq (car-safe (car byte-compile-output)) 'byte-constant))))))
    (funcall old effect (if packet 'lambda output-type))))

(defun lispect--variable-packet (form)
  ;; The byte compiler copies atomic initializers verbatim. A variable
  ;; reference is the nonliteral case. Keep its lookup inside defvar so a
  ;; previously bound variable never forces the initializer.
  (let ((value (nth 2 form)))
    (if (and (memq (car-safe form) '(defvar defconst))
             (symbolp value) (not (memq value '(nil t))) (not (keywordp value)))
        (let ((lookup (list 'byte-code (unibyte-string byte-varref byte-return)
                            (vector (bare-symbol value)) 1)))
          (cons (car form) (cons (cadr form) (cons lookup (cdddr form)))))
      form)))

(defun lispect--literal-call-packet (args)
  ;; A pending block beginning with defalias must be decompiled so the
  ;; definition collector sees the alias. Its other calls can be shorter
  ;; than a loader stub. Give them a constant vector before printing,
  ;; while quoted lists, strings and lazy doc references are still objects.
  (let* ((form (car args)) (op (car-safe form))
         (n (and byte-compile-current-file
                 (memq op '(provide require put add-hook autoload make-variable-buffer-local
                            make-obsolete make-obsolete-variable custom-autoload))
                 (proper-list-p form))))
    (if (and n (<= 2 n) (<= n 6)
             (seq-every-p (lambda (arg)
                            (or (memq arg '(nil t)) (keywordp arg) (numberp arg)
                                (stringp arg) (vectorp arg)
                                (and (eq (car-safe arg) 'quote) (length= arg 2))))
                          (cdr form)))
        (let* ((pool (apply #'vector (bare-symbol op)
                            (mapcar (lambda (arg)
                                      (if (eq (car-safe arg) 'quote) (cadr arg) arg))
                                    (cdr form))))
               (code (apply #'unibyte-string
                            (append (number-sequence byte-constant (+ byte-constant (1- n)))
                                    (list (+ byte-call (1- n)) byte-return)))))
          (list (list 'byte-code code pool n)))
      args)))

;; Install in the bootstrap compiler process only. Never advise the user's
;; compiler when the generated libraries are subsequently loaded.
(when (getenv "LISPECT_INITIALIZERS")
  ;; Run before the range collector so the recorded span and the printed
  ;; code refer to exactly the same packet in both bootstrap passes.
  (advice-add 'byte-compile-output-file-form :filter-args #'lispect--literal-call-packet
              '((depth . -90)))
  (advice-add 'byte-compile-out-toplevel :around #'lispect--output-packet)
  (advice-add 'byte-compile-file-form-defvar :filter-return #'lispect--variable-packet))
