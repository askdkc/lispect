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
    (funcall forget)
    (funcall release)))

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

; Region keys are half-open ranges. A lookup never modifies the sentinel.

(defun heap-find-region
    ((outside (fn () bool))
     (miss (fn () unit))
     (present (fn () bool))
     (before (fn () bool))
     (left (fn () unit))
     (after (fn () bool))
     (right (fn () unit))
     (hit (fn () unit))) unit
  (when (funcall outside) (funcall miss))
  (while (funcall present)
    (if (funcall before) (funcall left) (if (funcall after) (funcall right) (funcall hit))))
  (funcall miss))

(defun heap-insert-region
    ((invalid (fn () bool))
     (reject (fn () unit))
     (present (fn () bool))
     (remember (fn () unit))
     (before (fn () bool))
     (after (fn () bool))
     (left (fn () unit))
     (right (fn () unit))
     (create (fn () unit))
     (below (fn () bool))
     (lower (fn () unit))
     (higher (fn () bool))
     (raise (fn () unit))
     (child (fn () bool))
     (first (fn () bool))
     (link-left (fn () unit))
     (link-right (fn () unit))
     (root (fn () unit))
     (balance (fn () unit))) unit
  (when (funcall invalid) (funcall reject))
  (while (funcall present)
    (funcall remember)
    (if (funcall before) (funcall left) (if (funcall after) (funcall right) (funcall reject))))
  (funcall create)
  (when (funcall below) (funcall lower))
  (when (funcall higher) (funcall raise))
  (if (funcall child) (if (funcall first) (funcall link-left) (funcall link-right)) (funcall root))
  (funcall balance))

(defun heap-remove-region
    ((invalid (fn () bool))
     (reject (fn () unit))
     (fork (fn () bool))
     (right (fn () unit))
     (smaller (fn () bool))
     (left (fn () unit))
     (take-left (fn () unit))
     (take-right (fn () unit))
     (parent (fn () unit))
     (child (fn () bool))
     (first (fn () bool))
     (link-left (fn () unit))
     (link-right (fn () unit))
     (root (fn () unit))
     (moved (fn () bool))
     (move (fn () unit))
     (black (fn () bool))
     (balance (fn () unit))
     (release (fn () unit))) unit
  (when (funcall invalid) (funcall reject))
  (when (funcall fork) (funcall right) (while (funcall smaller) (funcall left)))
  (if (funcall smaller) (funcall take-left) (funcall take-right))
  (funcall parent)
  (if (funcall child) (if (funcall first) (funcall link-left) (funcall link-right)) (funcall root))
  (when (funcall moved) (funcall move))
  (when (funcall black) (funcall balance))
  (funcall release))

(defun heap-repair-insert
    ((conflict (fn () bool))
     (orient (fn () unit))
     (red (fn () bool))
     (recolor (fn () unit))
     (ascend (fn () unit))
     (inside (fn () bool))
     (straighten (fn () unit))
     (paint (fn () unit))
     (rotate (fn () unit))
     (finish (fn () unit))) unit
  (while (funcall conflict)
    (funcall orient)
    (if (funcall red) (progn (funcall recolor) (funcall ascend))
      (progn (when (funcall inside) (funcall straighten)) (funcall paint) (funcall rotate))))
  (funcall finish))

(defun heap-repair-delete
    ((deficit (fn () bool))
     (orient (fn () unit))
     (sibling (fn () unit))
     (missing (fn () bool))
     (reject (fn () unit))
     (red (fn () bool))
     (swap (fn () unit))
     (rotate (fn () unit))
     (both (fn () bool))
     (ascend (fn () unit))
     (far-black (fn () bool))
     (paint (fn () unit))
     (turn (fn () unit))
     (restore (fn () unit))
     (done (fn () unit))
     (finish (fn () unit))) unit
  (while (funcall deficit)
    (funcall orient) (funcall sibling) (when (funcall missing) (funcall reject))
    (when (funcall red) (funcall swap) (funcall rotate) (funcall sibling) (when (funcall missing) (funcall reject)))
    (if (funcall both) (funcall ascend)
      (progn
        (when (funcall far-black) (funcall paint) (funcall turn) (funcall sibling) (when (funcall missing) (funcall reject)))
        (funcall restore) (funcall rotate) (funcall done))))
  (funcall finish))

