; BEGIN VALIDATION
; The reviewed source and the test manifest are independent inputs. Compare
; reader trees, so whitespace, comments and case on symbols are immaterial.
(defun va-quote ((s str)) str
  (let ((parts (node "")))
    (fold (i 0 (bytes s)) (n 0)
      (let ((b (byte-at s i)) (hex "0123456789abcdef"))
        (if (< b 32)
          (put parts (cat3 "\\u00" (slice hex (/ b 16) (+ 1 (/ b 16)))
                                     (slice hex (rem b 16) (+ 1 (rem b 16)))))
          (put parts (cond ((= b 34) "\\\"") ((= b 92) "\\\\") (else (slice s i (+ i 1))))))) 0)
    (cat3 "\"" (join parts "") "\"")))
(defun va-bool ((ok bool)) str (if ok "true" "false"))
(defun va-event ((events node) (id str) (kind str) (ok bool) (fields str)) unit
  (unless ok (set-tag! events "failed"))
  (put events (cat4 (cat3 "{\"id\":" (va-quote id) ",\"kind\":") (va-quote kind)
                    (cat ",\"passed\":" (va-bool ok)) (cat fields "}"))))
(defun va-ok ((p node)) bool (= (tag p) "0"))
(defun va-result ((p node)) str
  (cat4 (cat ",\"exit\":" (tag p)) (cat ",\"stdout\":" (va-quote (get p 0)))
        ",\"stderr\":" (va-quote (get p 1))))
(defun va-text ((cmd node) (input str)) str
  (let ((p (run-process cmd input)))
    (require (va-ok p) (cat3 "E_VALIDATION: failed to run " (tag cmd) (cat " " (get p 1))))
    (get p 0)))
(defun va-hash ((path str) (input str)) str
  (let ((cmd (two "shasum" (node "-a") (node "256"))))
    (when (/= path "") (put cmd path))
    (slice (va-text cmd input) 0 64)))
(defun va-rules-in ((x node) (owner str) (rules node)) unit
  (when (group? x)
    (let ((op (head x)))
      (cond ((or (= op "defthm") (= op "defmacro"))
             (require (> (size x) 1) "E_VALIDATION: missing definition name")
             (push! rules (one (cat3 op "/" (get x 1)) x)))
            ((= op "defun")
             (require (> (size x) 4) "E_VALIDATION: incomplete function")
             ; Pin the signature and entry domain, including an absent requires.
             (let ((sig (fold (i 0 4) (v (node "(")) (add v (at x i)))))
               (fold (i 4 (size x)) (active true)
                 (let ((op (head (at x i))))
                   (when (and active (= op "requires")) (push! sig (at x i)))
                   (and active (clause? op))))
               (push! rules (one (cat "signature/" (get x 1)) sig)))
             (fold (i 4 (size x)) (n 0) (va-rules-in (at x i) (get x 1) rules) 0) (progn0))
            ((or (clause? op) (= op "assert") (= op "invariant"))
             (push! rules (one (cat3 owner "/" op) x)))
            ((= op "quote") (progn0))
            (else (each x (lambda ((child node)) unit (va-rules-in child owner rules))))))))
(defun va-rules ((forms node)) node
  (let ((out (node "")))
    (each forms (lambda ((x node)) unit (va-rules-in x "<script>" out))) out))
(defun va-preserve ((old node) (current node) (events node)) unit
  (let ((used (node "")))
    (each old (lambda ((r node)) unit
      (let* ((expected (repl-text (at r 0))) (match (node "")))
        (each current (lambda ((v node)) unit
          (when (and (not (found match)) (= (tag r) (tag v))
                     (= expected (repl-text (at v 0)))
                     (not (fold (i 0 (size used)) (seen false) (or seen (same-node? (at used i) v)))))
            (push! used v) (set-tag! match "yes"))))
        (va-event events (tag r) "preserved" (found match) (cat ",\"expected\":" (va-quote expected))))))))
