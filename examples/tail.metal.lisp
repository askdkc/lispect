; Test padding of incomplete SIMD groups by counting only active threads.
(defkernel active-count ((n i32 1 268435456)) (sum i32) (grid n)
  (ensures (= result 1))
  (if (< gid count) 1 0))
