; Dense column-major input. Each vertex has its own 3x3 transform.
(defkernel transform ((n i32 1 1000000)
                      (vertices (buffer float3)) (matrices (buffer float3x3)))
  (map float3)
  (grid n)
  (let* ((v (load vertices gid))
         (m (load matrices gid))
         (offset (float3 (float 1) (float 2) (float 3))))
    (+ (* m v) offset)))

