; Heap control programs. Each parameter is a nullary, lexically scoped
; capability. No address, Lisp_Object or mark-stack slot escapes its owner.
; The Emacs backend specializes these calls at build time so a collection
; needs neither a Lispect heap nor a second garbage collector.

(defun heap-allocate ((zero (fn () bool)) (clear (fn () unit))
                      (raw (fn () unit)) (failed (fn () bool))
                      (oom (fn () unit)) (tracked (fn () bool))
                      (register (fn () unit)) (probe (fn () unit))) unit
  (if (funcall zero) (funcall clear) (funcall raw))
  (when (funcall failed) (funcall oom))
  (when (funcall tracked) (funcall register))
  (funcall probe))

(defun heap-release ((owned (fn () bool)) (lookup-block (fn () unit))
                     (release (fn () unit)) (forget (fn () unit))) unit
  (when (funcall owned)
    (funcall lookup-block)
    (funcall release)
    (funcall forget)))

(defun heap-slot ((reusable (fn () bool)) (take (fn () unit))
                  (full (fn () bool)) (refill (fn () unit))
                  (valid (fn () bool)) (abort-slot (fn () unit))
                  (claim (fn () unit))) unit
  (if (funcall reusable)
      (funcall take)
      (progn
        (when (funcall full) (funcall refill))
        (unless (funcall valid) (funcall abort-slot))
        (funcall claim))))

(defun heap-push ((full (fn () bool)) (grow (fn () unit))
                  (room (fn () bool)) (bad (fn () unit))
                  (publish (fn () unit))) unit
  (when (funcall full) (funcall grow))
  (unless (funcall room) (funcall bad))
  (funcall publish))

(defun heap-pop ((single (fn () bool)) (pop-one (fn () unit))
                 (skip (fn () unit)) (valid (fn () bool))
                 (bad (fn () unit)) (take (fn () unit))
                 (empty (fn () bool)) (drop (fn () unit))) unit
  (if (funcall single)
      (funcall pop-one)
      (progn
        (funcall skip)
        (unless (funcall valid) (funcall bad))
        (funcall take)
        (when (funcall empty) (funcall drop)))))

; Never cross a quit checkpoint or allocate while publishing a fresh run.
(defun heap-fill ((more (fn () bool)) (fresh (fn () bool))
                  (fill (fn () unit)) (one (fn () unit))) unit
  (while (funcall more)
    (if (funcall fresh) (funcall fill) (funcall one))))

; Keep each nested mark request above its caller's stack watermark.
; Follow cons edges in depth-first order without recursion.
(defun heap-mark ((pending (fn () bool)) (pop (fn () unit))
                  (visit (fn () unit)) (cons-cell (fn () bool))
                  (group (fn () bool)) (marked (fn () bool)) (mark (fn () unit))
                  (immediate (fn () bool)) (remember (fn () unit))
                  (has-tail (fn () bool)) (push-tail (fn () unit))
                  (tail (fn () unit)) (head (fn () unit))
                  (finish (fn () unit)) (other (fn () unit))) unit
  (while (funcall pending)
    (funcall pop)
    (funcall visit)
    (while (funcall cons-cell)
      (if (funcall group)
          (if (funcall has-tail) (funcall tail) (funcall finish))
          (if (funcall marked)
              (funcall finish)
              (progn
                (funcall mark)
                (if (funcall immediate)
                    (progn
                      (funcall remember)
                      (if (funcall has-tail) (funcall tail) (funcall finish)))
                    (progn
                      (when (funcall has-tail) (funcall push-tail))
                      (funcall head)))))))
    (funcall other)))

