; SBCL 2.6.11 src/runtime/os-common.c OS_LINK_RUNTIME and
; arm64-arch.c ARCH_WRITE_LINKAGE_TABLE_ENTRY. See COPYING and CREDITS.
; Emit into a private BIGVEC. Publication in executable memory requires
; the runtime's JIT write protection and instruction-cache flush.
(in-package "LISPECT-CORE")

(defun linkage-offset (index data)
  (- (sb-vm::alien-linkage-index-to-addr index data) sb-vm:alien-linkage-space-start))

(defun write-linkage-entry (table index address data)
  (let* ((slot (linkage-offset index t))
         (stub (linkage-offset index nil))
         (reg 9)) ; reg_NL9 in arm64-lispregs.h
    (unless (and (typep address '(unsigned-byte 64)) (plusp address)
                 (<= 0 slot stub) (<= (+ stub 8) (sb-fasl::bvlength table)))
      (error "Invalid ARM64 linkage entry ~D" index))
    (setf (sb-fasl::bvref-word table slot) address)
    (if data
        (setf (sb-fasl::bvref-32 table stub) #xd503201f
              (sb-fasl::bvref-32 table (+ stub 4)) #xd503201f)
        (let ((disp (ash (- slot stub) -2)))
          (setf (sb-fasl::bvref-32 table stub)
                (logior #x58000000 (ash (logand disp #x7ffff) 5) reg)
                (sb-fasl::bvref-32 table (+ stub 4))
                (logior #xd61f0000 (ash reg 5)))))))

(defun core-otherptr (spaces bits tag)
  (unless (= (logand bits sb-vm:lowtag-mask) sb-vm:other-pointer-lowtag)
    (error "Invalid linkage pointer ~X" bits))
  (let* ((sap (core-sap spaces (- bits sb-vm:other-pointer-lowtag)))
         (object (sb-fasl::make-descriptor bits (sb-fasl::model-sap-gspace sap))))
    (assert (= tag (sb-fasl::descriptor-widetag object)))
    object))

(defun map-runtime-linkage (spaces init visit)
  (let* ((count (initial-functions-linkage-count init))
         (table (core-otherptr spaces (initial-functions-linkage-vector init)
                               sb-vm:simple-vector-widetag))
         (capacity (sb-fasl::descriptor-fixnum (sb-fasl::cold-svref table 0))))
    (assert (and (<= 0 count capacity)
                 (<= (* 2 (1+ capacity)) (sb-fasl::cold-vector-len table))))
    (dotimes (i count)
      (let* ((index (+ 2 (* i 2)))
             (key (sb-fasl::descriptor-bits (sb-fasl::cold-svref table index)))
             (data (= (logand key sb-vm:lowtag-mask) sb-vm:list-pointer-lowtag))
             (bits (if data (sb-fasl::sap-ref-64
                             (core-sap spaces (- key sb-vm:list-pointer-lowtag)) 0) key))
             (name (core-otherptr spaces bits sb-vm:simple-base-string-widetag)))
        (assert (= i (sb-fasl::descriptor-fixnum (sb-fasl::cold-svref table (1+ index)))))
        (funcall visit i (sb-fasl::base-string-from-core name) data)))))

(defun prepare-runtime-linkage (spaces init resolve)
  (let ((count (initial-functions-linkage-count init)))
    (assert (<= (* count sb-vm:alien-linkage-table-entry-size)
                sb-vm:alien-linkage-space-size))
    (let ((table (sb-fasl::make-bigvec (if (zerop count) 0 (+ 8 (linkage-offset (1- count) nil))))))
      (map-runtime-linkage spaces init
        (lambda (index name data)
          (let ((address (funcall resolve name data)))
            (unless address (error "Missing required foreign symbol ~A" name))
            (write-linkage-entry table index address data))))
      table)))
