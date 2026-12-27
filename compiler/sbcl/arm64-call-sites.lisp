; The standalone inspector runs outside the private CL runtime.
(defun sf-read-octets ((s node) (path str)) node
  (let* ((cmd (add (add (two "/usr/bin/od" (node "-An") (node "-v")) (node "-tx1")) (node path)))
         (out (node "binary")) (octets (fold (i 0 256) (v (node "")) (add v (iv-num i)))))
    (let* ((reply (run-process cmd "")) (raw (get reply 0)))
      (unless (= (tag reply) "0") (ci-error s "file-error" path) (progn0))
      (fold (i 0 (bytes raw)) (next 0)
        (if (or (< i next) (<= (byte-at raw i) 32)) next
          (let ((c (+ (* 16 (ca-byte (byte-at raw i))) (ca-byte (byte-at raw (+ i 1))))))
            (push! out (at octets c)) (+ i 2))))
      out)))
(defun sb-fasl-digest-raw ((data node) (start i64)) str
  (let ((payload (node "octets")))
    (fold (i start (size data)) (k 0) (push! payload (at data i)) k)
    (let* ((hex (sf-hex-octets (node "state") payload))
           (reply (run-process (two "/usr/bin/shasum" (node "-a") (node "256")) hex))
           (raw (get reply 0)))
      (if (and (= (tag reply) "0") (>= (bytes raw) 64)) (slice raw 0 64) ""))))
; Inspect the sealed host cache without executing it. A quoted name, a
; retained source form and an intrinsic do not indicate a stale CALL.
(defun ap-read-cache ((path str)) node
  (let ((s (fold (i 0 19) (v (node "state")) (add v (node "")))))
    (push! s (ca-alphabet))
    (let* ((raw (sf-read-octets s path))
           (payload (if (ci-ok s) (fo-unseal s raw) (ci-nil)))
           (data (if (ci-ok s) (fo-read-file-payload s payload) (ci-nil)))
           (table (if (ci-ok s) (fo-read-graph s (at data 1)) (ci-nil))))
      (require (ci-ok s) (cat "invalid host cache " path))
      (each table (lambda ((r node)) unit
        (when (fo-edge-record? r) (require (fo-valid-edges? r (size table)) "bad checkpoint reference"))))
      table)))
(defun ap-raw? ((row node) (op str)) bool
  (and (= (tag row) "raw") (> (size row) 0) (= (get row 0) op)))
(defun ap-edge ((table node) (row node) (slot i64)) node
  (require (> (size row) slot) "missing checkpoint field")
  (at table (pos (at row slot))))
(defun ap-function-pool ((table node) (r node)) node
  (cond ((ap-raw? r "compiled-entry") (ap-edge table r 3))
        ((ap-raw? r "defun")
         (let* ((template (ap-edge table r 2)) (body (ap-edge table template 2)))
           (require (and (ap-raw? template "runtime-template") (ap-raw? body "unit"))
                    "invalid function template")
           (ap-edge table body 2)))
        (else (missing))))
(defun ap-macro-calls ((table node) (operators node)) node
  (let ((sites (node "sites")))
    (fold (i 0 (size table)) (k 0)
      (let ((row (at table i)))
        (when (ap-raw? row "call")
          (let ((sym (ap-edge table row 1)))
            (when (and (= (tag sym) "symbol") (= (size sym) 3)
                       (= (get sym 0) "common-lisp") (found (lookup operators (get sym 2))))
              (push! sites (one (decimal i) (at sym 2))))))) k)
    sites))
(defun ap-report-calls ((file str) (table node) (sites node)) unit
  (let ((seen (node "seen")))
    (each table (lambda ((row node)) unit
      (let ((pool (ap-function-pool table row)))
        (when (found pool)
          (require (ap-raw? pool "args") "invalid function pool")
          (let ((name (ap-edge table row 1)) (matches (node "matches")))
            (when (= (tag name) "symbol")
              (each sites (lambda ((site node)) unit
                (when (found (lookup pool (tag site)))
                  (push! seen (node (tag site)))
                  (put matches (cat3 (get site 0) "@" (tag site))))))
              (when (> (size matches) 0)
                (print (cat3 "; " (get name 2) (cat " " (join matches " "))))
                (print (cat4 "(" file " " (cat4 (get name 0) " " (lower (get name 1)) ")"))))))))))
    (each sites (lambda ((site node)) unit
      (unless (found (lookup seen (tag site)))
        (require false (cat4 "unresolved call " file " " (cat3 (get site 0) "@" (tag site)))))))))
; A byte search only selects candidates. Names in the graph and the
; owning native pool determine whether a source refresh is required.
(defun ap-cache-mentions? ((path str) (operators node)) bool
  (let ((cmd (two "/usr/bin/grep" (node "-aFq") (node "-i"))))
    (each operators (lambda ((op node)) unit (put cmd "-e") (push! cmd op)))
    (put cmd path)
    (let ((reply (run-process cmd "")))
      (require (ci-has " 0 1 " (tag reply)) (cat "cannot search " path))
      (= (tag reply) "0"))))
(let ((order (read-all (read-file (arg 1))))
      (operators (read-all (arg 2))) (todo (node "paths")))
  (fold (i 3 (argc)) (k 0) (put todo (arg i)) k)
  (require (> (size operators) 0) "missing operator names")
  (let ((done (node "paths")))
    (each order (lambda ((row node)) unit
      (let ((source (get (at row 3) 0)))
        (when (and (= (get row 1) "1") (or (= (size todo) 0) (found (lookup todo source))))
          (let ((path (cat3 (arg 0) "/" (get (at row 4) 0))))
            (push! done (node source))
            (if (= (arg 2) "--list-host-objects") (print path)
              (when (or (> (size todo) 0) (ap-cache-mentions? path operators))
                (let* ((table (ap-read-cache path)) (sites (ap-macro-calls table operators)))
                  (when (> (size sites) 0) (ap-report-calls source table sites))))))))))
    (require (and (> (size done) 0) (or (= (size todo) 0) (= (size done) (size todo))))
             "expected distinct host source paths")))
