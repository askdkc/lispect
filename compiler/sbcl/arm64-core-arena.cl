; src/runtime/arena.c SBCL_NEW_ARENA, SWITCH_TO_ARENA and
; HANDLE_ARENA_ALLOC. SBCL 2.6.11. See COPYING and CREDITS.
; Initial block in a private single-threaded Darwin ARM64 GSPACE.
(in-package "LISPECT-CORE")
(defmacro arena-field (space name)
  (let ((slot (+ sb-vm:instance-slots-offset
                 (sb-fasl::dsd-index-cached 'sb-vm::arena name))))
    `(sb-fasl::bvref-word (sb-fasl::gspace-data ,space) ,(ash slot word-shift))))

; Keep the huge-object threshold and size-limit expressions from
; src/code/arena.lisp NEW-ARENA. The target constructor itself needs
; an installed layout and a live alien interface.
(defun compile-arena-limits ()
  (with-open-file (s "obj/lispect/new-arena.cl")
    (let ((*package* (find-package "SB-VM"))
          (*readtable* sb-cold:*xc-readtable*))
      (assert (equal (read s) '(in-package "SB-VM")))
      (let* ((form (read s))
             (args (third form))
             (body (car (last form)))
             (bindings (subseq (second body) 0 2)))
        (assert (and (eq (second form) 'sb-vm::new-arena) (eq (first body) 'let)
                     (eq (caar bindings) 'sb-vm::huge)
                     (eq (caadr bindings) 'sb-vm::size-limit)))
        (compile nil `(lambda ,(subseq args 0 4)
                        (let ,bindings (values ,(caar bindings) ,(caadr bindings)))))))))

(defparameter *arena-limits* (compile-arena-limits))

(defun new-arena-block (address size hidable &optional (growth size) (max-extensions 7))
  (assert (and (>= size 65536) (>= growth 32768) (not (minusp max-extensions))))
  ;; struct arena, aligned Darwin pthread_mutex_t, five-word memblk.
  (let* ((words (1+ (sb-kernel::type-dd-length sb-vm::arena)))
         (block (+ (sb-fasl::round-up (* words n-word-bytes) 16) 64))
         (alignment (if hidable 4096 16))
         (base (sb-fasl::round-up (+ block (* 5 n-word-bytes)) alignment))
         (limit (* (floor size alignment) alignment)))
    (assert (and (plusp address) (< base limit) (zerop (mod size 16))))
    (let* ((data (sb-fasl::make-bigvec size))
           (space (sb-fasl::make-gspace :arena 0 address :data data
                    :free-word-index (ash size (- word-shift)))))
      (setf (sb-fasl::bvref-word data 0)
            (logior (ash words sb-vm:instance-length-shift) sb-vm:instance-widetag)
            (sb-fasl::bvref-word data block) (+ address base)
            (sb-fasl::bvref-word data (+ block 8)) (+ address limit)
            (sb-fasl::bvref-word data (+ block 24)) (+ address base)
            (arena-field space sb-vm::current-block) (+ address block)
            (arena-field space sb-vm::first-block) (+ address block)
            (arena-field space sb-vm::original-size) size
            (arena-field space length) size
            (arena-field space sb-vm::hidden) (if hidable sb-vm:nil-value 0))
      (multiple-value-bind (threshold limit) (funcall *arena-limits* size growth max-extensions)
        (setf (arena-field space sb-vm::token) 1
              (arena-field space sb-vm::exhausted) sb-vm:nil-value
              (arena-field space sb-vm::userdata) sb-vm:nil-value
              (arena-field space sb-vm::growth-amount) growth
              (arena-field space sb-vm::size-limit) limit
              (arena-field space sb-vm::huge-object-threshold) threshold))
      space)))

(defun arena-pointer (space)
  (+ (sb-fasl::gspace-byte-address space) sb-vm:instance-pointer-lowtag))

(defun close-heap-region (state type)
  (let ((start (sb-fasl::bvref-word (allocation-state-thread state)
                  (ash (+ 2 (region-slot type 0)) word-shift))))
    (if (zerop start) -1
        (progn
          (close-region state type 0)
          (floor (- start (sb-fasl::gspace-byte-address (allocation-state-space state)))
                 sb-vm:gencgc-page-bytes)))))

(defun switch-to-arena (state space)
  (let ((thread (allocation-state-thread state)))
    (cond (space
           (when (allocation-state-arena state) (error "Already in an arena"))
           (unless (member space (allocation-state-arenas state))
             (let ((head (car (allocation-state-arenas state))))
               (assert (zerop (arena-field space sb-vm::link)))
               (setf (arena-field space sb-vm::link)
                     (if head (arena-pointer head) sb-vm:nil-value)))
             (push space (allocation-state-arenas state)))
           (setf (allocation-state-mixed-page-hint state) (close-heap-region state 3)
                 (allocation-state-cons-page-hint state) (close-heap-region state 5)))
          (t
           (unless (allocation-state-arena state) (error "No active arena"))
           (reset-region thread sb-vm::thread-mixed-tlab-slot)
           (reset-region thread sb-vm::thread-cons-tlab-slot)))
    (setf (allocation-state-arena state) space
          (sb-fasl::bvref-word thread (ash sb-vm::thread-arena-slot word-shift))
          (if space (arena-pointer space) 0))))

; EXTEND_LISP_ARENA. The virtual backing grows by aligned blocks.
; Large requests have their own chain, and count only the usable size.
(defun extend-arena-block (space bytes type)
  (let* ((data (sb-fasl::gspace-data space))
         (base (sb-fasl::gspace-byte-address space))
         (huge (and (/= type 5) (> bytes (arena-field space sb-vm::huge-object-threshold))))
         (request (if huge bytes (arena-field space sb-vm::growth-amount)))
         (length (+ request (arena-field space length)))
         (hidden (= (arena-field space sb-vm::hidden) sb-vm:nil-value))
         (alignment (if hidden 4096 16))
         (block (sb-fasl::round-up (ash (sb-fasl::gspace-free-word-index space) word-shift)
                                    alignment))
         (start (sb-fasl::round-up (+ block 40) alignment))
         (alloc-size (if huge (+ request (if hidden (* 3 4096) 56)) request))
         (limit (* (floor (+ block alloc-size) alignment) alignment)))
    (when (or (> length (arena-field space sb-vm::size-limit)) (> (+ start bytes) limit))
      (error "Arena growth limit exceeded"))
    (sb-fasl::expand-bigvec data (+ block alloc-size))
    (setf (sb-fasl::gspace-free-word-index space) (ash (+ block alloc-size) (- word-shift))
          (arena-field space length) length
          (sb-fasl::bvref-word data block) (+ base start)
          (sb-fasl::bvref-word data (+ block 8)) (+ base limit)
          (sb-fasl::bvref-word data (+ block 16)) 0
          (sb-fasl::bvref-word data (+ block 24)) (+ base start)
          (sb-fasl::bvref-word data (+ block 32)) 0)
    (cond (huge
           (setf (sb-fasl::bvref-word data (+ block 16)) (arena-field space sb-vm::huge-objects)
                 (arena-field space sb-vm::huge-objects) (+ base block))
           (+ base start))
          (t
           (let ((current (- (arena-field space sb-vm::current-block) base)))
             (setf (sb-fasl::bvref-word data (+ current 16)) (+ base block)
                   (arena-field space sb-vm::current-block) (+ base block)))
           nil))))

(defun claim-arena-subrange (space bytes type)
  (let* ((data (sb-fasl::gspace-data space))
         (base (sb-fasl::gspace-byte-address space))
         (block (- (arena-field space sb-vm::current-block) base))
         (start (sb-fasl::bvref-word data block))
         (end (+ start bytes)))
    (when (> end (sb-fasl::bvref-word data (+ block n-word-bytes)))
      (let ((huge (extend-arena-block space bytes type)))
        (when huge (return-from claim-arena-subrange huge))
        (setq block (- (arena-field space sb-vm::current-block) base)
              start (sb-fasl::bvref-word data block)
              end (+ start bytes))))
    (setf (sb-fasl::bvref-word data block) end)
    (let ((filler (if (= type 5) 255 0)))
      (let ((offset (- start base)))
        (loop while (< offset (- end base)) do
          (multiple-value-bind (index first) (floor offset sb-fasl::+smallvec-length+)
            (let ((n (min (- sb-fasl::+smallvec-length+ first) (- end base offset))))
              (fill (svref (sb-fasl::bigvec-outer-vector data) index) filler
                    :start first :end (+ first n))
              (incf offset n))))))
    start))

(defun handle-arena-alloc (state slot type bytes)
  (let* ((space (allocation-state-arena state))
         (thread (allocation-state-thread state))
         (available (region-remaining thread slot)))
    (if (and (< available (if (= type 5) (* 4 +cons-bytes+) 128)) (<= bytes 65536))
        (let* ((request (+ bytes 8192)) (object (claim-arena-subrange space request type)))
          (incf (arena-field space sb-vm::bytes-wasted) available)
          (setf (sb-fasl::bvref-word thread (ash slot word-shift)) (+ object bytes)
                (sb-fasl::bvref-word thread (ash (1+ slot) word-shift)) (+ object request)
                (sb-fasl::bvref-word thread (ash (+ slot 2) word-shift)) object)
          object)
        (claim-arena-subrange space bytes type))))

; src/runtime/arena.c ARENA_BYTES_USED and ARENA_RELEASE_MEMBLKS.
(defun arena-block-usage (space head huge)
  (let ((base (sb-fasl::gspace-byte-address space))
        (data (sb-fasl::gspace-data space)) (total 0))
    (loop while (plusp head) do
      (let ((pos (- head base)))
        (incf total (- (sb-fasl::bvref-word data (+ pos (if huge 8 0)))
                       (sb-fasl::bvref-word data (+ pos 24))))
        (setq head (sb-fasl::bvref-word data (+ pos 16)))))
    total))

(defun arena-usage (space)
  (+ (arena-block-usage space (arena-field space sb-vm::first-block) nil)
     (arena-block-usage space (arena-field space sb-vm::huge-objects) t)))

(defun release-arena-blocks (space)
  (let* ((base (sb-fasl::gspace-byte-address space))
         (data (sb-fasl::gspace-data space))
         (size (arena-field space sb-vm::original-size))
         (first (arena-field space sb-vm::first-block))
         (pos (- first base)))
    ;; The private model uses a single BIGVEC for both block chains.
    (setf (sb-fasl::bigvec-outer-vector data)
          (subseq (sb-fasl::bigvec-outer-vector data) 0 (ceiling size sb-fasl::+smallvec-length+))
          (sb-fasl::gspace-free-word-index space) (ash size (- word-shift))
          (arena-field space sb-vm::current-block) first
          (sb-fasl::bvref-word data pos) (sb-fasl::bvref-word data (+ pos 24))
          (sb-fasl::bvref-word data (+ pos 16)) 0
          (arena-field space sb-vm::huge-objects) 0
          (arena-field space length) size)))

; Compile the original source operations under the XC reader. Adapt only
; the arena slot access and the two alien calls to model addresses.
(defun lower-arena-form (form)
  (cond ((atom form) form)
        ((eq (car form) 'quote) form)
        ((eq (car form) 'sb-alien:alien-funcall)
         (destructuring-bind (op (external name type) (address arena)) form
           (declare (ignore op type))
           (assert (and (eq external 'sb-alien:extern-alien)
                        (eq address 'sb-kernel:get-lisp-obj-address)))
           (cond ((equal name "arena_bytes_used") (list 'arena-usage arena))
                 ((equal name "arena_release_memblks") (list 'release-arena-blocks arena))
                 (t (error "Unknown arena foreign call ~S" name)))))
        ((eq (car form) 'sb-vm::arena-hidden)
         `(let ((flag (arena-field ,(second form) sb-vm::hidden)))
            (and (not (zerop flag)) (/= flag sb-vm:nil-value))))
        ((and (eq (car form) 'setf) (consp (second form))
              (eq (caadr form) 'sb-vm::arena-exhausted))
         (assert (and (= (length form) 3) (null (third form))))
         `(setf (arena-field ,(cadadr form) sb-vm::exhausted) sb-vm:nil-value))
        ((member (car form) '(sb-vm::arena-link sb-vm::arena-token sb-vm::arena-bytes-wasted))
         (list 'arena-field (second form)
               (find-symbol (subseq (symbol-name (car form)) 6) "SB-VM")))
        (t (mapcar #'lower-arena-form form))))

(defun install-arena-operations ()
  (with-open-file (s "obj/lispect/new-arena.cl")
    (let ((*package* (find-package "SB-VM"))
          (*readtable* sb-cold:*xc-readtable*))
      (read s)
      (assert (eq (second (read s)) 'sb-vm::new-arena))
      (dolist (pair '((sb-vm::arena-bytes-used . arena-bytes-used)
                      (sb-vm::rewind-arena . rewind-arena)))
        (let ((form (read s)))
          (assert (eq (second form) (car pair)))
          (compile (cdr pair)
                   `(lambda ,(third form) ,@(mapcar #'lower-arena-form (cdddr form)))))))))
(install-arena-operations)
