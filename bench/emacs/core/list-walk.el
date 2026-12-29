;;; -*- lexical-binding: t; -*-
;; Traverse two million cons cells per sample through the actual subrs.
;; A missing key forces a complete search. Keep setup and GC out of timing.
(let ((xs (make-list 100000 'x)) (gc-cons-threshold most-positive-fixnum))
  (dolist (name '(safe-length proper-list-p memq assq rassq length length< length> length=))
    (let* ((fn (symbol-function name))
           (counting (memq name '(safe-length proper-list-p length)))
           (args (cond (counting (list xs))
                       ((memq name '(length< length> length=)) (list xs 100000))
                       (t (list 'not-here xs))))
           (samples nil))
      (dotimes (_ 5)
        (unless (equal (apply fn args) (cond (counting 100000) ((eq name 'length=) t)))
          (error "Wrong traversal result from %s" name)))
      (dotimes (_ 21)
        (let ((t0 (current-time)))
          (dotimes (_ 20) (apply fn args))
          (push (* 1000 (float-time (time-subtract (current-time) t0))) samples)))
      (princ (format "%s %.4f\n" name (nth 10 (sort samples #'<)))))))
