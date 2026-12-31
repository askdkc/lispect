; The Unicode generator is part of the input checkout. Feed it exactly
; one decoded UnicodeData stream and share the parsed character table
; across properties instead of launching one editor for each property.
(defun eb-unidata ((source0 str)) str
  (let ((out (node "")))
    (each (split-lines source0) (lambda ((row node)) unit
      (let ((fields (eb-split (tag row) 59)))
        (require (= (size fields) 15) "Malformed UnicodeData record")
        (put out (cat4 "(#x" (get fields 0) " \""
                  (cat (join (eb-sub fields 1 15) "\" \"") "\")"))))))
    (eb-text out)))
(defun eb-generator ((env node)) node
  (let ((cmd (eb-loader env)))
    (eb-eval cmd "(setq data-directory (expand-file-name \"../../etc/\") source-directory (expand-file-name \"../../\"))")
    cmd))
(defun eb-unicode ((env node)) unit
  (let* ((src (eb-in env "source" "admin/unidata")) (dir (eb-in env "work" "admin/unidata"))
         (inputs (eb-words "UnicodeData.txt BidiMirroring.txt BidiBrackets.txt SpecialCasing.txt Scripts.txt
           ScriptExtensions.txt PropertyValueAliases.txt confusables.txt IdnaMappingTable.txt emoji-test.txt
           unidata-gen.el copyright.html")))
    (eb-log "Generating Unicode tables")
    (eb-mkdir dir)
    (each inputs (lambda ((x node)) unit (eb-sync (eb-path src (tag x)) (eb-path dir (tag x)))))
    (eb-cd dir)
    (eb-save (eb-path dir "unidata.txt") (eb-unidata (read-file "UnicodeData.txt")))
    (unless (eb-file "unidata-gen.elc")
     (let ((cmd (eb-generator env)))
      (put cmd "-l") (put cmd "bytecomp")
      (eb-eval cmd "(setq byte-compile-dynamic-docstrings nil)")
      (eb-all cmd (eb-words "-f batch-byte-compile unidata-gen.el"))
      (eb-logged cmd (eb-in env "logs" "unicode-compile"))))
    ; The emoji labels are derived from emoji-test.txt independently
    ; of the character properties. Both workers use the generator dump.
    (let ((jobs (node "")) (cmd (eb-generator env)) (emoji (eb-generator env)))
      (eb-all cmd (eb-words "-L . -l unidata-gen"))
      (eb-eval cmd "(let ((dir \"../../lisp/international/\") (gc-cons-threshold 64000000)) (dolist (row unidata-file-alist) (unidata-gen-file (concat dir (car row)) default-directory (expand-file-name \"unidata.txt\"))) (unidata-gen-charprop (concat dir \"charprop.el\")) (unidata-gen-scripts (concat dir \"uni-scripts.el\")) (unidata-gen-confusable (concat dir \"uni-confusable.el\")) (unidata-gen-idna-mapping (concat dir \"idna-mapping.el\")))")
      (eb-all emoji (eb-words "-l emoji.el -f emoji--generate-file ../../lisp/international/emoji-labels.el"))
      (eb-enqueue env jobs "unicode" cmd)
      (eb-enqueue env jobs "emoji" emoji)
      (eb-batch env jobs))
    (eb-cd (eb-val env "root"))))