; Marking can prepend more weak tables. Drain just the new prefix before
; restarting the full pass. Only an unchanged full pass permits pruning.
(defun heap-weak ((restart (fn () unit)) (next (fn () bool))
                  (propagate (fn () unit)) (changed (fn () bool))
                  (discovered (fn () bool)) (extend (fn () unit))
                  (more (fn () bool)) (unlink (fn () unit))
                  (prune (fn () unit))) unit
  (funcall restart)
  (while (funcall next) (funcall propagate))
  (while (funcall changed)
    (if (funcall discovered) (funcall extend) (funcall restart))
    (while (funcall next) (funcall propagate)))
  (while (funcall more)
    (funcall unlink)
    (funcall prune)))

; Decide whole-block retirement before touching any dead payload.
; Never link discarded cells into the free list.
(defun heap-sweep-blocks ((reset (fn () unit)) (block (fn () bool))
                          (begin (fn () unit)) (more (fn () bool))
                          (read-marks (fn () unit)) (dead (fn () bool))
                          (reclaim (fn () unit)) (discard (fn () bool))
                          (detach (fn () unit)) (release (fn () unit))
                          (retain (fn () unit)) (stats (fn () unit))) unit
  (funcall reset)
  (while (funcall block)
    (funcall begin)
    (if (funcall discard)
        (progn (funcall detach) (funcall release))
        (progn
          (while (funcall more)
            (funcall read-marks)
            (while (funcall dead) (funcall reclaim)))
          (funcall retain))))
  (funcall stats))

(defun heap-collect ((roots (fn () unit)) (fonts (fn () unit))
                     (undo (fn () unit)) (queue (fn () unit))
                     (finalizers (fn () unit)) (weak (fn () unit))
                     (drained (fn () bool)) (bad (fn () unit))
                     (sweep (fn () unit)) (unmark (fn () unit))) unit
  (funcall roots)
  (funcall fonts)
  (funcall undo)
  (funcall queue)
  (funcall finalizers)
  (funcall weak)
  (unless (funcall drained) (funcall bad))
  (funcall sweep)
  (funcall unmark))

(defun heap-sweep ((strings (fn () unit)) (check (fn () unit))
                   (conses (fn () unit)) (floats (fn () unit))
                   (intervals (fn () unit)) (symbols (fn () unit))
                   (buffers (fn () unit)) (vectors (fn () unit))
                   (dump (fn () unit))) unit
  (funcall strings)
  (funcall check)
  (funcall conses)
  (funcall floats)
  (funcall intervals)
  (funcall symbols)
  (funcall buffers)
  (funcall vectors)
  (funcall dump)
  (funcall check))

; Only arenas with at least one vacant slot are on the availability list.
; An empty arena is detached before its last backing allocation is freed.
(defun heap-pool-take ((empty (fn () bool)) (create (fn () unit))
                       (select (fn () unit)) (claimable (fn () bool))
                       (bad (fn () unit)) (claim (fn () unit))
                       (full (fn () bool)) (detach (fn () unit))
                       (expose (fn () unit))) unit
  (when (funcall empty) (funcall create))
  (funcall select)
  (unless (funcall claimable) (funcall bad))
  (funcall claim)
  (when (funcall full) (funcall detach))
  (funcall expose))

(defun heap-pool-return ((owned (fn () bool)) (bad (fn () unit))
                         (retire (fn () unit)) (full (fn () bool))
                         (attach (fn () unit)) (drop (fn () unit))
                         (empty (fn () bool)) (detach (fn () unit))
                         (destroy (fn () unit))) unit
  (unless (funcall owned) (funcall bad))
  (funcall retire)
  (when (funcall full) (funcall attach))
  (funcall drop)
  (when (funcall empty)
    (funcall detach)
    (funcall destroy)))

(defun heap-vector ((valid (fn () bool)) (bad (fn () unit))
                    (exact (fn () bool)) (take (fn () unit))
                    (start (fn () unit)) (vacant (fn () bool))
                    (advance (fn () unit)) (found (fn () bool))
                    (split (fn () unit)) (create (fn () unit))
                    (fits (fn () bool)) (publish (fn () unit))) unit
  (unless (funcall valid) (funcall bad))
  (if (funcall exact)
      (funcall take)
      (progn
        (funcall start)
        (while (funcall vacant) (funcall advance))
        (if (funcall found) (funcall split) (funcall create))
        (when (funcall fits) (funcall publish)))))

