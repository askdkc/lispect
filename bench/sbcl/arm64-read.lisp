; Append to the private CL image instead of CP-MAIN. Read only the
; configured host objects. Do not link their code or execute any forms.
(let ((s (ci-image)))
  (cf-init s)
  (print "file\tobjects\tread-ns\tverify-and-header-ns\tgraph-ns")
  (fold (i 0 (argc)) (unused 0)
    (let* ((path (arg i)) (start (sb-clock-raw 1))
           (raw (sf-read-octets s path)) (loaded (sb-clock-raw 1))
           (payload (if (ci-ok s) (fo-unseal s raw) (ci-nil)))
           (data (if (ci-ok s) (fo-read-file-payload s payload) (ci-nil)))
           (verified (sb-clock-raw 1))
           (table (if (ci-ok s) (fo-read-graph s (at data 1)) (ci-nil)))
           (finished (sb-clock-raw 1)))
      (require (ci-ok s) (cat "invalid host object " path))
      (print (cat3 path "\t" (cat3 (decimal (size table)) "\t"
              (cat3 (decimal (- loaded start)) "\t"
                (cat3 (decimal (- verified loaded)) "\t" (decimal (- finished verified)))))))) unused))
