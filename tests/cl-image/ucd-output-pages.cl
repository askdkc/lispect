(defstruct ucd misc decomp)
(defparameter *ucd-entries* (make-hash-table))
(dotimes (cp 768)
  (setf (gethash cp *ucd-entries*)
        (make-ucd :misc (if (< cp 256) 12 (if (< cp 512) 15 (mod cp 13)))
                  :decomp (if (= cp 260) 256 0))))
(defmacro with-output-dat-file ((stream name) &body body)
  `(with-open-file (,stream (concatenate 'string ,name ".dat") :direction :output :element-type '(unsigned-byte 8) :if-exists :supersede) ,@body))

(with-output-dat-file (high "ucdhigh")
  (with-output-dat-file (low "ucdlow")
    (assert (= (lispect:ucd-output-pages 767 *ucd-entries* high low) 2))))
t
