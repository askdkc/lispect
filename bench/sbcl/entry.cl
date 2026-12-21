(prin1 (list (bench-squares 5000) (bench-lists 100) (bench-gcd 2000)
             (bench-fields 2000) (bench-chars 5000) (bench-spine 1000)))
(terpri)
