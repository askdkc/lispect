; SBCL 2.6.11 src/runtime/{alloc.c,gencgc-alloc-region.h,gencgc.c}
; and src/assembly/arm64/tramps.lisp. CMUCL, Carnegie Mellon University.
; See compiler/sbcl/COPYING and CREDITS.
; Single-threaded target memory, separate from the Lispect host collector.
(in-package "LISPECT-CORE")

(defstruct allocation-state space pages thread (allocated 0) limit
  arena arenas (mixed-page-hint -1) (cons-page-hint -1)
  tls-end core-bytes interval (auto-trigger 0) pending-handler blocked-deferrables)
(defconstant +cons-bytes+ (* sb-vm:cons-size n-word-bytes))
(defconstant +cons-page-bytes+ (* sb-vm::max-conses-per-page +cons-bytes+))

; src/compiler/generic/{parms,genesis}.lisp: WRITE-THREAD-INIT and
; WRITE-STATIC-SYMBOLS. Embedded thread slots keep their own offsets.
(defun interface-tls-layout ()
  (let* ((slots (sb-vm:primitive-object-slots (sb-vm::primitive-object 'sb-vm::thread)))
         (next sb-vm::primitive-thread-object-length))
    (mapcar (lambda (binding)
              (let* ((sym (if (consp binding) (car binding) binding))
                     (value (and (consp binding) (second binding)))
                     (slot (find sym slots :key #'sb-vm:slot-special))
                     (index (if slot (sb-vm:slot-offset slot) (prog1 next (incf next)))))
                (list sym (ash index word-shift)
                      (ecase value
                        ((nil) sb-vm:nil-value)
                        ((t) (+ sb-vm:nil-value (sb-vm:static-symbol-offset t)))
                        (0 0)))))
            sb-vm::per-thread-c-interface-symbols)))

(defparameter *interface-tls* (interface-tls-layout))
(defparameter *pending-offset* (second (assoc 'sb-kernel:*gc-pending* *interface-tls*)))
(defparameter *inhibit-offset* (second (assoc 'sb-kernel:*gc-inhibit* *interface-tls*)))
(defconstant +pa-offset+ (ash sb-vm::thread-pseudo-atomic-bits-slot word-shift))

(defun initialize-thread-interface (thread)
  (dolist (entry *interface-tls*)
    (setf (sb-fasl::bvref-word thread (second entry)) (third entry))))

; src/runtime/gengc.inc TRIGGER_GC, pseudo-atomic.h and ARM64
; macros.lisp. The pending interrupt belongs to the target thread.
(defun request-target-gc (state)
  (let ((thread (allocation-state-thread state)))
    (when (= (sb-fasl::bvref-word thread *pending-offset*) sb-vm:nil-value)
      (setf (sb-fasl::bvref-word thread *pending-offset*)
            (+ sb-vm:nil-value (sb-vm:static-symbol-offset t)))
      (when (= (sb-fasl::bvref-word thread *inhibit-offset*) sb-vm:nil-value)
        (setf (sb-fasl::bvref-word thread +pa-offset+)
              (logior (sb-fasl::bvref-word thread +pa-offset+)
                      sb-vm::pseudo-atomic-interrupted-flag))
        (unless (allocation-state-pending-handler state)
          (setf (allocation-state-blocked-deferrables state) t)))
      t)))

(defun enter-target-pseudo-atomic (state)
  (setf (sb-fasl::bvref-32 (allocation-state-thread state) +pa-offset+)
        (ldb (byte 32 0) sb-vm:nil-value)))

(defun leave-target-pseudo-atomic (state)
  (let ((thread (allocation-state-thread state)))
    (setf (sb-fasl::bvref-32 thread +pa-offset+) 0)
    (not (zerop (sb-fasl::bvref-32 thread (+ +pa-offset+ 4))))))

; gencgc.c COLLECT_GARBAGE sets this threshold at the end of a GC.
; The initial value is zero, as in gengc.inc.
(defun update-auto-gc-trigger (state)
  (let* ((used (+ (allocation-state-core-bytes state) (allocation-state-allocated state)))
         (remaining (- (allocation-state-limit state) used))
         (interval (allocation-state-interval state)))
    (assert (and (not (minusp remaining)) (plusp interval)))
    (setf (allocation-state-auto-trigger state)
          (+ used (if (<= interval remaining) interval (floor remaining 2))))))

(defun check-slow-allocation (state bytes)
  (let ((trigger (allocation-state-auto-trigger state)))
    (when (and (plusp trigger)
               (> (+ (allocation-state-core-bytes state) (allocation-state-allocated state)
                     (if (>= bytes (allocation-state-interval state)) bytes 0))
                  trigger))
      (request-target-gc state))))

(defun reset-region (thread slot)
  (setf (sb-fasl::bvref-word thread (ash slot word-shift)) #x1000
        (sb-fasl::bvref-word thread (ash (1+ slot) word-shift)) #x1000
        (sb-fasl::bvref-word thread (ash (+ slot 2) word-shift)) 0))

(defun open-allocation-state (image spaces &optional (limit sb-vm::default-dynamic-space-size)
                              (tls-end (+ n-word-bytes (reduce #'max *interface-tls* :key #'second))))
  (let* ((space (find dynamic-core-space-id spaces :key #'sb-fasl::gspace-identifier))
         (ptes (core-image-pages image))
         (count (length ptes))
         (thread (sb-fasl::make-bigvec tls-end)))
    (assert (and (zerop (mod tls-end n-word-bytes))
                 (> tls-end (reduce #'max *interface-tls* :key #'second))))
    (loop for offset from (ash sb-vm::primitive-thread-object-length word-shift)
          below tls-end by n-word-bytes
          do (setf (sb-fasl::bvref-word thread offset) sb-ext:most-positive-word))
    (assert (= count (ceiling (ash (sb-fasl::gspace-free-word-index space) word-shift)
                              sb-vm:gencgc-page-bytes)))
    (dolist (slot (list sb-vm::thread-boxed-tlab-slot sb-vm::thread-cons-tlab-slot
                        sb-vm::thread-mixed-tlab-slot sb-vm::thread-symbol-tlab-slot
                        sb-vm::thread-sys-mixed-tlab-slot sb-vm::thread-sys-cons-tlab-slot))
      (reset-region thread slot))
    (initialize-thread-interface thread)
    (make-allocation-state :space space :thread thread :limit limit :tls-end tls-end
      :core-bytes (core-image-bytes-allocated image)
      :interval (max (* 1024 1024) (floor limit 20))
      :pages (make-array count :adjustable t :fill-pointer count :initial-contents ptes))))

(defun region-slot (type sys)
  (ecase sys
    (0 (ecase type (5 sb-vm::thread-cons-tlab-slot) (3 sb-vm::thread-mixed-tlab-slot)))
    (2 (ecase type (5 sb-vm::thread-sys-cons-tlab-slot) (3 sb-vm::thread-sys-mixed-tlab-slot)))))

(defun region-remaining (thread slot)
  (- (sb-fasl::bvref-word thread (ash (1+ slot) word-shift))
     (sb-fasl::bvref-word thread (ash slot word-shift))))

(defun account-region (state start free type)
  (let* ((base (sb-fasl::gspace-byte-address (allocation-state-space state)))
         (first (floor (- start base) sb-vm:gencgc-page-bytes))
         (remaining (+ (- free start) (mod (- start base) sb-vm:gencgc-page-bytes))))
    (loop for i from first while (plusp remaining) do
      (let ((page (aref (allocation-state-pages state) i))
            (used (min remaining sb-vm:gencgc-page-bytes)))
        (assert (= (sb-fasl::lispect-core-page-type page) (logior 32 type)))
        (setf (sb-fasl::lispect-core-page-type page) type
              (sb-fasl::lispect-core-page-words-used page) (ash used (- word-shift)))
        (decf remaining used)))
    (incf (allocation-state-allocated state) (- free start))))

(defun close-region (state type sys)
  (let* ((thread (allocation-state-thread state))
         (slot (region-slot type sys))
         (start (sb-fasl::bvref-word thread (ash (+ slot 2) word-shift)))
         (free (sb-fasl::bvref-word thread (ash slot word-shift))))
    (when (plusp start)
      (if (= start free)
          (let* ((index (floor (- start (sb-fasl::gspace-byte-address (allocation-state-space state)))
                               sb-vm:gencgc-page-bytes))
                 (pages (allocation-state-pages state)) (page (aref pages index)))
            (if (zerop (sb-fasl::lispect-core-page-words-used page))
                (setf (aref pages index) nil)
                (setf (sb-fasl::lispect-core-page-type page) type)))
          (account-region state start free type))
      (reset-region thread slot))))

(defun claim-generation-zero-pages (state bytes type)
  (let* ((space (allocation-state-space state))
         (pages (allocation-state-pages state))
         (start (* (length pages) sb-vm:gencgc-page-bytes))
         (count (ceiling bytes sb-vm:gencgc-page-bytes))
         (end (+ start (* count sb-vm:gencgc-page-bytes))))
    (when (> end (allocation-state-limit state))
      (error "Target dynamic space exhausted at ~D bytes" end))
    (sb-fasl::expand-bigvec (sb-fasl::gspace-data space) end)
    (dotimes (i count)
      (vector-push-extend
       (sb-fasl::make-lispect-core-page :type (logior 32 type) :generation 0 :words-used 0
         :scan-offset (* i sb-vm:gencgc-page-bytes)) pages))
    (setf (sb-fasl::gspace-free-word-index space) (ash end (- word-shift)))
    (+ (sb-fasl::gspace-byte-address space) start)))

; FIND_SINGLE_PAGE for a private nursery. No mutators or protected
; cards can share this thread's generation-zero pages.
(defun find-cons-page (state bytes)
  (let ((pages (allocation-state-pages state))
        (allowance (ash (- +cons-page-bytes+ bytes) (- word-shift))))
    (dotimes (i (length pages))
      (let ((page (aref pages i)))
        (when (or (not page)
                  (and (= (sb-fasl::lispect-core-page-type page) 5)
                       (zerop (sb-fasl::lispect-core-page-generation page))
                       (<= (sb-fasl::lispect-core-page-words-used page) allowance)))
          (return i))))))

(defun open-cons-page (state bytes)
  (let ((index (find-cons-page state bytes)))
    (if index
        (let* ((pages (allocation-state-pages state))
               (page (or (aref pages index)
                         (setf (aref pages index)
                               (sb-fasl::make-lispect-core-page :type 5 :generation 0
                                 :words-used 0 :scan-offset 0)))))
          (setf (sb-fasl::lispect-core-page-type page) (logior 32 5))
          (+ (sb-fasl::gspace-byte-address (allocation-state-space state))
             (* index sb-vm:gencgc-page-bytes)
             (ash (sb-fasl::lispect-core-page-words-used page) word-shift)))
        (claim-generation-zero-pages state bytes 5))))

(defun fill-region (state type sys bytes)
  (let* ((thread (allocation-state-thread state))
         (slot (region-slot type sys))
         (start (if (= type 5) (open-cons-page state bytes)
                    (claim-generation-zero-pages state bytes type)))
         (capacity (if (= type 5)
                       (- +cons-page-bytes+ (mod start sb-vm:gencgc-page-bytes))
                       (sb-fasl::round-up bytes sb-vm:gencgc-page-bytes))))
    (setf (sb-fasl::bvref-word thread (ash slot word-shift)) start
          (sb-fasl::bvref-word thread (ash (1+ slot) word-shift)) (+ start capacity)
          (sb-fasl::bvref-word thread (ash (+ slot 2) word-shift)) start)
    start))

(defun allocate-target (state type sys bytes)
  (unless (and (plusp bytes) (zerop (logand bytes sb-vm:lowtag-mask))
               (or (/= type 5) (and (zerop sys) (allocation-state-arena state))
                   (<= bytes +cons-page-bytes+)))
    (error "Invalid allocation size ~D" bytes))
  (let* ((thread (allocation-state-thread state))
         (slot (region-slot type sys))
         (offset (ash slot word-shift))
         (address (sb-fasl::bvref-word thread offset)))
    (when (<= bytes (region-remaining thread slot))
      (setf (sb-fasl::bvref-word thread offset) (+ address bytes))
      (return-from allocate-target address))
    (when (and (zerop sys) (allocation-state-arena state))
      (return-from allocate-target (handle-arena-alloc state slot type bytes)))
    (check-slow-allocation state bytes)
    (when (>= bytes sb-vm:large-object-size)
      (let* ((large (logior type 16))
             (base (claim-generation-zero-pages state bytes large)))
        (account-region state base (+ base bytes) large)
        (return-from allocate-target base)))
    (close-region state type sys)
    (let ((base (fill-region state type sys bytes)))
      (setf (sb-fasl::bvref-word thread offset) (+ base bytes))
      (when (and (zerop sys)
                 (<= (region-remaining thread slot) (if (= type 5) +cons-bytes+ (* 4 n-word-bytes))))
        (close-region state type sys)
        (fill-region state type sys (if (= type 5) (* 4 n-word-bytes) (* 6 n-word-bytes))))
      base)))

(defun alloc (state bytes sys) (allocate-target state 3 sys bytes))
(defun alloc-list (state bytes sys) (allocate-target state 5 sys bytes))

; ARM64's LISTIFY-&REST trampoline passes the first context word in
; NL0, the context byte count in NL1, and 0 or 2 in NL2. Traverse the
; context upward as in the non-C_STACK_IS_CONTROL_STACK entry point.
(defun listify-rest-arg (state context context-bytes sys)
  (unless (and (not (minusp context-bytes)) (zerop (mod context-bytes n-word-bytes)))
    (error "Invalid rest argument context length ~D" context-bytes))
  (let* ((thread (allocation-state-thread state))
         (arena (and (zerop sys) (allocation-state-arena state)))
         (remaining (* context-bytes sb-vm:cons-size))
         (available (if arena remaining (region-remaining thread (region-slot 5 sys))))
         (request (if (zerop available) +cons-page-bytes+ available))
         (space (or arena (allocation-state-space state)))
         (result sb-vm:nil-value) (tail nil) (source 0))
    (loop while (plusp remaining) do
      (let* ((bytes (min request remaining))
             (base (alloc-list state bytes sys))
             (tagged (+ base sb-vm:list-pointer-lowtag)))
        (if tail (setf (sb-fasl::sap-ref-64 tail n-word-bytes) tagged)
            (setq result tagged))
        (loop for addr from base below (+ base bytes) by +cons-bytes+ do
          (setq tail (sb-fasl::make-model-sap addr space))
          (setf (sb-fasl::sap-ref-64 tail 0) (sb-fasl::sap-ref-64 context source)
                (sb-fasl::sap-ref-64 tail n-word-bytes)
                (+ addr +cons-bytes+ sb-vm:list-pointer-lowtag))
          (incf source n-word-bytes))
        (decf remaining bytes)
        (setq request +cons-page-bytes+)))
    (when tail (setf (sb-fasl::sap-ref-64 tail n-word-bytes) sb-vm:nil-value))
    result))
