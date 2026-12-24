;; The selector values and order are SBCL-specific ABI details.
(prin1 (mapcar #'symbol-name lambda-list-keywords))
(terpri)
(prin1 internal-time-units-per-second)
(terpri)
(dolist (op (list boole-clr boole-set boole-1 boole-2 boole-c1 boole-c2
                  boole-and boole-ior boole-xor boole-eqv boole-nand boole-nor
                  boole-andc1 boole-andc2 boole-orc1 boole-orc2))
  (prin1 (list op (boole op 10 6) (boole op -12345678912345678910 45678987654321)))
  (terpri))
(assert (handler-case (progn (boole 16 0 0) nil) (type-error () t)))
(assert (handler-case (progn (boole boole-clr nil 0) nil) (type-error () t)))
t
