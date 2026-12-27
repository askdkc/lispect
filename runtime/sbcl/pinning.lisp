; SBCL 2.6.11 src/runtime/gencgc.c PIN-OBJECT, SCAN-EXPLICIT-PINS,
; MOVE-PINNED-PAGES-TO-NEWSPACE. See compiler/sbcl/COPYING and CREDITS.
; Regions here are independent malloc allocations. Keep backing memory
; for a pinned object, but scan only exact object addresses in that region.
; The old and nursery spaces resume bump allocation on fresh backing.
; 320: weak pointer to the nonmoving CL image. 328,352,376: buffers of
; active pins, retained objects, and detached (base,limit) pairs.
; 400: code-page pin flag. 408,416: pin-list traversal scratch.
(defun p_sb_watch ((d i64) (image i64)) i64
  (sb_init)
  (sb_put 320 (obj image)) (number_out d 0))
(defun sb_pin_has ((buffer i64) (word i64)) bool
  (and (/= (sb_get (+ buffer 8)) 0)
       (/= (fold (i 0 (sb_get (+ buffer 8))) (yes 0)
             (if (= word (field (sb_get buffer) (* i 8))) 1 yes)) 0)))
(defun sb_pin_add ((buffer i64) (word i64)) i64
  (when (and (sb_managed word) (not (sb_pin_has buffer word))) (sb_record buffer word)) 0)
(defun sb_pin_bound ((frame i64) (key i64)) i64
  (let* ((cursor (+ (global 176) 408)))
    (st cursor frame)
    (while (and (/= (ld cursor) 0) (not (sb_managed (ld cursor)))
                (>= (field (ld cursor) 32) 2) (not (equal_text (text (+ (ld cursor) 56)) key)))
      (st cursor (obj (item (field (ld cursor) 80) 1))))
    (if (and (/= (ld cursor) 0) (not (sb_managed (ld cursor))) (>= (field (ld cursor) 32) 2))
      (let* ((cell (obj (field (ld cursor) 80))))
        (if (and (sb_managed cell) (= (sb_kind cell) vm:value-cell-widetag))
          (field (sb_base cell) 8) 0)) 0)))
(defun sb_pin_next ((word i64)) i64
  (if (and (sb_managed word) (= (logand word 15) vm:list-pointer-lowtag))
    (field (sb_base word) 8) 0))
(defun sb_pin_prepare () i64
  (sb_put 336 0) (sb_put 400 0)
  (when (/= (sb_get 320) 0)
    (let* ((frame (obj (item (field (sb_get 320) 80) 4)))
           (list0 (sb_pin_bound frame (addr "sb-vm::*pinned-objects*")))
           (code (sb_pin_bound frame (addr "sb-kernel::*gc-pin-code-pages*"))))
      (sb_put 400 (if (= (logand code 3) 2) 1 0))
      (sb_put 408 list0) (sb_put 416 list0)
      (while (and (sb_managed (sb_get 408)) (= (logand (sb_get 408) 15) vm:list-pointer-lowtag))
        (sb_pin_add 328 (ld (sb_base (sb_get 408))))
        (sb_put 408 (sb_pin_next (sb_get 408)))
        (sb_put 416 (sb_pin_next (sb_pin_next (sb_get 416))))
        (when (= (sb_get 408) (sb_get 416)) (sb_put 408 0))))) 0)
(defun sb_pin_bytes () i64
  (fold (i 0 (sb_get 360)) (sum 0)
    (let* ((word (field (sb_get 352) (* i 8))))
      (if (sb_pin_has 328 word) sum (+ sum (sb_object_bytes (sb_base word)))))))
(defun sb_pin_scan_one ((word i64)) i64
  (let* ((p (sb_base word)) (slots (sb_first p)))
    (fold (i 0 (sb_refs p)) (k 0) (sb_scav_word (+ slots (* i 8))) 0)))
(defun sb_pin_scan ((major bool)) i64
  (fold (i 0 (sb_get 336)) (k 0) (sb_pin_scan_one (field (sb_get 328) (* 8 i))) 0)
  ; Released objects in detached buffers are old until the next full GC.
  (unless major
    (fold (i 0 (sb_get 360)) (k 0)
      (let* ((word (field (sb_get 352) (* i 8))))
        (unless (sb_pin_has 328 word) (sb_pin_scan_one word))) 0))
  (when (and major (/= (sb_get 400) 0))
    (sb_put 408 (global 24))
    (while (/= (sb_get 408) 0)
      (let* ((o (sb_get 408)))
        (when (< (field o 48) 0) (sb_mark_host o))
        (sb_put 408 (ld o))))) 0)
(defun sb_pin_range ((start i64) (limit i64)) bool
  (and (/= start 0)
       (/= (fold (i 0 (sb_get 336)) (yes 0)
             (if (sb_region_contains start limit (field (sb_get 328) (* i 8))) 1 yes)) 0)))
(defun sb_pin_detach ((start i64) (limit i64)) bool
  (if (sb_pin_range start limit)
    (progn (sb_record 376 start) (sb_record 376 limit) true)
    false))
(defun sb_pin_retire () i64
  (let* ((regions (sb_get 376))
         (used (fold (i 0 (/ (sb_get 384) 2)) (n 0)
                 (let* ((p (+ regions (* 16 i))) (base (ld p)) (limit (field p 8)))
                   (if (sb_pin_range base limit)
                     (let* ((q (+ regions (* 16 n)))) (st q base) (st (+ q 8) limit) (+ n 1))
                     (progn (sys_free base) n))))))
    (sb_put 384 (* used 2)) (sb_put 360 0)))
(defun sb_pin_finish ((major bool)) i64
  (when major (sb_pin_retire))
  (fold (i 0 (sb_get 336)) (k 0)
    (let* ((word (field (sb_get 328) (* 8 i))))
      (when (or major (not (sb_old word))) (sb_pin_add 352 word))) 0)
  (fold (i 0 2) (k 0)
    (let* ((offset (* i 8)) (start (sb_get offset)))
      (when (sb_pin_detach start (+ start (sb_get 16)))
        (sb_put offset (sb_space (sb_get 16))))) 0)
  (when major
    (unless (sb_pin_detach (sb_get 24) (sb_get 32)) (sys_free (sb_get 24)))) 0)
(defun sb_pin_release () i64
  (sb_put 336 0) (sb_pin_retire)
  (sys_free (sb_get 328)) (sys_free (sb_get 352)) (sys_free (sb_get 376)) 0)