; Visit every vector once. Clean up adjacent dead objects individually
; before publishing one coalesced slot or retiring the entire block.
(defun heap-sweep-vectors ((block (fn () bool)) (begin (fn () unit))
                           (inside (fn () bool)) (live (fn () bool))
                           (retain (fn () unit)) (start-run (fn () unit))
                           (dead (fn () bool)) (cleanup (fn () unit))
                           (whole (fn () bool)) (discard (fn () unit))
                           (publish (fn () unit)) (advance (fn () unit))
                           (large (fn () bool)) (keep-large (fn () unit))
                           (drop-large (fn () unit))) unit
  (while (funcall block)
    (funcall begin)
    (while (funcall inside)
      (if (funcall live)
          (funcall retain)
          (progn
            (funcall start-run)
            (funcall cleanup)
            (while (funcall dead) (funcall cleanup))
            (unless (funcall whole) (funcall publish)))))
    (if (funcall whole) (funcall discard) (funcall advance)))
  (while (funcall large)
    (if (funcall live) (funcall keep-large) (funcall drop-large))))

(defun heap-string ((empty (fn () bool)) (new-block (fn () unit))
                    (more (fn () bool)) (link (fn () unit))
                    (seal (fn () unit)) (take (fn () unit))) unit
  (when (funcall empty)
    (funcall new-block)
    (while (funcall more) (funcall link))
    (funcall seal))
  (funcall take))

(defun heap-sweep-cells ((block (fn () bool)) (begin (fn () unit))
                         (inside (fn () bool)) (load-cell (fn () unit))
                         (live (fn () bool)) (retain (fn () unit))
                         (cleanup (fn () unit)) (recycle (fn () unit))
                         (empty (fn () bool)) (discard (fn () unit))
                         (advance (fn () unit))) unit
  (while (funcall block)
    (funcall begin)
    (while (funcall inside)
      (funcall load-cell)
      (if (funcall live)
          (funcall retain)
          (progn (funcall cleanup) (funcall recycle))))
    (if (funcall empty) (funcall discard) (funcall advance))))

(defun heap-string-bytes ((large (fn () bool)) (dedicated (fn () unit))
                          (need-block (fn () bool)) (refill (fn () unit))
                          (reserve (fn () unit)) (clear (fn () bool))
                          (zero (fn () unit)) (commit (fn () unit))) unit
  (if (funcall large)
      (funcall dedicated)
      (progn
        (when (funcall need-block) (funcall refill))
        (funcall reserve)
        (when (funcall clear) (funcall zero))))
  (funcall commit))

; Hold the source extent through an overlapping move. Publish the back
; pointer before advancing the source cursor or freeing any old blocks.
(defun heap-compact ((any (fn () bool)) (init (fn () unit))
                     (block (fn () bool)) (begin (fn () unit))
                     (more (fn () bool)) (read-size (fn () unit))
                     (live (fn () bool)) (fits (fn () bool))
                     (rotate (fn () unit)) (moving (fn () bool))
                     (copy-bytes (fn () unit)) (relink (fn () unit))
                     (advance-to (fn () unit)) (advance-from (fn () unit))
                     (advance-block (fn () unit)) (trim (fn () unit))
                     (release (fn () unit)) (commit (fn () unit))) unit
  (when (funcall any)
    (funcall init)
    (while (funcall block)
      (funcall begin)
      (while (funcall more)
        (funcall read-size)
        (when (funcall live)
          (unless (funcall fits) (funcall rotate))
          (when (funcall moving)
            (funcall copy-bytes)
            (funcall relink))
          (funcall advance-to))
        (funcall advance-from))
      (funcall advance-block))
    (funcall trim)
    (while (funcall block) (funcall release)))
  (funcall commit))
