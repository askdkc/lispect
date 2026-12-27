; Identity table stand-in. The queue, paths and residual capacities
; are the production implementation.
(let* ((s (float-test-state)) (tag0 (node "tag")) (raw (node "untag"))
       (a (node "a")) (b (node "b")) (net (tg-new s (node "table") tag0 raw)))
  (set-at! s 8 (iv-num 12))
  (tg-edge s net tag0 a 16 0) (tg-edge s net a b 8 8)
  (tg-edge s net a raw 4 0) (tg-edge s net b raw 24 0)
  (let ((path (tg-cut s net)))
    (assert (ci-ok s))
    (assert (tg-tagged? s net path tag0))
    (assert (tg-tagged? s net path a))
    (assert (not (tg-tagged? s net path b)))
    (assert (not (tg-tagged? s net path raw)))
    (assert (= (join (at net 4) " ") "4 12 0 16 0 4 16 8"))))
