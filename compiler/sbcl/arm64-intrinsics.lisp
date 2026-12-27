; Generated from SBCL 2.6.11 src/compiler/arm64/{subprim,debug,char}.lisp.
; CMUCL, Carnegie Mellon University. Public domain. See COPYING and CREDITS.
(defun s64-intrinsics () node
  (read-all "(length/list 50 (:translate length) (:args (object :scs (descriptor-reg) :target ptr)) (:arg-types list) (:temporary (:scs (descriptor-reg) :from (:argument 0)) ptr) (:temporary (:scs (non-descriptor-reg)) temp) (:temporary (:scs (any-reg) :to (:result 0) :target result) count) (:results (result :scs (any-reg descriptor-reg))) (:save-p :compute-only))
             (current-sp 1 (:translate current-sp) (:results (res :scs (sap-reg))) (:result-types system-area-pointer))
             (current-fp-sap 1 (:translate current-fp) (:results (res :scs (sap-reg))) (:result-types system-area-pointer))
             (stack-ref 5 (:translate stack-ref) (:args (sap :scs (sap-reg)) (offset :scs (any-reg) :target temp)) (:arg-types system-area-pointer positive-fixnum) (:temporary (:scs (any-reg)) temp) (:results (result :scs (descriptor-reg))) (:result-types *))
             (%set-stack-ref 5 (:translate %set-stack-ref) (:args (sap :scs (sap-reg)) (offset :scs (any-reg) :target temp) (value :scs (descriptor-reg))) (:arg-types system-area-pointer positive-fixnum *) (:temporary (:scs (any-reg)) temp))
             (code-from-fun 5 (:args (thing :scs (descriptor-reg) :to :result)) (:results (code :scs (descriptor-reg) :from :eval)) (:temporary (:scs (non-descriptor-reg)) temp) (:translate sb-di::fun-code-header) (:variant fun-pointer-lowtag))
             (%make-lisp-obj 1 (:translate %make-lisp-obj) (:args (value :scs (unsigned-reg) :target result)) (:arg-types unsigned-num) (:results (result :scs (descriptor-reg any-reg))))
             (get-lisp-obj-address 1 (:translate sb-di::get-lisp-obj-address) (:args (thing :scs (descriptor-reg any-reg) :target result)) (:results (result :scs (unsigned-reg))) (:result-types unsigned-num))
             (move-to-character 1 (:args (x :scs (any-reg descriptor-reg))) (:results (y :scs (character-reg))))
             (move-from-character 1 (:args (x :scs (character-reg))) (:results (y :scs (any-reg descriptor-reg))))
             (character-move 0 (:args (x :target y :scs (character-reg) :load-if (not (location= x y)))) (:results (y :scs (character-reg) :load-if (not (location= x y)))))
             (move-character-arg 0 (:args (x :target y :scs (character-reg)) (fp :scs (any-reg) :load-if (not (sc-is y character-reg)))) (:results (y)))
             (char=/character/c 2 (:args (x :scs (character-reg))) (:arg-types character (:constant (satisfies char-immediate-p))) (:info y) (:translate char=) (:conditional :eq))
             (char>/character/c 2 (:args (x :scs (character-reg))) (:arg-types character (:constant (satisfies char-immediate-p))) (:info y) (:translate char>) (:conditional :gt))
             (char</character/c 2 (:args (x :scs (character-reg))) (:arg-types character (:constant (satisfies char-immediate-p))) (:info y) (:translate char<) (:conditional :lt))"))
