;;; emacs-native-runtime.el --- Check native port optimizations -*- lexical-binding: t; coding: utf-8 -*-
(require 'cl-lib)

;; For non-ASCII strings, NO-COPY requests use the general conversion.
;; Check the selected EOL coding as well as the decoded characters.
(defun lp-compare-conversion (fn text coding)
  (let* ((actual (funcall fn text coding))
         (used last-coding-system-used)
         (oracle (funcall fn text coding t)))
    (cl-assert (eq used last-coding-system-used))
    (cl-assert (equal-including-properties actual oracle))
    (cl-assert (not (eq actual text)))))

(dolist (coding '(utf-8 utf-8-unix utf-8-dos utf-8-mac utf-8-with-signature))
  (dolist (inhibit-eol-conversion '(nil t))
    (dolist (sample (list "é" "日本語\n" "𠮷🙂" "あ\r\nい" "ü\rx" "a\0あ"
                          "\u0080\u07ff\u0800\ud7ff\ue000\uffff\U0010ffff"
                          (propertize "λ\n" 'face 'bold) "\uFEFF日本語"))
      (dotimes (i 10)
        (let ((text (concat (make-string i ?-) sample (make-string (- 9 i) ?+))))
          (lp-compare-conversion #'encode-coding-string text coding)
          (lp-compare-conversion #'decode-coding-string
                                 (encode-coding-string text 'utf-8-unix) coding))))))
(dolist (bytes '((128) (192 128) (193 191) (194) (224 128 128) (237 160 128)
                 (225 128) (225 127 128) (240 128 128 128) (244 144 128 128)
                 (245 128 128 128) (240 144 128) (240 144 128 127) (255)))
  (dotimes (i 9)
    (lp-compare-conversion #'decode-coding-string
                           (concat (make-string i ?a) (apply #'unibyte-string bytes)) 'utf-8)))
(let ((standard-translation-table-for-encode (make-translation-table '((?あ . ?い))))
      (standard-translation-table-for-decode (make-translation-table '((?い . ?う)))))
  (lp-compare-conversion #'encode-coding-string "あい" 'utf-8)
  (lp-compare-conversion #'decode-coding-string (unibyte-string 227 129 132) 'utf-8))
(princ "UTF-8 boundaries, malformed sequences, translation tables and EOL reporting passed\n")

;; Crossing the fast walk budget must still honor the nearest binding.
(let ((root (make-char-table 'lp-test)) (child nil))
  (setq child root)
  (aset root ?x 17)
  (dotimes (i 16)
    (let ((next (make-char-table 'lp-test)))
      (set-char-table-parent next child)
      (setq child next)
      (cl-assert (= (aref child ?x) 17))
      (aset child ?x 'changed)
      (cl-assert (eq (aref child ?x) 'changed))
      (aset child ?x nil)
      (cl-assert (= (aref child ?x) 17)))))

;; A default, prefix map or explicit nil can follow an arbitrary chain
;; of nonmatching pairs. Do not reuse stale values after setcdr.
(let ((map (make-sparse-keymap)) (parent (make-sparse-keymap))
      (prefix (make-sparse-keymap)))
  (define-key parent "a" 'parent)
  (set-keymap-parent map parent)
  (define-key map [t] 'default)
  (define-key map "a" nil)
  (define-key prefix "y" 'nested)
  (define-key map "x" prefix)
  (dotimes (i 300) (define-key map (vector (+ 1000 i)) 'ignore))
  (cl-assert (null (lookup-key map "a")))
  (cl-assert (eq (lookup-key map "xy") 'nested))
  (cl-assert (eq (lookup-key map "z" t) 'default))
  (setcdr (assq ?y (cdr prefix)) 'updated)
  (cl-assert (eq (lookup-key map "xy") 'updated)))
(princ "Character-table parents, keymap precedence, defaults and mutations passed\n")

;; Only identical already-marked symbol heads may share the bulk mark.
(dolist (n '(63 64 65 127 128 129 512 1024 2030 4096 65536))
  (let* ((sym (make-symbol "live")) (items (make-list n sym))
         (i (- n 2)))
    (put sym 'payload (list n))
    (setcar (nthcdr i items) (list 'different n))
    (garbage-collect)
    (cl-assert (equal (get (car items) 'payload) (list n)))
    (cl-assert (equal (nth i items) (list 'different n)))
    (cl-assert (eq sym (car (last items))))))
(princ "Mixed and repeated GC heads passed\n")

;; Compare fast two-argument calls with variadic integer arithmetic.
(dolist (a (list most-negative-fixnum -7 -1 0 1 most-positive-fixnum (1+ most-positive-fixnum)))
  (dolist (b (list -3 0 23 most-positive-fixnum))
    (dolist (op '(logand logior logxor))
      (cl-assert (equal (funcall op a b) (funcall op a b (if (eq op 'logand) -1 0)))))))
(princ "Integer bitwise operations and bignum fallback passed\n")
