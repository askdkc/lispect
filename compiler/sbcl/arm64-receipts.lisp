; DIRECT-OK is printed only after an upstream source LOAD or an
; upstream HOST-CLOAD-STEM has returned. LOAD trace lines alone do
; not prove completion, and the same source can occur in many retries.
(defun ap-proof-read ((proofs node) (file str) (image str)) unit
  (let ((pending (node "")) (kind (node "load")))
    (each (split-lines (read-file file)) (lambda ((line node)) unit
      (let ((text0 (tag line)))
        (when (or (begins text0 "DIRECT-BEGIN ") (begins text0 "DIRECT-COMPILE ")
                  (begins text0 "DIRECT-OK ") (begins text0 "RECHECK-OK "))
          (let* ((row (read-all text0)) (op (get row 0)) (source (get row (- (size row) 1))))
            (cond ((= op "direct-begin") (set-tag! pending source) (set-tag! kind "load"))
                  ((= op "direct-compile")
                   (require (= (tag pending) source) (cat "compile without source " source))
                   (set-tag! kind "compile-file+load"))
                  (else
                   (require (or (= op "recheck-ok") (= (tag pending) source)) (cat "no matching source " source))
                   (push! proofs (two source (node (if (= op "recheck-ok") "load" (tag kind))) (node image)))
                   (set-tag! pending ""))))))))))
; Workers may finish out of order. Match a published object to its
; exact stem and the exit status of the publishing PID in this attempt.
(defun ap-publication ((targets node) (pending node) (txt str)) unit
  (let ((row (read-all txt)))
    (require (and (= (size row) 4) (integer? (get row 1)) (> (pos (at row 1)) 0)
                  (= (get row 2) "\"") (= (get row 3) "\"")) "invalid XC publication")
    (let ((key (get row 1)) (source (get (at row 2) 0)) (object (get (at row 3) 0)))
      (require (not (found (lookup pending key))) "duplicate live XC worker")
      (each targets (lambda ((target node)) unit
        (when (and (= (get (at target 3) 0) source) (= (get (at target 4) 0) object))
          (push! pending (one key (at target 2))))))
      (require (found (lookup pending key)) (cat "unexpected XC publication " source)))))
(defun ap-reap ((pending node) (proofs node) (image str) (txt str)) unit
  (let ((row (read-all (slice txt 2 (bytes txt)))))
    (when (and (= (size row) 5) (= (get row 2) "exit") (= (get row 3) "status"))
      (let ((worker (lookup pending (get row 1))))
        (when (found worker)
          (when (= (get row 4) "0") (push! proofs (one (get worker 0) (node image))))
          (set-tag! worker ""))))))
; The serial loop in src/cold/compile-cold-sbcl.lisp prints its elapsed
; time after TARGET-COMPILE-STEM returns. Require the matching ordinal
; and final OPEN path too. A -tmp file and a retry prompt are not proof.
(defun ap-target-proofs ((order node) (file str) (image str) (proofs node)) unit
  (let ((targets (node "targets")) (active (node "")) (opened (node "")) (pending (node "workers")))
    (each order (lambda ((row node)) unit
      (when (= (get row 1) "2") (push! targets row))))
    (each (split-lines (read-file file)) (lambda ((line node)) unit
      (let* ((txt (tag line)) (n (bytes txt)))
        (cond
          ((begins txt "XC-PUBLISHED ") (ap-publication targets pending txt))
          ((begins txt "; Subprocess ") (ap-reap pending proofs image txt))
          ((and (>= n 10) (begins txt "[") (= (slice txt 4 10) (cat3 "/" (decimal (size targets)) "] ")))
           (let ((id (read-all (slice txt 1 4))))
             (require (and (= (size id) 1) (integer? (get id 0)) (> (pos (at id 0)) 0)
                           (<= (pos (at id 0)) (size targets))) "invalid target ordinal")
             (set-tag! active (get id 0)) (set-tag! opened "")))
          ((and (found active) (begins txt "OPEN output "))
           (let* ((row (at targets (- (pos active) 1))) (obj (get (at row 4) 0))
                  (start (- n (bytes obj))))
             (when (and (>= start 12) (or (= start 12) (= (byte-at txt (- start 1)) 47))
                        (= (slice txt start n) obj))
               (set-tag! opened (tag active)))))
          ((and (found active) (begins txt " (") (> n 7) (= (slice txt (- n 5) n) " sec)"))
           (when (= (tag opened) (tag active))
             (push! proofs (one (tag active) (node image))))
           (set-tag! active "") (set-tag! opened ""))
          ((begins txt "Attempt failed.")
           (set-tag! opened "")
           (each pending (lambda ((worker node)) unit (set-tag! worker ""))))
          (else (progn0))))))))
(defun ap-proof-report ((order node) (proofs node) (outputs node)) unit
  (let ((done (node "done")))
    (print "phase-order\tsource\tdirect-entry\timage-sha256")
    (each order (lambda ((row node)) unit
      (let* ((source (get (at row 3) 0)) (host (= (get row 1) "1"))
             (item (if host (lookup proofs source) (lookup outputs (get row 2)))))
        (when (found item)
          (when host (put done source))
          (let ((kind (if host (at item 0) (node "target-compile-stem")))
                (hash (at item (if host 1 0))))
            (print (join (add (add (two "proof" (at row 2) (node source)) kind) hash) "\t")))))))
    (each proofs (lambda ((p node)) unit
      (require (found (lookup done (tag p))) (cat "receipt outside ARM64 host order: " (tag p)))))))
(let ((proofs (node "proofs")) (outputs (node "outputs")) (order (read-all (read-file (arg 0)))))
  (require (and (> (argc) 2) (= (rem (argc) 2) 1)) "usage: order (image-sha256 log)...")
  (fold (i 0 (/ (argc) 2)) (k 0)
    (let ((hash (arg (+ 1 (* i 2)))) (file (arg (+ 2 (* i 2)))))
      (require (= (bytes hash) 64) "expected a SHA-256 image identifier")
      (ap-proof-read proofs file hash)
      (ap-target-proofs order file hash outputs)) k)
  (ap-proof-report order proofs outputs))
