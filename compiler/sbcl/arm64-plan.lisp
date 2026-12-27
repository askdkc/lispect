; Cross-reference the actual SB-COLD order with the selected CL image.
; No SBCL executable is involved. A reachable implementation is not
; evidence of loading the corresponding source or generating its object.
(defun ap-plan-units ((paths node)) node
  (let ((defs (node "definitions")))
    (each paths (lambda ((file node)) unit
      (each (read-all (read-file (tag file))) (lambda ((form node)) unit
        (when (= (head form) "defun")
          (push! defs (add (two (get form 1) file form) (missing))))))))
    (name-index defs)))
(defun ap-plan-calls ((defs node) (work node) (origin str) (form node)) unit
  (when (group? form)
    (let ((callee (named-lookup defs (head form))))
      (when (and (found callee) (not (found (at callee 2))))
        (set-tag! (at callee 2) origin) (push! work callee)))
    (each form (lambda ((x node)) unit (ap-plan-calls defs work origin x)))))
(defun ap-plan-entries ((paths node)) node
  (let ((defs (ap-plan-units paths)) (work (node "work")) (entries (node "entries")) (p (iv-num 0)))
    (ap-plan-calls defs work "entry" (one "(" (node "cp-main")))
    (while (< (pos p) (size work))
      (let* ((fn (at work (pos p))) (file (get fn 0)) (group (lookup entries file))
             (list0 (if (found group) (share group) (node file))) (form (at fn 1)))
        (unless (found group) (push! entries (share list0)))
        (put list0 (tag fn))
        (fold (i 4 (size form)) (k 0) (ap-plan-calls defs work (tag fn) (at form i)) k)
        (move p (+ 1 (pos p)))))
    (require (and (found (at (named-lookup defs "cf-init") 2))
                  (found (at (named-lookup defs "cp-load-to") 2))) "missing CL image roots")
    entries))
; The default converter assigns IDs in SC-UNITS order. Keep this link
; even where an older manifest row names a different partial adapter.
(defun ap-plan-bindings ((src str)) node
  (let ((lines (split-lines src)) (out (node "bindings")))
    (fold (i 1 (size lines)) (k 0)
      (let ((line (get lines i)))
        (when (begins line "(defun sb-target-")
          (let ((end (scan line 7 false)))
            (push! out (one (slice line 7 end) (at lines (- i 1))))))) k)
    out))
(defun ap-plan-translations ((entries node)) node
  (let ((bindings (ap-plan-bindings (read-file "compiler/sbcl/generated.lisp")))
        (table (node "sources")) (next (iv-num 0)) (live (lookup entries "compiler/sbcl/generated.lisp")))
    (each (sc-units) (lambda ((unit0 node)) unit
      (let ((source (node (cat "src/" (head unit0)))))
        (fold (i 1 (size unit0)) (k 0)
          (let ((fn (cat "sb-target-" (tag next))))
            (let ((binding (lookup bindings fn)))
              (require (and (found binding)
                            (= (get binding 0) (cat3 "; " (head unit0) (cat "  " (get unit0 i)))))
                       (cat "stale source binding for " fn)))
            (put source (cat3 (get unit0 i) "=" (if (found (lookup live fn)) fn (cat "unreached:" fn))))
            (move next (+ 1 (pos next)))) k)
        (push! table source))))
    (require (= (pos next) (size bindings)) "generated function count differs from SC-UNITS")
    table))
