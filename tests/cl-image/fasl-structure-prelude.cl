(defstruct saved-slot item next)
(defmethod make-load-form ((obj saved-slot) &optional env)
  (make-load-form-saving-slots obj :environment env))
(defstruct unsaved-slot item)
t
