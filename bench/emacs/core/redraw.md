# Redisplay and marking on ARM64

Measured 2026-12-28 on Cocoa Emacs 31.1.90. The reference was a fresh
build of c15fdd7. The candidate reused its configured source copy and
recompiled the changed units, preloaded Font Lock and dump. Both GUI
runs used -Q, 709 × 508 pixels and gc-cons-threshold 800000.
[Launch results](redraw-results.tsv) include all test cases and
[heap results](redraw-heap.tsv) include peak RSS. Compare medians of
four launch percentiles for GUI cases and five launch medians for batch.
The forced-GC scripts retain their original high threshold for setup.

An eight-second macOS sample of the installed build during daily.el
found 497 top-of-stack hits in char_table_ref, 344 in bidi_resolve_explicit,
268 in bidi_level_of_next_char, 256 in bidi_cache_iterator_state and 203
in process_mark_stack. This guided the experiments. The sample covers
several tasks and does not isolate the contribution of each patch.

* xdisp.c tries the existing newline shortcut earlier on plain truncated
  lines. It checks the prefix and suffix, limiting lookback to 1024 bytes
  and the line scan to 4096 bytes. Only printable ASCII and selected
  Japanese ranges qualify. Unknown text, properties, overlays, display
  tables and requests for previous bidi state keep the original walk.
  An earlier prefix-only direction check misplaced the cursor on six
  mixed-direction steps. With the full-line guard the three builds
  agreed on all 576 steps in [the geometry test](redraw-check.el).
  The test covers offsets, line heights and window bounds, not pixels.
* bidi.c uses the class already fetched for the same character. The
  five explicit embedding controls survive overrides. FSI resolution
  produces isolates outside that set. dispnew.c reuses matched suffix
  rows only at the same index after Emacs checks equality and geometry.
  Overlapping rows and periodic fringes retain the original handling.
* Marking checks four fixnums from any alignment in a vector with at
  least 16 remaining slots, then starts the scan after the proven group.
  It retains the last-marked ring and leaves one slot for scalar pop.
  Mixed forced GC took 4.634 → 4.052 ms in heap-bench.el. The vector
  contains a cons every 13 slots. This does not predict every GC pause.
* [The Font Lock check](font-lock-check.el) measured 5000 → 0 vector
  cells in 1000 ordinary keyword passes. Anchored matches retained
  their marker and used 22000 cells on both builds.

Japanese truncated editing improved from 3.0115 to 0.9015 ms at p50
and 5.421 to 2.180 ms at p99. Wrapped p99 changed from 1.8425 to
1.876 ms. The gui.el p99 ranges overlapped (0.692–0.745 vs
0.683–0.780 ms). No general typing speedup is established.
The replay models gptel insertion and PHP keyword highlighting.
It excludes network time, gptel itself, real PHP mode and IME conversion.

## Reproduction

Follow the [build instructions](README.md) and place the reference
Lispect bundle under the same work directory as Previous.app. Use the
same configuration for each build. From the repository root run

```sh
export CORE_REFERENCE=Previous
make check-emacs-apps benchmark-emacs-scans benchmark-emacs-heap
sh bench/emacs/core/compare-gui.sh
python3 bench/emacs/core/redraw-summary.py "$CORE_WORK"
```

The daily driver discards 40 warmups per case. The regular suite times
600 edits. The two PHP follow-ups each time 6000 edits on 8000 lines.
The reducer checks mode, sample count, frame metadata and text digests.
The GUI suite checks point, size, return values and content hashes.

## PHP proxy tail regression

The [follow-up](php-tail.md) documents the cause, fix and new measurements.

The 600-edit p99 rose from 1.608 to 5.523 ms. In the 6000-edit
follow-up it rose from 1.8225 to 5.0995 ms. With movement to the next
line and column inside the timed interval, p99 changed from 4.8575 to
5.0185 ms. Each whole-step run counted 74 collections before and 72
after. Maximum whole-step times without GC stayed below 1.85 ms on
both builds. Tail latency is sensitive to where collections fall
relative to the timer. This does not establish the cause of the
regression or the behavior of a real PHP major mode.