(defun heap-rotate
    ((invalid (fn () bool))
     (reject (fn () unit))
     (transfer (fn () unit))
     (subtree (fn () bool))
     (adopt (fn () unit))
     (parent (fn () unit))
     (child (fn () bool))
     (first (fn () bool))
     (link-left (fn () unit))
     (link-right (fn () unit))
     (root (fn () unit))
     (attach (fn () unit))) unit
  (when (funcall invalid) (funcall reject))
  (funcall transfer) (when (funcall subtree) (funcall adopt))
  (funcall parent)
  (if (funcall child) (if (funcall first) (funcall link-left) (funcall link-right)) (funcall root))
  (funcall attach))

(defun heap-scan-roots
    ((reverse (fn () bool))
     (swap (fn () unit))
     (invalid (fn () bool))
     (reject (fn () unit))
     (whole (fn () bool))
     (read (fn () unit))
     (mark (fn () unit))
     (unmask (fn () unit))
     (mark-symbol (fn () unit))
     (advance (fn () unit))) unit
  (when (funcall reverse) (funcall swap))
  (when (funcall invalid) (funcall reject))
  (while (funcall whole) (funcall read) (funcall mark) (funcall unmask) (funcall mark-symbol) (funcall advance)))

(defun heap-queue-finalizers
    ((more (fn () bool))
     (save (fn () unit))
     (live (fn () bool))
     (empty (fn () bool))
     (unlink (fn () unit))
     (enqueue (fn () unit))
     (advance (fn () unit))) unit
  (while (funcall more)
    (funcall save)
    (unless (funcall live) (unless (funcall empty) (funcall unlink) (funcall enqueue)))
    (funcall advance)))

(defun heap-mark-finalizers
    ((more (fn () bool))
     (mark (fn () unit))
     (trace (fn () unit))
     (advance (fn () unit))) unit
  (while (funcall more) (funcall mark) (funcall trace) (funcall advance)))

(defun heap-run-finalizers
    ((more (fn () bool))
     (take (fn () unit))
     (empty (fn () bool))
     (clear (fn () unit))
     (invoke (fn () unit))) unit
  (while (funcall more)
    (funcall take)
    (unless (funcall empty) (funcall clear) (funcall invoke))))

(defun heap-sweep-markers
    ((more (fn () bool))
     (live (fn () bool))
     (keep (fn () unit))
     (detach (fn () unit))
     (unlink (fn () unit))) unit
  (while (funcall more) (if (funcall live) (funcall keep) (progn (funcall detach) (funcall unlink)))))

(defun heap-sweep-large-strings
    ((more (fn () bool))
     (save (fn () unit))
     (dead (fn () bool))
     (release (fn () unit))
     (keep (fn () unit))
     (advance (fn () unit))
     (finish (fn () unit))) unit
  (while (funcall more)
    (funcall save)
    (if (funcall dead) (funcall release) (funcall keep))
    (funcall advance))
  (funcall finish))

