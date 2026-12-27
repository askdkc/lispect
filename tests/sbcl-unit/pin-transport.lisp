; Run the actual collector functions with an explicit vector of machine
; words in place of the image's unmanaged heap. No CL image is linked.
(defun pin-test-form ((form node) (calls node)) unit
  (cond ((group? form)
         (each form (lambda ((x node)) unit (pin-test-form x calls)))
         (when (found (lookup calls (head form))) (put form "memory")))
        ((= (tag form) "vm:list-pointer-lowtag") (set-tag! form "7"))
        ((= (tag form) "vm:value-cell-widetag") (set-tag! form "77"))
        (else (progn0))))
(let* ((keep (read-all "sb_pin_has sb_pin_add sb_pin_next sb_pin_prepare sb_pin_bound sb_pin_bytes
          sb_pin_scan_one sb_pin_scan sb_pin_range sb_pin_detach sb_pin_retire sb_pin_finish sb_pin_release
          sb_code_ready sb_sanctify sb_managed sb_base sb_region_contains sb_old sb_from_space sb_trans_list sb_reserve"))
       (calls (read-all "ld st field obj text global sb_get sb_put sb_kind sb_record sb_young sb_space
                         sb_first sb_refs sb_object_bytes sb_mark_host sb_scav_word sys_free sys_cacheflush")))
  (each keep (lambda ((name node)) unit (put calls (tag name))))
  (each (read-all "regions gc pinning code") (lambda ((file node)) unit
    (each (read-all (read-file (cat3 "runtime/sbcl/" (tag file) ".lisp"))) (lambda ((form node)) unit
      (when (found (lookup keep (get form 1)))
        (push! (at form 2) (two "(" (node "memory") (node "node")))
        (fold (i 4 (size form)) (k 0) (pin-test-form (at form i) calls) k)
        (print (repl-text form))))))))
