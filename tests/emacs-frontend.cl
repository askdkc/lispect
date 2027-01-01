;;; Source-only regression check. Run from the repository root with
;;; sbcl --script tests/emacs-frontend.cl /path/to/emacs/src
;;; Evaluate the actual Lispect adapter, capability checks and lowering
;;; in memory. The optional --project check also calls lispect check on stdin.
(defpackage :frontend-test (:use :cl) (:shadow :require :get :number))
(in-package :frontend-test)
(setf *read-eval* nil)

;; Minimal host primitives. Treat UTF-8 input as octets for byte offsets.
(defun read-file (path)
  (with-open-file (s path :external-format :latin-1)
    (let ((text (make-string (file-length s))))
      (assert (= (read-sequence text s) (length text))) text)))
(defstruct (tree (:copier nil) (:constructor node (tag)) (:conc-name nil))
  tag (children (make-array 0 :adjustable t :fill-pointer 0)))
(defun size (x) (length (children x)))
(defun at (x i) (elt (children x) i))
(defun set-at! (x i v) (setf (elt (children x) i) v))
(defun set-tag! (x s) (setf (tag x) s))
(defun push! (x v) (vector-push-extend v (children x)))
(defun join (x sep)
  (with-output-to-string (out)
    (loop for v across (children x) for i from 0 do
      (unless (zerop i) (write-string sep out)) (write-string (tag v) out))))
