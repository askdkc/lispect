; Verify this protocol for any successful read. Verification never opens a file.
(defun copy-source ((path str)) unit
  (requires (/= path ""))
  (let ((text (read-file path)))
    (write text)))

(defun emit-return ((slot str)) unit
  (emits (cat "return " (cat slot ";\n")))
  (write "return ")
  (print (cat slot ";")))

(defun compile-output ((src str) (dest str) (code str)) unit
  (requires (and (/= code "") (/= src "") (/= dest "") (/= src dest)))
  (unsafe (native-build code src dest)))

(emit-return "result")
