(assert (typep *saved-cycle* 'saved-slot))
(assert (eq *saved-cycle* (saved-slot-next (saved-slot-next *saved-cycle*))))
(assert (eq (saved-slot-item *saved-cycle*) (saved-slot-item (saved-slot-next *saved-cycle*))))
(assert (equal (saved-slot-item *saved-cycle*) '(1 2)))
t
