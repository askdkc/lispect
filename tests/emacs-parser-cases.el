;;; emacs-parser-cases.el --- Compare native readers and searches -*- lexical-binding: t; coding: utf-8 -*-
(setq native-comp-jit-compilation nil)
(require 'cl-lib)
;; Search every possible start with the anchored matcher. It does not
;; consult the forward search accelerator. Check all register offsets,
;; including groups which did not participate.
(defun lp-test-regs (regexp)
  (let (out)
    (dotimes (i (1+ (regexp-opt-depth regexp)))
      (push (cons (match-beginning i) (match-end i)) out))
    out))

(defun lp-test-anchored (pattern start)
  (goto-char start)
  (catch 'done
    (while t
      (when (looking-at pattern) (throw 'done (lp-test-regs pattern)))
      (if (eobp) (throw 'done nil) (forward-char 1)))))

(let ((patterns '("ab\\([a-z]+\\) +\\([0-9]+\\)"
                  "ab\\([a-z]\\{1,4\\}\\) +\\([0-9]*\\)"
                  "ab\\([a-z]+\\)\\([a-z]+\\)"
                  "ab\\([^!]\\)+!" "ab\\(\\(X\\)?b\\)*"
                  "ab\\([[:alpha:]]+\\)\\( ::\\| \\)\\([[:digit:]]+\\)"
                  "ab\\([[:word:]]*\\)" "ab\\([^0-9]*\\)7"
                  "ab\\(.*?\\)!" "ab\\([a-z]+\\)?\\(x*\\)"
                  "ab\\(x*\\)x" "ab\\(x*?\\)x" "ab\\(x\\)\\1"
                  "ab\\(X\\|\\(y\\)\\)" "ab\\([\\t ]+\\)\\(xyz\\)"
                  "ab\\(x\\)\\(y\\)\\(z\\)\\( \\)\\(1\\)\\(2\\)\\(3\\)\\(4\\)"
                  "abc\\(\\)def" "ab\\(日+\\)" "a\\(b*\\)\\([a-z]\\)+"))
      (trials 0))
  (dolist (text '("abxyz 12345! abcdef abxx! abXbb abyyy! abxyz ::001"
                  "ab   xyz ab0 abcdef abyyy7 abXX! ab\\ abc abxx0"
                  "αあab日本語 abXb abxx ab7 abqz 7!! abzz 2"
                  "ab日日本あ! ab xyz1234 aba abbb xxxxxx ab七"
                  "ab!abxxab00abxyz 012345abxx7! abXbXb abXbbb"))
    (with-temp-buffer
      (insert (make-string 145 ?.) text)
      (dolist (gap '(1 8 127 140 146 151 162))
        (goto-char gap) (insert "|") (delete-char -1)
        (dolist (case-fold-search '(nil t))
          (dolist (pattern patterns)
            (dolist (point '(1 17 18 19 27 138 139 145 146 147 153 162))
              (let ((answer (save-match-data (lp-test-anchored pattern point))))
                (goto-char point)
                (set-match-data '(1 4 2 5 7 8 9 14))
                (let ((actual (when (re-search-forward pattern nil t)
                                (lp-test-regs pattern))))
                  (unless (and (equal actual answer)
                               (= (point) (if answer (cdar (last answer)) point)))
                    (error "Capture mismatch %S start %d gap %d expected %S got %S point %d"
                           pattern point gap answer actual (point))))
                (cl-incf trials))))))))
  (princ (format "Compared %d anchored and forward matches\n" trials)))

(let ((cases 0))
  (cl-labels ((norm (o)
                (cond ((hash-table-p o)
                       (let (keys)
                        (maphash (lambda (k v)
                          (cl-assert (equal v (gethash k o)))
                          (push (list (multibyte-string-p k) k (norm v)) keys)) o)
                        (list 'h (hash-table-count o) (hash-table-size o) (reverse keys))))
                      ((consp o) (cons (norm (car o)) (norm (cdr o))))
                      ((vectorp o) (vconcat (mapcar #'norm o)))
                      ((stringp o) (list (multibyte-string-p o) (string-bytes o) o))
                      (t o)))
              (parse (s options buffer)
                 (setq cases (1+ cases))
                 (condition-case err
                      (norm (if buffer (apply #'json-parse-buffer options) (apply #'json-parse-string s options)))
                    (error (list 'error err)))))
   (with-temp-buffer
     (let ((out (current-buffer)))
      (dolist (s
       (append
        '("{}" "[]" "{\"\":1,\"\":2,\"x\":3}" "{\"x\":01}" "[00]" "[123456789,98765432102,-12345678912345678,0.2,1e-3,2E+8,true,false,null]"
          "[1e888]" "{\"x\": [1,2,[3,{\"a\":\"B\"}]]}" "{\"雪\":\"👨‍👨‍👧\",\"🤝\":\"\\uD8FA\\uDCBB\"}"
          "{\"a\":\"\\b\\f\\r\\t\\n\\\\\\\"\"}" "{\"x\":\"a\nb\"}" "[{\"k\":13,\"j\":\"hello\"},{\"k\":14,\"j\":\"東京\"}]"
          "{\"a\":1,\"b\":2,\"c\":3,\"d\":4,\"b\":5,\"a\":6}" "{\"Abc\":99eX}" "[1234567890x]" "[1,2.]" "[1,]" "[\"日本語" "{\"x\": [1" "1" "15" " 17 " "[1,12,123,1234,00123]" "[] x")
        (mapcar (lambda (octets) (concat (unibyte-string 34) (apply #'unibyte-string octets) (unibyte-string 34)))
                '((225 128 128) (224 128 128) (237 160 128) (225 128) (225 192 128) (225 128 64) (225 128 128 245 128 128 128) (226 128 128 127) (255)))
        (cl-loop for i in '(1 2 3 4 5 6 7 8 9 10 12 16 64 97 256 257) collect
          (concat "{" (mapconcat (lambda (n) (format "\"key-あ%d\":%d" (mod (* n 17) 83) n)) (number-sequence 1 i) ",") "}"))))
       (dolist (opts '(nil (:object-type alist :array-type list) (:object-type plist)))
         (let ((answer (parse s opts nil)))
           (prin1 answer out)
           (with-temp-buffer
             (unless (multibyte-string-p s) (set-buffer-multibyte nil))
             (insert s)
             (dolist (gap (if (< (length s) 80) (number-sequence 1 (point-max)) (list 1 2 15 (point-max))))
               (goto-char gap) (insert "a") (delete-char -1) (goto-char 1)
               (let ((actual (parse s opts t)))
                 (prin1 (list actual (point)) out)))))))
      ;; The expected digest is from GNU Emacs 31.1.90. Include the
      ;; complete result, key order, string byte counts, errors and point.
      (cl-assert (= cases 2373))
      (cl-assert (equal (secure-hash 'sha256 out)
                        "709396f9411acd23bb8d456b812f337569a03f72ab94a8fd3d7c2abb148e1a9e"))
      (princ (format "Compared %d JSON results and buffer positions\n" cases))))))