(defun cat (a b) (concatenate 'string a b))
(defun bytes (s) (length s))
(defun byte-at (s i) (char-code (char s i)))
(defun slice (s i j) (subseq s i j))
(defun lower (s) (string-downcase s))
(defun decimal (n) (write-to-string n))
(defun shl (n bits) (ash n bits))
(defun integer? (s)
  (let ((start (if (eql (position #\- s) 0) 1 0)))
    (and (< start (length s)) (loop for i from start below (length s) always (digit-char-p (char s i))))))
(defun same-node? (a b) (eq a b))
(defun share (x) x)
(defun argc () 1)
(defun arg (i) (assert (zerop i)) "adapt")
(defvar *output* nil)
(defun collect-text (text) (push text *output*))
(defun collect-line (line) (collect-text (cat line (string #\Newline))))

;; Drop annotations only from the compiler implementation. The input to
;; nm-check-module retains all its item/i64 types and native signatures.
(defun adapt (x)
  (cond
    ((atom x) (case x ((true else) t) (false nil) ((t) 'local-t) (otherwise x)))
    ((eq (car x) 'lambda)
     `(lambda ,(mapcar (lambda (p) (adapt (first p))) (second x))
        ,@(mapcar #'adapt (cdddr x))))
    ((eq (car x) 'fold)
     (destructuring-bind ((i lo hi) (acc init) &rest body) (mapcar #'adapt (cdr x))
       `(let ((,acc ,init))
          (loop for ,i from ,lo below ,hi do (setf ,acc (progn ,@body))) ,acc)))
    ((eq (car x) 'while) `(loop while ,(adapt (second x)) do (progn ,@(mapcar #'adapt (cddr x)))))
    ((member (car x) '(invariant decreases)) nil)
    ((eq (car x) '/=) `(not (equal ,@(mapcar #'adapt (cdr x)))))
    ((eq (car x) 'error) `(error "~A" ,(adapt (second x))))
    (t (cons (case (car x) (= 'equal) (/ 'truncate) (integer 'parse-integer)
               (print 'collect-line) (write 'collect-text) (otherwise (adapt (car x))))
             (mapcar #'adapt (cdr x))))))
(defun literal (stream delim)
  (with-output-to-string (out)
    (loop for c = (read-char stream) until (char= c delim) do
      (write-char (if (char= c #\\)
                      (let ((e (read-char stream)))
                        (case e (#\n #\Newline) (#\r #\Return) (#\t #\Tab) (otherwise e)))
                      c) out))))
(defun load-range (file first &optional last)
  (let* ((s (read-file (format nil "compiler/~A.lisp" file)))
         (start (search (cat "(defun " first) s))
         (end (when last (search (cat "(defun " last) s :start2 start)))
         (*readtable* (copy-readtable)))
    (assert (and start (or (not last) end)))
    (set-macro-character #\" #'literal)
    (with-input-from-string (in s :start start :end end)
      (loop for form = (read in nil) while (and form (eq (car form) 'defun)) do
        (destructuring-bind (op name args ret &rest body) form
          (declare (ignore ret))
          (assert (eq op 'defun))
          (eval `(defun ,name ,(mapcar (lambda (p) (adapt (first p))) args)
                   ,@(mapcar #'adapt body))))))))
(load-range "lispect" "cat3 " "scalar? ")
(load-range "lispect" "symbol? " "name-ok ")
(load-range "lispect" "oc-state " "oc-transfer ")
(defun demand (ok why) (require ok why))
(load-range "lispect" "part " "include-one ")
(load-range "lispect" "repl-contains " "repl-redraw ")
(load-range "lispect" "dialect-digits? " "dialect-decimal ")
(load-range "lispect" "split-lines " "function-key ")
(load-range "lispect" "iv-bin " "iv-math? ")
(load-range "emacs-core" "cc-find " "cc-env ")
(load-range "emacs-core" "cc-ident " "cc-narrow ")
(load-range "emacs-core" "cc-source " "cc-routine ")
(load-range "emacs-core" "cc-edit-body " "cc-ns ")
(load-range "emacs-heap-bridge" "hp-action " "hp-program ")
(load-range "emacs-heap-bridge" "hp-allocators " "hp-slot ")
(load-range "emacs-heap-bridge" "hp-blocks " "hp-adapt ")
(load-range "emacs-heap-bridge" "hp-vector-sweep " "hp-string ")
(load-range "emacs-heap-bridge" "hp-vector-addresses " "hp-check-link ")
(load-range "native-ir" "eu-text ")
(load-range "emacs-unit" "eu-field-read ")
(load-range "emacs-defun" "dp-window-rules ")
(load-range "emacs-memory-check" "nm-frame ")
(load-range "emacs-llvm" "ml-check-op " "ml-mark? ")

(defun rejects (reason thunk)
  (let ((*output* nil))
    (handler-case (funcall thunk)
      (error (e)
        (assert (search reason (princ-to-string e)) () "Unexpected failure: ~A" e)
        (assert (null *output*))
        (return-from rejects t)))
    (error "Expected rejection: ~A" reason)))
(rejects "casing allocation escapes"
  (lambda () (dp-ir "(defun lp_dp_test ((n i64)) item (dp_case_new n n))")))
(rejects "invalid multibyte write"
  (lambda () (dp-ir "(defun lp_dp_test ((x item)) i64 (dp_case_put x 0 0))")))
(rejects "invalid casing write"
  (lambda () (dp-ir "(defun lp_dp_test ((x item) (y item)) item (dp_case_write x y 0 65))")))
(rejects "invalid entry ABI"
  (lambda () (dp-ir "(defun lp_dp_export_fprobe () item (dp_nil))")))
(rejects "invalid entry ABI"
  (lambda () (dp-ir "(defun lp_dp_export_fstandard_case_table ((x item)) item x)")))
(rejects "invalid native binding result"
  (lambda () (dp-ir "(defun lp_dp_test ((result item)) item result)")))
(rejects "expected item"
  (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_name 0))")))
(rejects "duplicate or missing definition"
  (lambda ()
    (eu-module (read-all "(native (\"@test\") i64 0 ((i64 \"%a\") (i64 \"%b\"))
                           (block \"entry\" () (bind 1 (binary add \"\" \"1\" \"2\")) (return 1)))")
               (node ""))))

(when (equal (third sb-ext:*posix-argv*) "--project")
  (load "tests/emacs-project.cl")
  (sb-ext:exit :code 0))

(when (equal (third sb-ext:*posix-argv*) "--adapters")
  (load "tests/emacs-adapters.cl")
  (sb-ext:exit :code 0))

(when (equal (third sb-ext:*posix-argv*) "--elisp")
  (load "tests/emacs-elisp-ir.cl")
  (sb-ext:exit :code 0))

(let* ((dir (or (second sb-ext:*posix-argv*) (error "Expected Emacs src directory")))
       (generated (dp-source dir))
       (module (format nil "~A~%~A~%~A" (read-file "emacs/primitives.lisp") generated
                       (read-file "emacs/closure.lisp"))))
  (rejects "unsupported field operation"
    (lambda () (dp-adapt (cc-replace (cc-source dir "frame.c")
                                     "FRAME_COLS (decode_any_frame (frame))"
                                     "FRAME_COLS (decode_live_frame (frame))") "frame.c")))
  (rejects "unsupported field operation"
    (lambda () (dp-adapt (cc-replace (cc-source dir "window.c")
                                     "return decode_valid_window (window)->parent;"
                                     "return decode_valid_window (window)->next;") "window.c")))
  (rejects "unsupported field operation"
    (lambda () (dp-adapt (cc-replace (cc-source dir "process.c")
                                     "return XPROCESS (process)->mark;"
                                     "return XPROCESS (process)->name;") "process.c")))
  (rejects "unsupported free_cons"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "ptr->u.s.u.chain = cons_free_list;"
                                     "ptr->u.s.u.chain = NULL;") "alloc.c")))
  (rejects "unsupported list constructors"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "Lisp_Object elem = Fcons (va_arg (ap, Lisp_Object), Qnil);"
                                     "Lisp_Object elem = Fcons (arg, Qnil);") "alloc.c")))
  (rejects "invalid cons allocation"
    (lambda () (dp-ir (cc-replace module "(dp_cons_run init tail count)" "(dp_cons_run init tail left)"))))
  (rejects "invalid cons allocation"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_cons_run x x 1))")))
  (rejects "invalid bit vector store"
    (lambda () (dp-ir (cc-replace module "(dp_bits_write dst n i word)" "(dp_bits_write a n i word)"))))
  (rejects "unchecked bit vector capacity"
    (lambda () (dp-ir "(defun lp_dp_test ((n i64)) item (dp_bits_new n n 1))")))
  (rejects "unsupported bool vector data"
    (lambda () (dp-adapt (cc-replace (cc-source dir "data.c") "adata[i] &~ bdata[i]"
                                     "adata[i] & bdata[i]") "data.c")))
  (rejects "unsupported bool vector alloc"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "p->data[words - 1] = 0;"
                                     "p->data[words] = 0;") "alloc.c")))
  (rejects "unsupported allocate_vector_from_block"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "  index = VINDEX (nbytes);"
                                     "index = VINDEX (nbytes + 8);") "alloc.c")))
  (rejects "unsupported setup_on_free_list"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "last_inserted_vector_free_idx = vindex;"
                                     "last_inserted_vector_free_idx = 0;") "alloc.c")))
  (rejects "invalid vector pool lookup"
    (lambda () (dp-ir "(defun lp_dp_test ((i i64)) i64 (dp_pool_present i))")))
  (rejects "invalid vector pool lookup"
    (lambda () (dp-ir "(defun lp_dp_test ((i i64)) i64 (dp_pool_next i))")))
  (rejects "invalid vector pool ABI"
    (lambda () (dp-ir "(defun lp_dp_pool_pick ((need item)) i64 0)")))
  (rejects "unsupported vector storage"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "vector_cells_consed += len;"
                                     "vector_cells_consed += nbytes;") "alloc.c")))
  (rejects "unchecked vector storage"
    (lambda () (dp-ir (cc-replace module "(dp_vec_storage n bytes clear large)"
                                         "(dp_vec_storage n bytes large clear)"))))
  (rejects "raw vector storage cannot escape"
    (lambda () (dp-ir (cat module "(defun lp_dp_test ((n i64)) item (lp_dp_vec_storage n 0))"))))
  (rejects "unsupported allocate_pseudovector"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "zerolen * word_size"
                                     "memlen * word_size") "alloc.c")))
  (rejects "unsupported vector argument array"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c")
                                     "Fvector, Svector, 0, MANY" "Fvector, Svector, 1, MANY") "alloc.c")))
  (rejects "unchecked pseudovector allocation"
    (lambda () (dp-ir "(defun lp_dp_test ((n i64)) item (dp_pv_allocate n n 0))")))
  (rejects "invalid marker allocation"
    (lambda () (dp-ir (cc-replace module "(lp_dp_pv_new 5 0 5 3)" "(lp_dp_pv_new 5 0 0 3)"))))
  (rejects "invalid argument array ABI"
    (lambda () (dp-ir "(defun lp_dp_export_fvector ((nargs i64)) i64 (+ 1 nargs))")))
  (rejects "invalid marker flag store"
    (lambda () (dp-ir (cc-replace module "(dp_mk_set fresh type)" "(dp_mk_set marker type)"))))
  (rejects "invalid marker unlink"
    (lambda () (dp-ir (cc-replace module "(dp_mk_cut buffer marker prev)" "(dp_mk_cut buffer prev marker)"))))
  (rejects "invalid marker placement"
    (lambda () (dp-ir (cc-replace module "(dp_mk_place buffer marker pos bytepos)" "(dp_mk_place buffer marker bytepos pos)"))))
  (rejects "unsupported marker chain"
    (lambda () (dp-adapt (cc-replace (cc-source dir "marker.c") "*prev = tail->next;" "*prev = NULL;") "marker.c")))
  (rejects "unsupported build_marker"
    (lambda () (dp-adapt (cc-replace (cc-source dir "alloc.c") "m->next = BUF_MARKERS (buf);" "m->next = NULL;") "alloc.c")))
  (rejects "unsupported buffer name search"
    (lambda () (dp-adapt (cc-replace (cc-source dir "buffer.c") "Fstring_equal (Fcar (elt), key)"
                                     "Fstring_equal (Fcdr (elt), key)") "buffer.c")))
  (rejects "invalid process flag store"
    (lambda () (dp-ir (cc-replace module "(dp_proc_bit (lp_dp_proc_check process) 8 flag)"
                                         "(dp_proc_bit (lp_dp_proc_check process) 1 flag)"))))
  (rejects "invalid process plist store"
    (lambda () (dp-ir "(defun lp_dp_test ((proc item) (plist item)) item (dp_proc_store proc plist))")))
  (rejects "invalid process status refresh"
    (lambda () (dp-ir "(defun lp_dp_test ((proc item)) item (dp_proc_refresh proc))")))
  (rejects "invalid window setter"
    (lambda () (dp-ir (cc-replace module "(dp_win_store (lp_dp_win_decode window 2) 184 flag)"
                                         "(dp_win_store (lp_dp_win_decode window 2) 88 flag)"))))
  (rejects "window store outside a setter"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_win_store x 184 x))")))
  (let* ((header (cc-source dir "lisp.h")) (adapted (dp-chartab-header header)))
    (assert (search "return char_table_ref (ct, idx);" adapted))
    (assert (search "char_table_set (ct, idx, val);" adapted))
    (assert (not (search "XSUB_CHAR_TABLE (tbl->ascii)->contents[idx]" adapted)))
    (rejects "unsupported inline character table access"
      (lambda () (dp-chartab-header (cc-replace header "XSUB_CHAR_TABLE (tbl->ascii)->contents[idx]"
                                                       "XSUB_CHAR_TABLE (tbl->ascii)->contents[0]")))))
  (rejects "unsupported charset range enumeration"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "code < from || code > to" "code < from || code >= to") "chartab.c")))
  (rejects "unsupported map-charset-chars traversal"
    (lambda () (dp-adapt (cc-replace (cc-source dir "charset.c")
                                     "from = XFIXNUM (from_code)" "from = XFIXNUM (to_code)") "charset.c")))
  (rejects "invalid charset lookup"
    (lambda () (dp-ir "(defun lp_dp_test ((i i64)) i64 (dp_cs_encode i 0))")))
  (rejects "unsupported character table enumeration"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "val = map_sub_char_table (c_function, function, table, arg"
                                     "val = map_sub_char_table (NULL, function, table, arg") "chartab.c")))
  (rejects "invalid range iterator ABI"
    (lambda () (dp-ir "(defun lp_dp_ct_next ((table item) (range item) (pos item)) item table)")))
  (rejects "unsupported char_table_ref_and_range"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "*to = c - 1;" "*to = c;") "chartab.c")))
  (rejects "invalid range limit ABI"
    (lambda () (dp-ir "(defun lp_dp_ct_limit ((table item)) item table)")))
  (rejects "unsupported character table geometry"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "CHAR_TABLE_EXTRA_SLOTS (XCHAR_TABLE (TABLE)) == 5"
                                     "CHAR_TABLE_EXTRA_SLOTS (XCHAR_TABLE (TABLE)) == 4") "chartab.c")))
  (rejects "unsupported Unicode property codecs"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "make_vector (1, value)" "make_vector (2, value)") "chartab.c")))
  (rejects "invalid Unicode vector growth"
    (lambda () (dp-ir (cc-replace module "(dp_uc_append values index)" "(dp_uc_append values value)"))))
  (rejects "invalid Unicode property load"
    (lambda () (dp-ir "(defun lp_dp_test ((entry item)) item (dp_uc_load entry))")))
  (rejects "unsupported optimize_sub_char_table"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "Fequal (this, elt)" "Fequal (elt, this)") "chartab.c")))
  (rejects "invalid character table comparator"
    (lambda () (dp-ir (cc-replace module "(dp_ct_invoke test value first)"
                                         "(dp_ct_invoke test first value)"))))
  (rejects "unsupported copy_char_table"
    (lambda () (dp-adapt (cc-replace (cc-source dir "chartab.c")
                                     "copy_sub_char_table (val) : val" "val : val") "chartab.c")))
  (rejects "unsupported character table writes"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "chartab.c") "if (from == to)" "if (from != to)") "chartab.c")))
  (rejects "unchecked character table root write"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_ct_write x 4 x))")))
  (rejects "unsupported Unicode property expansion"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "chartab.c") "count -= 128;" "count -= 127;") "chartab.c")))
  (rejects "unsupported char_table_ref"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "chartab.c") "val = tbl->contents[idx];"
                            "val = tbl->contents[0];") "chartab.c")))
  (rejects "unchecked subtable write"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_sub_write x 0 x 3))")))
  (rejects "invalid expansion destination"
    (lambda () (dp-ir (cc-replace module "(lp_dp_ct_repeat dst i (+ i count)"
                                         "(lp_dp_ct_repeat src i (+ i count)"))))
  (rejects "unsupported set-char-table-extra-slot traversal"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "chartab.c")
                            "set_char_table_extras (char_table, XFIXNUM (n), value)"
                            "set_char_table_extras (char_table, 0, value)") "chartab.c")))
  (rejects "unchecked character table parent"
    (lambda () (dp-ir (cc-replace module "(lp_dp_ct_chain table parent parent parent 0 1)" "parent"))))
  (rejects "unchecked character table slot"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_ct_access x 0 x 1))")))
  (rejects "unchecked character table allocation"
    (lambda () (dp-ir "(defun lp_dp_test ((x item)) item (dp_ct_allocate x x 68))")))
  (rejects "unsupported case table reconstruction"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "casetab.c")
                            "map_char_table (set_identity, Qnil, table, up)"
                            "map_char_table (shuffle, Qnil, table, up)") "casetab.c")))
  (rejects "invalid case table publication"
    (lambda () (dp-ir (cc-replace module "(dp_ct_publish table up canon eqv standard)"
                                         "(dp_ct_publish table up eqv canon standard)"))))
  (rejects "invalid case table visitor"
    (lambda () (dp-ir (cc-replace module "(dp_ct_map src dst 0)" "(dp_ct_map src src 0)"))))
  (rejects "ABI mismatch"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "fns.c")
                            "Scompare_strings, 6, 7" "Scompare_strings, 6, 6") "fns.c")))
  (rejects "unsupported compare-strings traversal"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "fns.c")
                            "SCHARS (str1) < XFIXNUM (end1)" "SCHARS (str1) <= XFIXNUM (end1)") "fns.c")))
  (rejects "unsupported string-equal traversal"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "fns.c")
                            "SDATA (s2), SBYTES (s1)" "SDATA (s2), SCHARS (s1)") "fns.c")))
  (rejects "unsupported do_casify_natnum"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "casefiddle.c") "ch <= flagbits" "ch < flagbits") "casefiddle.c")))
  (rejects "unsupported casify_object"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "casefiddle.c")
                            "obj = Fcopy_sequence (obj);" "obj = obj;") "casefiddle.c")))
  (rejects "unsupported string_cmp"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "fns.c")
                            "b < nb - ws + 1" "b <= nb - ws + 1") "fns.c")))
  (rejects "unsupported do_casify_multibyte_string"
    (lambda ()
      (dp-adapt (cc-replace (cc-source dir "casefiddle.c")
                            "dst_end - o < sizeof" "dst_end - o <= sizeof") "casefiddle.c")))
  (rejects "invalid multibyte destination"
    (lambda () (dp-ir (cc-replace module "(lp_dp_case_run obj (dp_nil)" "(lp_dp_case_run obj obj"))))
  (rejects "invalid casing output"
    (lambda () (dp-ir (cc-replace module "(lp_dp_case_emit dst bytes" "(lp_dp_case_emit src bytes"))))
  (rejects "invalid casing destination"
    (lambda () (dp-ir (cc-replace module "(lp_dp_case_bytes obj (dp_clone_text obj n n 0)"
                                        "(lp_dp_case_bytes obj obj"))))
  (rejects "invalid casing write"
    (lambda () (dp-ir (cc-replace module "(dp_case_write src dst i" "(dp_case_write dst src i"))))
  (dp-ir module)
  (when (equal (third sb-ext:*posix-argv*) "--windows")
    (load "tests/emacs-list-source.cl")
    (let ((*package* (find-package :lispect-list-test))
          (rules (dp-field-index)) (total 0))
      (each (read-all generated)
        (lambda (d)
          (when (found (lookup rules (get d 1)))
            (destructuring-bind (op name args ret body) (read-from-string (iv-text d))
              (assert (and (eq op 'defun) (string-equal (symbol-name ret) "item")))
              (eval `(defun ,name ,(mapcar #'first args) ,body))
              (incf total)))))
      (assert (= total 141))
      (load "tests/emacs-window-source.cl")
      (load "tests/emacs-process-source.cl")
      (load "tests/emacs-buffer-source.cl")
      (load "tests/emacs-bits-source.cl")))
  (assert (some (lambda (line) (begins line "define i32 @string_cmp(")) *output*))
  ;; Check the differential test itself exercises every adapted name.
  (let* ((test (read-file "bench/emacs/core/primitives.el"))
         (pos (search "'(" test)) (names nil) (expected nil))
    (dotimes (i 2)
      (multiple-value-bind (items end) (read-from-string test t nil :start (1+ pos))
        (setf names (append names (mapcar (lambda (sym) (string-downcase (symbol-name sym))) items))
              pos (search "'(" test :start2 end))))
    (each (dp-files) (lambda (row)
      (loop for i from 1 below (size row) do (push (get row i) expected))))
    (assert (equal (sort names #'string<) (sort expected #'string<))))
  (let ((exports 0))
    (each (dp-files) (lambda (row)
      (let* ((original (cc-source dir (head row))) (adapted (dp-adapt original (head row))))
        (when (equal (head row) "alloc.c")
          ;; Verify the adapted unit still composes with the existing heap
          ;; allocator and its block bounds checks, without generating C files.
          (let ((defs (node "")))
            (each (read-all (read-file "compiler/emacs-heap.lisp"))
              (lambda (d) (when (equal (head d) "defun") (push! defs (one (get d 1) d)))))
            (let ((host (hp-vector-addresses (hp-vector-sweep (hp-allocators adapted) defs))))
              (let ((swept (hp-blocks host defs t)))
                (assert (search "lp_cons_sweep (&block->conses[i]);" swept))
                (assert (not (search "cons_free_list = &block->conses[i];" swept))))
              (dolist (name '("list1" "list2" "list3" "list4" "list5" "listn" "cons_listn" "free_cons"))
                (assert (not (search (format nil "~%~A (" name) host))))
              (assert (search "setup_on_free_list (first, total);" host))
              (assert (search "/* Lispect: heap-sweep-vectors */" host))
              (assert (search "*lvprev = lv->next; lisp_free (lv);" host))
              (assert (not (search "allocate_vector_from_block (" host)))
              (assert (search "extern void *lisp_malloc (" host))
              (assert (search "dp_large_vectors_slot = &large_vectors;" host))))
          (dolist (removed '("allocate_vectorlike (" "allocate_clear_vector ("))
            (assert (not (search removed adapted))))
          (dolist (name '("allocate_vector" "allocate_nil_vector"))
            (assert (not (search (format nil "~%~A (" name) adapted)))
            (assert (some (lambda (line) (search (format nil "define ptr @~A(" name) line)) *output*)))
          (assert (search "extern struct vector_block *allocate_vector_block (void);" adapted))
          (assert (search "extern void setup_on_free_list (" adapted))
          (assert (not (search (format nil "~%make_vector (") adapted)))
          (assert (not (search (format nil "~%allocate_record (") adapted)))
          (assert (not (search (format nil "~%build_marker (") adapted)))
          (assert (not (search (format nil "~%allocate_pseudovector (") adapted))))
        (when (equal (head row) "marker.c")
          (dolist (name '("attach_marker" "live_buffer" "set_marker_internal" "set_marker_restricted"
                          "set_marker_both" "set_marker_restricted_both" "unchain_marker" "detach_marker"
                          "marker_position" "marker_byte_position"))
            (assert (not (search (format nil "~%~A (" name) adapted)))))
        (when (equal (head row) "chartab.c")
          (assert (= (1- (size row)) (loop for at = (search "DEFUN (" original)
                                              then (search "DEFUN (" original :start2 (1+ at))
                                              while at count at)))
          (dolist (name '("uniprop_get_decoder (" "uniprop_get_encoder (" "uniprop_encode_value_"
                           "uniprop_decode_value_" "set_char_table_ascii (" "CHECK_CHAR_TABLE ("
                           "get_unicode_property (" "static const int chartab_chars"))
            (assert (not (search name adapted))))
          (assert (not (search "map_sub_char_table (" adapted)))
          (assert (not (search (format nil "~%map_char_table (") adapted)))
          (assert (not (search "map_sub_char_table_for_charset (" adapted)))
          (assert (not (search "uniprop_table_uncompress (" adapted)))
          (assert (not (search "make_sub_char_table (" adapted)))
          (assert (not (search "char_table_ref_simple (" adapted)))
          (assert (not (search "char_table_ref_and_range (" adapted)))
          (assert (not (search "optimize_sub_char_table (" adapted)))
          (assert (not (search "copy_sub_char_table (" adapted)))
          (assert (not (search (format nil "~%copy_char_table (") adapted)))
          (assert (not (search "sub_char_table_ref (" adapted)))
          (assert (not (search (format nil "~%char_table_ref (") adapted))))
        (when (equal (head row) "casetab.c")
          (assert (not (search "CHECK_CHAR_TABLE (" adapted)))
          (assert (search "lp_init_casetab (Vascii_downcase_table);" adapted))
          (assert (not (search "static void set_canon (" adapted)))
          (assert (not (search "map_char_table (" adapted)))
          (assert (search "staticpro (&Vascii_downcase_table);" adapted)))
        (when (equal (head row) "casefiddle.c")
          (dolist (removed '("do_casify_natnum" "do_casify_multibyte_string" "do_casify_unibyte_string"
                             "casify_object (" "dp_case_text (" "dp_case_prepare ("))
            (assert (not (search removed adapted)) () "C casing path retained: ~A" removed))
          (assert (search "do_casify_multibyte_region (" adapted)))
        (loop for i from 1 below (size row) do
          (let* ((prefix (format nil "DEFUN (\"~A\"," (get row i)))
                 (start (+ (search prefix adapted) (length prefix)))
                 (fn (cc-take (cc-tokens (slice adapted start (position #\, adapted :start start)))))
                 (signature (format nil "define i64 @~A(" fn)))
            (let* ((begin (search prefix original))
                   (brace (1+ (search (format nil "~%{") original :start2 begin)))
                   (prototype (cat (slice original begin brace) ";")))
              (assert (search prototype adapted) () "Missing prototype for ~A" fn))
            (assert (= 1 (count-if (lambda (line) (begins line signature)) *output*)) () "~A" fn)
            (incf exports))))))
    (assert (= exports 252))
    (format *error-output* "~D adapted registrations matched to exported functions~%" exports))
  (format *error-output* "~D typed definitions checked and lowered in memory~%" (size (read-all module))))

(load-range "lispect" "name-bucket " "self-jump ")
(load-range "llvm-import" "li-trim ")
(load-range "emacs-import" "li-lines ")
(let* ((closure (read-file "emacs/closure-abi.lisp"))
       (abi (read-all (format nil "~A~%~A" (read-file "emacs/defun-abi.lisp")
                              (subseq closure (1+ (position #\Newline closure))))))
       (records (node ""))
       (natives (node "")))
  (eu-notes abi records)
  (eu-module abi records)
  (assert (= 2 (loop for piece in *output* sum (loop for start = 0 then (1+ hit)
       for hit = (search "call void @__lispect_callee(" piece :start2 start) while hit count hit))))
  (let ((visitor (find-if (lambda (line) (search "call void %callback(" line)) *output*)))
    (assert visitor)
    (assert (not (search "ptrtoint ptr %callback" visitor)))
    (assert (not (search "store ptr %callback" visitor))))
  (each abi (lambda (f)
    (when (equal (head f) "native")
      (let ((name (eu-text (at (at f 1) 0))))
        (assert (not (found (lookup natives name))))
        (push! natives (one name f))))))
  (each (dp-specs) (lambda (spec)
    (let* ((name (cat "@" (head spec))) (entry (lookup natives name))
           (arity (- (size spec) 2)))
      (if (found entry)
          (let ((fn (at entry 0)))
            (assert (equal (get fn 2) "i64"))
            (assert (= (eu-num (at fn 3)) arity))
            (dotimes (i arity) (assert (equal (head (at (at fn 4) i)) "i64"))))
          (let ((decl (format nil "declare i64 ~A(~{~A~^, ~})" name
                              (make-list arity :initial-element "i64"))))
            (assert (some (lambda (line) (search decl line)) *output*) () "Missing ~A" decl))))))
  (format *error-output* "~D native blocks lowered, ~D primitive ABI signatures checked~%"
          (size natives) (size (dp-specs))))

(when (equal (third sb-ext:*posix-argv*) "--ir")
  (dolist (piece (reverse *output*)) (write-string piece)))
