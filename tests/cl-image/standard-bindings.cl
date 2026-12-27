(dolist (fn '( adjust-array adjustable-array-p append array-dimension array-dimensions array-displacement
    array-element-type array-rank array-total-size cerror compute-restarts continue find-restart
    finish-output force-output functionp gensym get-properties invoke-restart invoke-restart-interactively
    last list* list-all-packages make-sequence make-string make-string-input-stream make-string-output-stream
    makunbound map map-into merge muffle-warning nconc nstring-capitalize nstring-downcase nstring-upcase
    package-error-package package-nicknames parse-integer parse-namestring prin1-to-string princ-to-string
    readtablep reduce rename-package replace restart-name set signal signum sort stable-sort store-value
    string string-capitalize string-downcase string-equal string-not-equal string-upcase sublis subst
    subtypep sxhash terpri type-error-datum type-error-expected-type unread-char
    elt get getf readtable-case row-major-aref subseq svref
    abort use-value make-synonym-stream synonym-stream-symbol))
  (assert (fboundp fn))
  (assert (functionp (symbol-function fn))))
(dolist (name '(do do* formatter in-package with-simple-restart with-slots with-accessors))
  (assert (macro-function name)))
(assert (= 21 (restart-case (use-value 21) (use-value (x) x))))
(assert (null (use-value 19)))
(assert (eq :ok (restart-case (abort) (abort () :ok))))
(assert (handler-case (progn (restart-bind ((abort (lambda () nil))) (abort)) nil)
          (control-error () t)))
(defvar *stream-one*)
(defvar *stream-two*)
(let* ((*stream-one* (make-string-input-stream "ab"))
       (*stream-two* (make-synonym-stream '*stream-one*))
       (alias (make-synonym-stream '*stream-two*)))
  (assert (eq (synonym-stream-symbol alias) '*stream-two*))
  (assert (input-stream-p alias))
  (assert (char= #\a (read-char alias)))
  (let ((*stream-one* (make-string-output-stream)))
    (assert (output-stream-p alias))
    (write-string "changed" alias)
    (assert (equal "changed" (get-output-stream-string *stream-one*))))
  (assert (char= #\b (read-char alias)))
  (close alias)
  (assert (open-stream-p *stream-one*)))
t
