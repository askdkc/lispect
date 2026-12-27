; The IR1 translator dispatches through FUNCALL beneath CATCH and
; MULTIPLE-VALUE-BIND. Each invocation has its own special binding.
(defvar *scope-count* 0)
(defvar *scope-level* 0)
(defun scope-leaf (mode)
  (if mode (throw 'scope-51 (values *scope-level* :escape)) (values *scope-level* :done)))
(defun scope-name (i) (intern (format nil "SCOPE-~D" i)))
(dotimes (i 112)
  (let ((name (scope-name (1+ i)))
        (next (if (zerop i) 'scope-leaf (scope-name i))))
    (compile name
      `(lambda (mode)
         (catch ',name
           (multiple-value-bind (*scope-level* fn)
               (values (1+ *scope-level*) #',next)
             (incf *scope-count*)
             (multiple-value-prog1 (funcall fn mode)
               (incf *scope-count*))))))))
(assert (equal (multiple-value-list (scope-112 nil)) '(112 :done)))
(assert (= *scope-count* 224))
(assert (equal (multiple-value-list (scope-112 t)) '(112 :escape)))
(assert (= *scope-count* (+ 224 112 61)))
(assert (zerop *scope-level*))