(defun heap-candidate
    ((dump (fn () bool))
     (decode (fn () unit))
     (valid (fn () bool))
     (symbol-tag (fn () bool))
     (dump-symbol (fn () unit))
     (only (fn () bool))
     (dump-object (fn () unit))
     (lookup (fn () unit))
     (found (fn () bool))
     (symbol (fn () bool))
     (resolve (fn () unit))
     (live (fn () bool))
     (interned (fn () unit))
     (cons (fn () bool))
     (pair (fn () unit))
     (string (fn () bool))
     (text (fn () unit))
     (float (fn () bool))
     (number (fn () unit))
     (large (fn () bool))
     (vector (fn () unit))
     (block (fn () bool))
     (small (fn () unit))
     (opaque (fn () bool))
     (skip (fn () unit))
     (bad (fn () unit))
     (mark (fn () unit))) unit
  (if (funcall dump)
    (progn
      (funcall decode)
      (when (funcall valid)
        (if (funcall symbol-tag) (funcall dump-symbol) (unless (funcall only) (funcall dump-object)))))
    (progn
      (funcall lookup)
      (when (funcall found)
        (if (funcall symbol)
          (progn (funcall resolve) (when (funcall live) (funcall interned)))
          (unless (funcall only)
            (if (funcall cons) (funcall pair)
              (if (funcall string) (funcall text)
                (if (funcall float) (funcall number)
                  (if (funcall large) (funcall vector)
                    (if (funcall block) (funcall small) (if (funcall opaque) (funcall skip) (funcall bad)))))))
            (when (funcall live) (funcall mark))))))))

(defun heap-find-vector
    ((more (fn () bool))
     (measure (fn () unit))
     (inside (fn () bool))
     (free (fn () bool))
     (miss (fn () unit))
     (check (fn () unit))
     (advance (fn () unit))) unit
  (while (funcall more)
    (funcall measure)
    (when (funcall inside) (if (funcall free) (funcall miss) (funcall check)))
    (funcall advance))
  (funcall miss))

; Resolve a conservative interior address only after checking both the
; allocation extent and the initialized prefix of the containing block.
(defun heap-cell ((within (fn () bool)) (field (fn () bool))
                  (locate (fn () unit)) (readable (fn () bool))
                  (live (fn () bool)) (accept (fn () unit))) unit
  (when (funcall within)
    (when (funcall field)
      (funcall locate)
      (when (funcall readable)
        (when (funcall live) (funcall accept))))))

; After a productive sweep, follow value -> key links in the same eq
; table. Never prune here. The next full sweep checks the fixed point.
(defun heap-follow-links
    ((eligible (fn () bool)) (valid (fn () bool)) (bad (fn () unit))
     (more (fn () bool)) (seed (fn () unit)) (reachable (fn () bool))
     (pending (fn () bool)) (mark (fn () unit)) (lookup (fn () unit))
     (collision (fn () bool)) (advance (fn () unit)) (step (fn () unit))) unit
  (when (funcall eligible)
    (unless (funcall valid) (funcall bad))
    (while (funcall more)
      (funcall seed)
      (when (funcall reachable)
        (while (funcall pending)
          (funcall mark)
          (funcall lookup)
          (while (funcall collision) (funcall advance))))
      (funcall step))))

; Detach all four arrays before releasing any one of them. Tree removal
; can move a successor's record, so never retain a lookup across releases.
(defun heap-dispose-table ((empty (fn () bool)) (valid (fn () bool))
                           (bad (fn () unit)) (detach (fn () unit))
                           (index (fn () unit)) (pairs (fn () unit))
                           (links (fn () unit)) (hashes (fn () unit))) unit
  (unless (funcall empty)
    (unless (funcall valid) (funcall bad))
    (funcall detach)
    (funcall index)
    (funcall pairs)
    (funcall links)
    (funcall hashes)))

(defun heap-dispose-resource ((present (fn () bool)) (detach (fn () unit))
                              (dispose (fn () unit))) unit
  (when (funcall present)
    (funcall detach)
    (funcall dispose)))

(defun heap-unlink ((linked (fn () bool)) (consistent (fn () bool))
                    (bad (fn () unit)) (splice (fn () unit))
                    (clear (fn () unit))) unit
  (unless (funcall consistent) (funcall bad))
  (when (funcall linked) (funcall splice) (funcall clear)))

(defun heap-link ((vacant (fn () bool)) (consistent (fn () bool))
                  (bad (fn () unit)) (prepare (fn () unit))
                  (publish (fn () unit))) unit
  (unless (funcall vacant) (funcall bad))
  (unless (funcall consistent) (funcall bad))
  (funcall prepare)
  (funcall publish))

