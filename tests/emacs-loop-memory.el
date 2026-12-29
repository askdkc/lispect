;;; emacs-loop-memory.el --- Check native cursors in a rebuilt Emacs -*- lexical-binding: t; -*-

;; Fmapconcat fills one scratch array from a list via a cursor and
;; another from a vector via memcpy. Exercise both stack and heap sizes.
(require 'cl-lib)
;; XBARE_SYMBOL decodes offsets relative to lispsym, including symbols
;; outside the static array. Keep several hundred symbol blocks live.
(let ((symbols (make-vector 12000 nil)))
  (dotimes (i (length symbols))
    (let ((sym (make-symbol (number-to-string i))))
      (set sym i)
      (put sym 'slot i)
      (aset symbols i sym)))
  (garbage-collect)
  (dotimes (i (length symbols))
    (let ((sym (aref symbols i)))
      (cl-assert (= i (symbol-value sym)))
      (cl-assert (= i (get sym 'slot)))
      (cl-assert (equal (symbol-name sym) (number-to-string i)))))
  (princ "12000 heap symbols retained names, values and properties after GC\n"))

(let ((cases 0))
  (dolist (n '(0 1 2 3 7 15 31 63 64 65 127 128 129 255 256 257 511 512 513 1024 8193))
    (let* ((parts (cl-loop for i below n collect (aref ["a" "" "い" "😀" "\0"] (% i 5))))
           (items (vconcat parts)))
      (dolist (sep '(nil "" " " "・" [65 66]))
        (let ((expected
               (with-temp-buffer
                 (let ((first t))
                   (dolist (part parts)
                     (unless first (insert (concat sep)))
                     (insert part)
                     (setq first nil)))
                 (buffer-string))))
          (cl-assert (equal (mapconcat #'identity parts sep) expected))
          (cl-assert (equal (mapconcat #'identity items sep) expected))
          (cl-assert (equal (decode-coding-string (encode-coding-string expected 'utf-8-unix)
                                                 'utf-8-unix) expected))
          (cl-incf cases)))))
  ;; Non-local exits from the mapper must unwind the heap allocation.
  (dotimes (_ 10)
    (cl-assert (eq 'done (catch 'stop
                           (mapconcat (lambda (_) (throw 'stop 'done))
                                      (make-list 8193 "x") "-"))))
    (garbage-collect))
  (princ (format "%d list, vector and UTF-8 cases plus non-local exits passed\n" cases)))