; Keep execution examples separate from theorem names. Every manifest must
; specify both. A check without an executable observation cannot complete.
(defun va-manifest ((rows node)) unit
  (let ((seen (node "")) (has-rule (node "")) (has-case (node "")))
    (each rows (lambda ((row node)) unit
      (require (and (group? row) (>= (size row) 2) (= (size (at row 1)) 0) (/= (get row 1) "")
                    (not (found (lookup seen (get row 1)))))
               "E_VALIDATION: missing or duplicate requirement id")
      (put seen (get row 1))
      (cond ((= (head row) "theorem") (arity row 1) (set-tag! has-rule "yes"))
            ((= (head row) "case")
             (arity row 3)
             (require (and (group? (at row 2)) (= (get row 3) "\""))
                      "E_VALIDATION: expected (case id (\"arg\" ...) \"stdout\")")
             (each (at row 2) (lambda ((s node)) unit
               (require (= (tag s) "\"") "E_VALIDATION: case arguments must be strings")))
             (set-tag! has-case "yes"))
            ((= (head row) "mutant")
             (arity row 4)
             (require (and (= (size (at row 2)) 0) (= (size (at row 4)) 0))
                      "E_VALIDATION: expected (mutant id function body theorem)"))
            (else (error "E_VALIDATION: unknown requirement")))))
    (require (and (found has-case) (found has-rule))
             "E_VALIDATION: need at least one theorem and one executable case")))
(defun va-mutated ((forms node) (row node)) str
  (let ((out (node "(")) (changed (node "")))
    (each forms (lambda ((x node)) unit
      (if (and (= (head x) "defun") (= (get x 1) (get row 2)))
        (let ((fn (node "(")) (i (node "0")))
          (while (and (< (pos i) (size x)) (or (< (pos i) 4) (clause? (head (at x (pos i))))))
            (push! fn (at x (pos i))) (move i (+ 1 (pos i))))
          (push! fn (at row 3)) (push! out fn) (set-tag! changed "yes"))
        (push! out x))))
    (if (found changed) (repl-source out) "")))
(defun va-mutation ((forms node) (row node) (events node)) unit
  (let* ((src (va-mutated forms row)) (expected (cat3 "E_PROOF: " (get row 4) ": theorem"))
         (p (if (= src "") (two "1" (node "") (node "unknown mutant function"))
              (run-process (two "" (node "verify") (node "-")) src))))
    (va-event events (get row 1) "mutant"
      (and (not (va-ok p)) (repl-contains (get p 1) expected))
      (cat (cat ",\"expected\":" (va-quote expected)) (va-result p)))))
(defun va-case ((row node) (exe str) (kind str) (events node)) unit
  (let ((cmd (two "timeout" (node "10") (node exe))) (args (node "")))
    (each (at row 2) (lambda ((s node)) unit (put cmd (get s 0)) (put args (va-quote (get s 0)))))
    (let ((p (run-process cmd "")) (wanted (reason-field row 3)))
      (va-event events (get row 1) kind (and (va-ok p) (= (get p 0) wanted) (= (get p 1) ""))
        (cat4 (cat3 ",\"args\":[" (join args ",") "]") ",\"expected\":" (va-quote wanted) (va-result p))))))
(defun va-test ((src str) (rows node) (ref bool) (events node)) unit
  (let* ((dir (repl-trim (va-text (two "mktemp" (node "-d") (node "/tmp/lispect.XXXXXXXX")) "")))
         (exe (cat dir "/app")) (cmd (two "" (node "--json") (node "build"))))
    (require (and (begins dir "/tmp/lispect.") (> (bytes dir) 13)) "E_VALIDATION: staging failed")
    (put cmd "--verified") (when ref (put cmd "--arm64-reference"))
    (put cmd "-") (put cmd "-o") (put cmd exe)
    (let ((p (run-process cmd src)))
      (va-event events (if ref "reference" "native") "verified-build" (va-ok p)
        (cat (va-result p) (if (va-ok p) (cat ",\"sha256\":" (va-quote (va-hash exe ""))) "")))
      (when (va-ok p)
        (each rows (lambda ((row node)) unit
          (when (= (head row) "case") (va-case row exe (if ref "reference-case" "case") events))))))
    (va-text (two "rm" (node "-f") (node exe)) "")
    (va-text (one "rmdir" (node dir)) "") (progn0)))
