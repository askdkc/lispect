; Private partial Genesis sessions only. Use DEFINE-THREAD-LOCAL's
; compile-time effects without changing the host's special bindings.
; SBCL src/code/{globals,late-globaldb}.lisp. See COPYING and CREDITS.
(in-package "SB-COLD")
(let ((*readtable* *xc-readtable*)) (load "obj/lispect/tls-host.cl"))

(defun lispect-tls-forms (source)
  (with-open-file (s source)
    (let ((*package* *package*) (*readtable* *xc-readtable*) (end (gensym)) result)
      (loop for form = (read s nil end) until (eq form end)
            when (consp form) do
            (case (car form)
              (in-package (setf *package* (find-package (second form))))
              (sb-impl:define-thread-local (push form result))))
      (nreverse result))))

(defun lispect-register-tls (form)
  (let* ((expansion (macroexpand-1 form))
         (phase (find-if (lambda (x)
                           (and (consp x) (eq (car x) 'eval-when)
                                (member :compile-toplevel (second x))))
                         (cdr expansion))))
    (assert (and (eq (car expansion) 'locally)
                 (eq (car (third phase)) 'sb-impl::%define-thread-local)))
    (funcall (compile nil `(lambda () ,@(cddr phase))))))

(defun lispect-tls-snapshot (forms)
  (let ((sb-thread::*thread-local-specials* (list :not-final))
        (saved nil))
    (declare (special sb-thread::*thread-local-specials*))
    (unwind-protect
         (progn
           (dolist (form forms)
             (dolist (key '(:wired-tls :always-bound))
               (let ((sym (second form)))
                 (push (list* key sym (multiple-value-list (sb-int:info :variable key sym)))
                       saved)))
             (lispect-register-tls form))
           (mapcar (lambda (x)
                     (let ((index (sb-int:info :variable :wired-tls (car x))))
                       (assert (and (integerp index) (plusp index)))
                       (cons index (car x))))
                   (cdr sb-thread::*thread-local-specials*)))
      (dolist (entry saved)
        (destructuring-bind (key symbol value present) entry
          (if present
              (setf (sb-int:info :variable key symbol) value)
              (sb-impl::clear-info :variable key symbol)))))))
