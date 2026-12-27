; Compare raw SBCL float bits, keeping the seed and call order fixed.
(let ((s (float-test-state)) (r (mt-seed 5489)))
  (assert (= (cn-float-bits (mt-float s r (cn-make-float "single" 1065353216))) 1059136374))
  (assert (= (cn-float-bits (mt-float s r (cn-make-double 1072693248 0))) 4598552694012505016))
  (assert (= (cn-float-bits (mt-float s r (cn-make-float "single" 1067869798))) 1063189328))
  (assert (= (cn-float-bits (mt-float s r (cn-make-double 1076461568 0))) 4614474124049331246))
  (assert (ci-ok s)))
