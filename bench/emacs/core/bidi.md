# Wrapped Japanese text and input latency

The line-end shortcut in the earlier patch applies to truncated text.
A wrapped row needs actual glyph widths. Also, try_window_id in this
Emacs version declines incremental reuse when the paragraph direction
is automatic and bidi reordering is enabled (GIVE_UP 22). A changed
paragraph can change direction. The new optimization preserves that
guard and the wrapping algorithm.

Separate four-second macOS samples of repeated Japanese edits and
key-redraw on the 339b8e5 build showed display_line, iterator movement
and bidi resolution in both paths. In the key replay, top-of-stack
counts included 176 for bidi_resolve_explicit, 151 for
bidi_level_of_next_char and 123 for bidi_cache_iterator_state. Sampling
included startup and some forced collections between trials. These
counts do not identify the duration of an individual slow keystroke.

## Change

A forward step starting with an empty bidi cache normally saves a
sentinel, resolves the next character, then discards the cache when
the level stays at the base. For a noninitial single buffer character
resolved as L at level zero, the adapter checks the next character
against the live Unicode table before taking that path. It handles
strong L and European numbers resolved to L by W7, retaining the EN
class for subsequent weak-type rules. It emits the same history and
lookahead maintenance extracted from bidi_resolve_explicit. Newlines,
embeddings, active caches, strings, display boundaries and all other
unproven steps keep the ordinary path. There is no buffer-wide LTR
assumption, font cache or GC policy change.

## Reproduction

Use [the core build](README.md) with the f087faf Lispect reference
bundle as Previous.app. Both measured builds use the same configured
31.1.90 tree, preloaded libraries and ARM64 object. Only generated bidi.c
changed. Run from the repository root with CORE_WORK set to an absolute
path and EMACS_SOURCE set as in the core build instructions.

```sh
export CORE_REFERENCE=Previous
make check-emacs-apps benchmark-emacs-scans
sh bench/emacs/core/compare-gui.sh
python3 bench/emacs/core/redraw-summary.py "$CORE_WORK"
python3 bench/emacs/core/redraw-summary.py --php "$CORE_WORK"
```

For an additional test build, run
`python3 bench/emacs/core/bidi-oracle.py BEFORE/bidi.c AFTER/bidi.c > oracle.c`
with the two generated C files. Substitute that translation unit for
bidi.c in a private rebuild of the candidate and sign as Oracle.app.
Run `sh bench/emacs/core/check-bidi.sh` with Standard.app, Previous.app,
Lispect.app and Oracle.app under CORE_WORK. The oracle advances a copy
with the prior implementation on each shortcut and checks the entire
iterator and empty cache indices. It aborts on divergence. Timing
comparisons exclude this instrumented build.

## Results on 2026-12-28

[Per-launch measurements](bidi-results.tsv) use four paired Cocoa launches
at 709 × 508 pixels with gc-cons-threshold 800000. The table gives
medians of launch percentiles in ms. gui.el measures 900 steps per
launch and daily.el measures 600 per condition or 6000 for long PHP.

| p99 | f087faf | Candidate | Time saved |
|---|---:|---:|---:|
| GUI movement, insertion and synchronous redraw | 0.6965 | 0.5900 | 15.3% |
| Japanese with wrapping | 1.7260 | 1.5430 | 10.6% |
| Japanese with truncation | 2.1215 | 1.9660 | 7.3% |
| PHP proxy, 6000 edits | 1.6890 | 1.6340 | 3.3% |
| PHP proxy, 6000 with movement | 1.6620 | 1.6545 | 0.5% |

The [PHP counters](bidi-php.tsv) show 59 collections in each long
candidate run. These are synthetic keyword rules. The Japanese input
is an inserted character without IME conversion. Timings end on return
from redisplay and exclude physical input and display scanout.

In a separate [phase diagnostic](bidi-phases.tsv) the p99 step moved
the window without a GC in both tasks and builds. In each set of 900,
five of the ten slowest steps had a GC. All five remaining steps moved
the window. This diagnostic uses continuous editing, unlike gui.el's
100-edit trials. It measures the cost of producing rows as the window
moves, and also shows that slower GC pauses remain.

All four builds agreed on 960 geometry records, including mixed scripts,
isolates, overrides, digits, combining marks, display properties and
narrowing. The test-only oracle checked at least 20.4 million shortcut
steps without a mismatch. Standard and candidate passed 54 selected
upstream ERT tests each. Geometry tests do not compare rendered pixels.
