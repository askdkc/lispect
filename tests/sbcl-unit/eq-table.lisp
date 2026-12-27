; Identity table for isolated graph tests without an image hash allocator.
(defun cf-hash-value ((s node) (table node) (key node)) node
  (fold (i 0 (size table)) (v (missing))
    (if (same-node? (at (at table i) 0) key) (at (at table i) 1) v)))
(defun cf-hash-set ((s node) (table node) (key node) (v node)) node
  (push! table (two "entry" key v)) v)
