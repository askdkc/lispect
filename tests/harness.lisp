; Linked with the compiler definitions (without its main call) by make test.
; All paths and flags go through execvp as separate arguments.
(defun t-path ((name str)) str (cat3 (arg 1) "/" name))
(defun t-app () str (t-path "app with spaces"))
(defun t-args ((exe str) (args str)) node
  (let ((cmd (node exe)))
    (each (read-all args) (lambda ((x node)) unit
      (put cmd (if (= (tag x) "\"") (get x 0) (tag x)))))
    cmd))
(defun t-with ((cmd node) (s str)) node (add cmd (node s)))
(defun t-command ((args str)) node (t-args (arg 0) args))
(defun t-run ((args str) (input str)) node (run-process (t-command args) input))
(defun t-ok ((r node)) str
  (require (= (tag r) "0") (cat4 "exit " (tag r) ": " (get r 1)))
  (get r 0))
(defun t-equal ((actual str) (expected str)) unit
  (require (= actual expected) (cat4 "expected: " expected "\nreceived: " actual)))
(defun t-has ((s str) (part str)) unit
  (require (repl-contains s part) (cat4 "missing: " part "\nin: " s)))
(defun t-fail ((r node) (msg str)) str
  (require (= (tag r) "1") (cat4 "expected failure: " msg ", status " (tag r)))
  (t-has (get r 1) msg) (get r 1))
(defun t-cli ((args str) (input str)) str (t-ok (t-run args input)))
(defun t-exec ((exe str) (args str)) str (t-ok (run-process (t-args exe args) "")))
(defun t-build ((args str) (src str) (out str)) node
  (run-process (t-with (t-with (t-command args) "-o") out) src))
(defun t-write ((path str) (s str)) unit
  (t-ok (run-process (one "tee" (node path)) s)) (progn0))
(defun t-compare ((src str) (args str) (expected str)) unit
  (t-equal (t-cli (cat "run - " args) src) expected)
  (t-ok (t-build "build -" src (t-app)))
  (t-equal (t-exec (t-app) args) expected))
(defun t-find ((s str) (part str) (from i64)) i64
  (let ((i (node (decimal from))) (limit (- (bytes s) (bytes part))))
    (while (and (<= (pos i) limit)
                (or (/= (byte-at s (pos i)) (byte-at part 0))
                    (/= (slice s (pos i) (+ (pos i) (bytes part))) part)))
      (move i (+ 1 (pos i))))
    (if (<= (pos i) limit) (pos i) -1)))
(defun t-count ((s str) (part str)) i64
  (let ((i (node "0")) (count (node "0")))
    (while (>= (pos i) 0)
      (move i (t-find s part (pos i)))
      (when (>= (pos i) 0)
        (move count (+ 1 (pos count))) (move i (+ (pos i) (bytes part)))))
    (pos count)))
(defun t-change ((s str) (from str) (to str) (all bool)) str
  (let ((out (node "")) (start (node "0")) (next (node (decimal (t-find s from 0)))))
    (require (>= (pos next) 0) (cat "mutation missing: " from))
    (while (>= (pos next) 0)
      (put out (slice s (pos start) (pos next))) (put out to)
      (move start (+ (pos next) (bytes from)))
      (move next (if all (t-find s from (pos start)) -1)))
    (put out (slice s (pos start) (bytes s))) (join out "")))
(defun t-replace ((s str) (from str) (to str)) str (t-change s from to true))
(defun t-mutate ((s str) (from str) (to str)) str (t-change s from to false))
(defun t-section ((name str)) unit (print (cat "test " name)))
