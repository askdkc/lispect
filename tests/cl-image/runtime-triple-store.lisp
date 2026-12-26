(defun triple_store_probe ((p i64) (n i64) (o i64) (s i64)) i64
  (st p n) (st (+ p 8) o) (st (+ p 16) s) 0)
(defun triple_store_wrong_offset ((p i64) (n i64) (o i64) (s i64)) i64
  (st p n) (st (+ p 16) o) (st (+ p 8) s) 0)
(defun triple_store_wrong_value ((p i64) (n i64) (o i64) (s i64)) i64
  (st p n) (st (+ p 8) s) (st (+ p 16) o) 0)
(defun triple_store_return ((p i64) (n i64) (o i64) (s i64)) i64
  (st p n) (st (+ p 8) o) (st (+ p 16) s) p)
(defun triple_store_extra ((p i64) (n i64) (o i64) (s i64)) i64
  (st p n) (st (+ p 8) o) (st (+ p 16) s) (st p 0) 0)