(defun va-git ((rev str) (path str)) str
  (require (and (/= path "") (not (begins path "/")) (not (begins rev "-"))
                (not (repl-contains rev ":"))) "E_VALIDATION: use a revision and repository-relative paths")
  (va-text (two "git" (node "show") (node (cat3 rev ":" path))) ""))
(defun va-run ((src str) (base str) (spec str) (ref bool) (json bool)) unit
  (let* ((forms (read-all src)) (rules (va-rules forms)) (rows (read-all spec))
         (events (node "")) (old (va-rules (read-all base))))
    (va-manifest rows)
    (va-preserve old rules events)
    (each rows (lambda ((row node)) unit
      (when (= (head row) "theorem")
        (let ((key (cat "defthm/" (get row 1))))
          (va-event events (get row 1) "required-theorem"
            (and (found (lookup old key)) (found (lookup rules key))) "")))))
    (let ((preserved (not (found events))))
      (when preserved
        (va-test src rows false events)
        (unless (found events)
          (when ref (va-test src rows true events))
          (each rows (lambda ((row node)) unit
            (when (= (head row) "mutant") (va-mutation forms row events))))))
      (let ((ok (not (found events))))
        (if json
          (print (cat4 (cat3 "{\"complete\":" (va-bool ok) ",\"scope\":\"manifest\"")
                  (cat ",\"specification_preserved\":" (va-bool preserved))
                  (cat3 ",\"source_sha256\":" (va-quote (va-hash "" src))
                        (cat ",\"baseline_sha256\":" (va-quote (va-hash "" base))))
                  (cat4 ",\"requirements_sha256\":" (va-quote (va-hash "" spec))
                        (cat ",\"checks\":[" (join events ",")) "]}")))
          (progn (each events (lambda ((event node)) unit (print (tag event))))
                 (print (if ok "All declared requirements passed." "Validation incomplete."))))
        (require ok "E_VALIDATION: required checks failed or incomplete")))))
(defun va-help () unit
  (print "lispect [--json] validate (--baseline REV | --baseline-file FILE) --requirements FILE [--reference] SOURCE")
  (print "Use repository-relative paths with REV. File mode needs an independently trusted manifest.")
  (print "Manifest: (theorem name) (case id (\"arg\") \"expected\\n\") (mutant id function body theorem)"))
(defun va-command ((start i64) (json bool)) unit
  (let ((i (node (decimal start))) (src (node "")) (base (node "")) (spec (node ""))
        (git (node "")) (ref (node "")) (machine (node (if json "yes" ""))))
    (while (< (pos i) (argc))
      (let ((flag (arg (pos i))))
        (move i (+ 1 (pos i)))
        (cond ((= flag "--json") (set-tag! machine "yes"))
              ((= flag "--reference") (set-tag! ref "yes"))
              ((or (= flag "--baseline") (= flag "--baseline-file") (= flag "--requirements"))
               (let ((field (share (if (= flag "--requirements") spec base))))
                 (require (and (not (found field)) (< (pos i) (argc)) (/= (arg (pos i)) ""))
                          "E_USAGE: expected a single value per validation option")
                 (when (= flag "--baseline") (set-tag! git "yes"))
                 (set-tag! field (arg (pos i))) (move i (+ 1 (pos i)))))
              (else (require (and (not (found src)) (not (begins flag "-"))) "E_USAGE: expected one SOURCE")
                    (set-tag! src flag)))))
    (require (and (found src) (found base) (found spec)) "E_USAGE: see lispect validate --help")
    (let ((manifest (read-file (tag spec))))
      (when (found git)
        (require (= manifest (va-git (tag base) (tag spec))) "E_VALIDATION: requirements changed from baseline"))
      (va-run (read-file (tag src))
        (if (found git) (va-git (tag base) (tag src)) (read-file (tag base)))
        manifest (found ref) (found machine)))))
; END VALIDATION