(defun ap-plan-mode ((source str)) str
  (cond ((= source "src/compiler/generic/early-objdef.lisp") "--tags")
        ((= source "src/compiler/arm64/insts.lisp") "--arm64-emitters")
        ((= source "src/compiler/arm64/arith.lisp") "--arm64-binops")
        ((= source "src/compiler/arm64/sap.lisp") "--arm64-sap")
        ((begins source "src/assembly/") "--arm64-routines")
        ((= source "src/compiler/arm64/array.lisp") "--arm64-array")
        ((= source "src/compiler/arm64/simd-pack.lisp") "--arm64-neon")
        ((= source "src/compiler/arm64/system.lisp") "--arm64-system")
        ((= source "src/compiler/generic/objdef.lisp") "--primitive-objects")
        ((= source "src/compiler/generic/layout-ids.lisp") "--layout-ids")
        ((= source "src/compiler/generic/late-objdef.lisp") "--gc-tables")
        ((found (lookup (read-all "src/compiler/generic/interr.lisp src/compiler/generic/type-error.lisp src/compiler/arm64/parms.lisp") source)) "--arm64-errors")
        ((found (lookup (read-all "src/compiler/arm64/char.lisp src/compiler/arm64/subprim.lisp src/compiler/arm64/debug.lisp") source)) "--arm64-intrinsics")
        ((found (lookup (read-all "src/compiler/arm64/cell.lisp src/compiler/arm64/memory.lisp") source)) "--arm64-memory")
        ((found (lookup (read-all "src/compiler/arm64/type-vops.lisp src/compiler/type-vop-macros.lisp src/compiler/generic/type-vops.lisp
             src/compiler/generic/generic-vops.lisp src/compiler/generic/vm-array.lisp src/compiler/arm64/pred.lisp src/compiler/arm64/move.lisp") source)) "--arm64-types")
        (else "-")))
(defun ap-plan-kind ((path str) (mode str)) str
  (cond ((or (begins path "src/compiler/arm64/") (begins path "src/assembly/")
             (begins path "output/") (begins path "src/code/arm64-")
             (found (lookup (read-all "src/compiler/generic/sanctify.lisp src/compiler/generic/pinned-objects.lisp
               src/compiler/generic/late-objdef.lisp src/compiler/generic/early-objdef.lisp src/compiler/generic/objdef.lisp
               src/compiler/generic/genesis.lisp src/compiler/generic/vm-macs.lisp src/compiler/generic/vm-ir2tran.lisp
               src/code/gc.lisp src/code/alloc.lisp src/code/c-call.lisp src/code/target-c-call.lisp src/code/target-load.lisp
               src/compiler/dump.lisp src/compiler/assem.lisp src/compiler/saptran.lisp") path))) "target-dependent")
        ((/= mode "-") "mechanical")
        (else "pure-lisp")))
(defun ap-plan-group ((source str) (prev str)) str
  (let ((keys (read-all "src/code/cross-early.lisp src/assembly/master.lisp src/code/cross-byte.lisp
                         src/code/uncross.lisp src/code/ansi-stream.lisp src/compiler/parse-lambda-list.lisp
                         src/code/type-class.lisp src/compiler/early-globaldb.lisp src/code/defstruct.lisp
                         src/compiler/ir1tran.lisp src/compiler/arm64/insts.lisp src/compiler/ir2tran.lisp
                         src/code/target-load.lisp src/pcl/low.lisp src/code/cold-init.lisp")))
    (if (found (lookup keys source)) source prev)))
(defun ap-plan-adapter ((ports node) (source str)) node
  (fold (i 0 (size ports)) (entry (missing))
    (if (= (head (at ports i)) source) (at ports i) entry)))
(defun ap-plan-map ((rows node) (paths node) (ports node) (release node)) unit
  (let* ((entries (ap-plan-entries paths)) (translations (ap-plan-translations entries)) (group (node "-")) (seen (node "objects"))
        (counts (two "counts" (iv-num 0) (iv-num 0))) (unique (node "sources")))
    (print "phase\torder\tgroup-start\tsource\tobject\tflags\tclass\tupstream-entry\tconverter\tprior-port\tworking-image-functions\tcheckpoint-image-input\tselected-functions")
    (each rows (lambda ((row node)) unit
      (require (and (= (head row) "stem") (= (size row) 6) (or (= (get row 1) "1") (= (get row 1) "2"))) "invalid upstream stem")
      (let* ((host (= (get row 1) "1")) (seq (at counts (if host 0 1))) (source (get (at row 3) 0))
             (obj (get (at row 4) 0)) (claim (ap-plan-adapter ports source))
             (impl (if (found claim) (get claim 2) "-")) (active (lookup entries impl))
             (selected (lookup translations source)) (mode (if (found selected) "sc-units" (ap-plan-mode source))) (fields (node "fields")))
        (require (and (= (pos (at row 2)) (+ 1 (pos seq))) (not (found (lookup seen obj)))
                      (begins obj (if host "obj/from-host/" "obj/from-xc/"))) (cat "invalid upstream order " source))
        (when (not host) (require (= (get counts 0) "208") "host order incomplete"))
        (move seq (+ 1 (pos seq))) (put seen obj)
        (unless (found (lookup unique source)) (put unique source))
        (set-tag! group (ap-plan-group source (tag group)))
        (put fields (if host "host" "target")) (put fields (get row 2)) (put fields (tag group))
        (put fields source) (put fields obj) (put fields (repl-text (at row 5)))
        (put fields (ap-plan-kind source mode))
        (put fields (if host "host-load-stem" "target-compile-stem"))
        (put fields mode) (put fields impl)
        (put fields (if (found active) (if (= impl "compiler/sbcl/generated.lisp") "sp-dispatch" (join active ",")) "-"))
        (put fields (if (not (found claim)) "-" (if (found (lookup release impl)) "yes" "no")))
        (put fields (if (found selected) (join selected ",") "-"))
        (print (join fields "\t")))))
    (require (and (= (get counts 0) "208") (= (get counts 1) "307") (= (size unique) 322))
             "unexpected Darwin ARM64 build-order counts")))
(ap-plan-map (read-all (read-file (arg 0))) (read-all (read-file (arg 1)))
             (read-all (read-file "compiler/sbcl/ports.lisp-expr")) (read-all (read-file (arg 2))))
