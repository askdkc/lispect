; Rotate a vector normal by a quarter turn about Z.
(defkernel rotate-normal ((n i32 1 1048576) (normals (buffer float3)))
  (map float3)
  (grid n)
  (let* ((r (float3x3 (float3 0.0 1.0 0.0)
                      (float3 -1.0 0.0 0.0)
                      (float3 0.0 0.0 1.0))))
    (* r (load normals gid))))