(defun heap-release-storage ((present (fn () bool)) (owned (fn () bool))
                             (bad (fn () unit)) (forget (fn () unit))
                             (debit (fn () unit)) (release (fn () unit))) unit
  (when (funcall present)
    (unless (funcall owned) (funcall bad))
    (funcall forget)
    (funcall debit)
    (funcall release)))

; Select the resource protocol once, from the saved header tag.
(defun heap-destroy
    ((invalid (fn () bool)) (bad (fn () unit))
     (is-bignum (fn () bool)) (drop-bignum (fn () unit))
     (is-overlay (fn () bool)) (drop-overlay (fn () unit))
     (is-finalizer (fn () bool)) (drop-finalizer (fn () unit))
     (is-font (fn () bool)) (drop-font (fn () unit))
     (is-thread (fn () bool)) (drop-thread (fn () unit))
     (is-mutex (fn () bool)) (drop-mutex (fn () unit))
     (is-condition (fn () bool)) (drop-condition (fn () unit))
     (is-marker (fn () bool)) (drop-marker (fn () unit))
     (is-user (fn () bool)) (drop-user (fn () unit))
     (is-parser (fn () bool)) (drop-parser (fn () unit))
     (is-query (fn () bool)) (drop-query (fn () unit))
     (is-module (fn () bool)) (drop-module (fn () unit))
     (is-unit (fn () bool)) (drop-unit (fn () unit))
     (is-subr (fn () bool)) (drop-subr (fn () unit))
     (is-table (fn () bool)) (drop-table (fn () unit))
     (is-obarray (fn () bool)) (drop-obarray (fn () unit))) unit
  (when (funcall invalid) (funcall bad))
  (when (funcall is-bignum) (funcall drop-bignum))
  (when (funcall is-overlay) (funcall drop-overlay))
  (when (funcall is-finalizer) (funcall drop-finalizer))
  (when (funcall is-font) (funcall drop-font))
  (when (funcall is-thread) (funcall drop-thread))
  (when (funcall is-mutex) (funcall drop-mutex))
  (when (funcall is-condition) (funcall drop-condition))
  (when (funcall is-marker) (funcall drop-marker))
  (when (funcall is-user) (funcall drop-user))
  (when (funcall is-parser) (funcall drop-parser))
  (when (funcall is-query) (funcall drop-query))
  (when (funcall is-module) (funcall drop-module))
  (when (funcall is-unit) (funcall drop-unit))
  (when (funcall is-subr) (funcall drop-subr))
  (when (funcall is-table) (funcall drop-table))
  (when (funcall is-obarray) (funcall drop-obarray)))

; A cons may be explicitly recycled outside GC. Check its exact start
; and live state before overwriting either word or publishing the link.
(defun heap-recycle-cons ((owned (fn () bool)) (live (fn () bool))
                          (bad (fn () unit)) (invalidate (fn () unit))
                          (publish (fn () unit)) (poison (fn () unit))) unit
  (unless (funcall owned) (funcall bad))
  (unless (funcall live) (funcall bad))
  (funcall invalidate)
  (funcall publish)
  (funcall poison))

; Sentinels have links but no Lisp object header. A dumped finalizer
; has a dump record instead of a live vector block registration.
(defun heap-check-link ((sentinel (fn () bool)) (aligned (fn () bool))
                        (dump (fn () bool)) (record (fn () bool))
                        (lookup (fn () unit)) (within (fn () bool))
                        (typed (fn () bool)) (bad (fn () unit))) unit
  (unless (funcall sentinel)
    (unless (funcall aligned) (funcall bad))
    (if (funcall dump)
        (unless (funcall record) (funcall bad))
        (progn (funcall lookup) (unless (funcall within) (funcall bad))))
    (unless (funcall typed) (funcall bad))))
