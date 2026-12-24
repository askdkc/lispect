(assert (and (cn-word32? (iv-num -2147483648) true) (cn-word32? (iv-num 4294967295) false)
             (not (cn-word32? (iv-num 2147483648) true)) (not (cn-word32? (iv-num -1) false))))
(assert (= (tag (iv-num (cn-float-bits (cn-make-float "double" (cn-join-words -2147483648 0))))) "-9223372036854775808"))
