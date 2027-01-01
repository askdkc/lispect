# Everyday editing replay

[Driver](daily.el) · [Launch summaries](daily-samples/) · [Medians](daily-results.tsv) · [Live observer](daily-live.el)

The historical scan comparison at 342b870 used 48de80e as reference.
Its search.c adapter skips spans of at least 64 bytes for counts of at
least eight lines in either direction, preserving a scalar tail and
cache boundaries. The 99,999-line out-and-back probe is a favorable
case. The one-line advance in gui.el occurs outside the individual
key timer. That test uses fundamental-mode and truncated lines.
A 17 microsecond p99 increase falls within the overlapping launch ranges
(0.822–0.887 and 0.823–0.932 ms). Five launches cannot establish a causal
regression here.

## Replay

From the repository root, use a fresh graphical Emacs per launch. Replace
`/path/to/Lispect Emacs.app` with the path to the app being measured.

```sh
set -eu
mkdir -p target
for suite in run focus; do
  unset LP_DAILY_FOCUS
  if [ "$suite" = focus ]; then export LP_DAILY_FOCUS=1; fi
  for n in 1 2 3 4; do
    unset LP_DAILY_REVERSE
    if [ $((n % 2)) = 0 ]; then export LP_DAILY_REVERSE=1; fi
    export LP_DAILY_OUT="$PWD/target/daily-$suite$n.tsv"
    "/path/to/Lispect Emacs.app/Contents/MacOS/Emacs" -Q -l "$PWD/bench/emacs/core/daily.el"
  done
done
python3 bench/emacs/core/daily-summary.py target
```

Measured on 2026-12-28 using installed Lispect Emacs 31.1.90, Cocoa
709×508, executable SHA256 fd2451e2a661061b1f7cbe412da9209096fd434a23ae924e70216e3a11d33b4c.
Its exact source revision was not verified. This is a within-build
comparison. Each launch discards 40 steps then times 600 per condition
with automatic GC. We report the median of four nearest-rank percentiles.
Order reverses on even launches. One p99 depends on the seventh slowest
step. Compare conditions inside the same suite. Text checksums cover
content only. Indentation gets a separate checksum.

Each edit moves to the next logical line and column 22 (or EOL) before
timing insertion, optional indentation, an undo boundary and synchronous
redisplay. Display time includes lazy fontification and scrolling.
The mixed paragraph and ASCII control start at equal display column
width, with different character counts. Neither simulates IME composition.
PHP falls back to a small regex proxy when php-mode and a usable PHP
grammar are absent. Add package directories using -L for real php-mode.
CL uses lisp-mode without SLIME or SLY. SQL excludes database I/O.
The stream case times eight text chunks per step with eight redraws,
one redraw, or one combined insertion and redraw. This isolates display
cost without calling gptel, Markdown rendering, process filters or a model.

## Findings and experiments to try

* SQL and Lisp p99 fell from 4.902 to 1.383 and 4.574 to 1.055 ms
  in the focus suite with an 8 MiB GC threshold. Those trials had zero
  collections during timed steps. Measure long sessions including idle
  collections, resident memory and worst pause before changing defaults.
  Profile allocation in jit-lock-fontify-now and mode-specific matchers.
  Reducing jit-lock-chunk-size from 1500 to 256 worsened SQL p95 and
  PHP proxy p99. Keep multiline strings, comments and heredocs correct.
* Japanese mixed text p50 was 1.530 ms wrapped and 2.985 ms truncated.
  The ASCII control also slowed under truncation. Instrument xdisp.c
  try_window_id, display_line and movement to line ends. Count reused
  rows and scanned bytes. Test conservative reuse of unchanged rows
  with invalidation on wrapping, font, composition, bidi or overlay changes.
* Stream p50 fell from 1.894 to 0.355 ms by deferring redraw alone.
  Check actual callback and redisplay frequency first. If bursts trigger
  repeated redraws, try a single pending 16 ms refresh, immediate first
  output and final flush on completion or cancellation. Record time to
  first visible text and maximum staleness. The replay omits timer delay.

## Observe the configured editor

Load daily-live.el with M-x load-file, enable M-x lp-live-mode, perform
ordinary tasks, disable the mode, then run M-x lp-live-report. Separate
typing, indentation and motion from other commands that can include waits.
Repeat in a fresh capture with (setq lp-live-redraw t) to force redraw
inside the post-command hook. This perturbs normal scheduling. Default
samples end before normal redisplay. Neither captures physical input latency.
For gptel use M-x lp-live-watch while recording and select the synchronous
insertion function verified in your installed package with M-x find-function.
Callback samples use the entry buffer's mode and can overlap commands.
Disabling removes advice. Only timings, GC counts, mode and category stay
in memory. The observer itself allocates. Avoid interpreting sparse p99s.
