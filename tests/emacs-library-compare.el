;;; emacs-library-compare.el --- Exercise definitions via their ordinary libraries -*- lexical-binding: t; -*-
(require 'cl-lib)
(require 'range)
(require 'rx)
(require 'cal-mayan)
(require 'cal-french)
(garbage-collect)
(let ((print-length nil) (print-level nil) (print-escape-newlines t))
  (dolist (s '(cl-fifth cl-digit-char-p range-normalize range-denormalize
               rx-to-string calendar-french-leap-year-p
               calendar-mayan-long-count-from-absolute
               calendar-mayan-long-count-to-string
               calendar-mayan-long-count-to-absolute))
    (when (fboundp 'lispect--fn)
      (let ((fn (symbol-function s)))
        (cl-assert (subr-native-elisp-p fn) nil "%s is not native" s)
        (cl-assert (string-match-p "/lispect/lib-[0-9]+\\.eln\\'"
                                   (native-comp-unit-file (subr-native-comp-unit fn))))))
    (prin1 (list s (func-arity s) (help-function-arglist s t) (documentation s t))) (terpri))
  (dolist (x '(nil (2 . 8) ((2 . 8)) ((1 . 3) 4) (1 2 3 4 5 6 7)))
    (prin1 (list (range-normalize x) (range-denormalize x))) (terpri))
  (dolist (c '(?a ?A ?z ?0 ?8 ?9 ?! ?あ))
    (dolist (radix '(2 8 10 16 36))
      (prin1 (condition-case err (cl-digit-char-p c radix) (error (car err)))) (terpri)))
  (dolist (rx '((or "abc" "あいう") (seq bol (one-or-more digit) eol)
                (group (optional "a") (any "or")) (not (any "ab"))))
    (prin1 (rx-to-string rx)) (terpri))
  (dotimes (i 128)
    (let ((lc (calendar-mayan-long-count-from-absolute (* i 7301))))
      (prin1 (list lc (calendar-mayan-long-count-to-string lc)
                   (calendar-mayan-long-count-to-absolute lc)
                   (calendar-french-leap-year-p (1+ i)))) (terpri))))

;; Exercise argument collection, a prefix-sensitive mode command, and
;; prompts containing characters outside Unicode.
(require 'dired)
(require 'ethio-util)
(dolist (name '(cl-list* dired-next-line ethio-input-special-character))
  (when (fboundp 'lispect--fn)
    (cl-assert (subr-native-elisp-p (symbol-function name))))
  (prin1 (list name (func-arity name) (command-modes name)
               (string-to-list (or (cadr (interactive-form name)) ""))))
  (terpri))
(dolist (args '((x) (x y) (1 2 3 4 (5 6)) (1 2 3 4 5 6 7 8 9 10)))
  (prin1 (apply #'cl-list* args))
  (terpri))
(with-temp-buffer
  (insert "a\nb\nc\nd\n")
  (goto-char (point-min))
  (let ((current-prefix-arg 2) (dired-movement-style nil))
    (call-interactively 'dired-next-line))
  (prin1 (line-number-at-pos)) (terpri))
(with-temp-buffer
  (dotimes (n 5) (ethio-input-special-character (+ ?1 n)))
  (prin1 (string-to-list (buffer-string))) (terpri))

;; These functions exercise expanded loops, non-local exits and late
;; calls. Check both the matching and the exhausted iteration paths.
(require 'ring)
(let ((ring (make-ring 4)))
  (when (fboundp 'lispect--fn)
    (cl-assert (subr-native-elisp-p (symbol-function 'ring-member))))
  (dolist (value '(nil a (a b) b a))
    (ring-insert ring value)
    (garbage-collect)
    (dolist (needle '(nil a b (a b) x))
      (prin1 (ring-member ring needle)) (terpri))))
(dolist (case '(("a" "abc") ("ab" "aa-b") ("zz" "xy") ("あ" "いあ") ("ax" "abc/x")))
  (prin1 (completion--flex-cost (car case) (cadr case) t)) (terpri))

;; The first callback captures nothing. The second updates a shared
;; result through map--merge, including a GC in the callback.
(require 'map)
(when (fboundp 'lispect--fn)
  (dolist (name '(map-nested-elt map--merge))
    (cl-assert (subr-native-elisp-p (symbol-function name)))))
(dolist (keys '((a b 1) (a c) (a b 0)))
  (prin1 (map-nested-elt '((a (b . [17 23]))) keys 'missing)) (terpri))
(let ((out (map-merge-with 'alist (lambda (a b) (garbage-collect) (+ a b))
                           '((a . 1) (b . 2)) '((a . 3) (c . 5)) '((b . 11)))))
  (prin1 (mapcar (lambda (key) (map-elt out key)) '(a b c))) (terpri))

;; Exercise a generated keyword constructor through its public definition,
;; including default values, repeated keys, and invalid arguments.
(require 'ses)
(when (fboundp 'lispect--fn)
  (cl-assert (subr-native-elisp-p (symbol-function 'make-ses--locprn))))
(prin1 (list (func-arity 'make-ses--locprn)
             (help-function-arglist 'make-ses--locprn t)
             (documentation 'make-ses--locprn t)))
(terpri)
(dolist (args '(nil (:number 7 :def example) (:number 4 :number 5)
                (:unknown 33) (:number) (:unknown t :allow-other-keys t)))
  (prin1 (condition-case err (apply #'make-ses--locprn args)
           (error (list (car err) (error-message-string err)))))
  (terpri))

;; These no-argument functions have just enough space in the original
;; .elc record for a defalias without optional separating whitespace.
(require 'nndoc)
(with-temp-buffer
  (insert "one\ntwo")
  (dolist (name '(nndoc-rfc822-forward-body-end-function nndoc-exim-bounce-body-end-function))
    (when (fboundp 'lispect--fn)
      (cl-assert (subr-native-elisp-p (symbol-function name))))
    (goto-char (point-min))
    (prin1 (list name (funcall name) (point)))
    (terpri)))
