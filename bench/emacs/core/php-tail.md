# PHP replay and Cocoa client lookup

This follows up on the [initial tail regression](redraw.md). It uses the same
synthetic PHP rules in daily.el on Cocoa Emacs 31.1.90 with -Q, a 709×508
frame and gc-cons-threshold 800000. There is no PHP language server or
external PHP major mode in these measurements.

## What changed

In bindings.el the default mode-line-client form evaluates
`(frame-parameter nil 'client)`. In the pinned frame.c this fell through
to Fframe_parameters, copying the entire frame alist, computing GUI
geometry and building strings for just one value. The Lisp memory
profiler attributed about 46 MB to redisplay_internal across the long
replay. Sampling native allocation stacks every 97 allocations in a
separate instrumented build showed Fframe_parameter → Fframe_parameters
→ Fcopy_alist alongside font-spec copies. The instrumented executable
was excluded from timings.

Neither Fframe_parameters nor gui_report_frame_params supplies a computed
client value. Lispect now routes this one Cocoa query to the existing
assq lookup on the live frame. This retains symbol identity, including
uninterned symbols of the same name. There is no retained cache. Dynamic
parameters such as geometry follow the existing path. The [client test](client-check.el)
checks changes, nil, object identity and same-name symbols against the
full alist. With the test loop included, 1000 calls allocated 128028
cons cells before and 2018 after.

## Why p99 jumped

At 6000 steps, the 61st slowest step sets nearest-rank p99. A change
in allocation rate can move a collection from one side of the timing
boundary to the other. The original driver reads gcs-done after
calculating elapsed time, so its count can include collections outside
the start/end timestamps. It is a count across the sampled intervals,
not the number of pauses included in the timed data.

[Controlled builds](php-ablation.tsv) use the same c15fdd7 build tree.
Previous is the original Lispect reference. Regressed adds the first
redisplay, marking and lazy Font Lock marker changes. Control restores
only the original Font Lock library. Frame adds only the client lookup
fix to Regressed. All produced identical text. Control recorded 74
collections against 73 for Regressed, yet both Control p99s were below
1.85 ms and both Regressed p99s exceeded 5.31 ms. A diagnostic run
counting collections at phase boundaries over 6040 iterations including
warmup saw 57 during undo-boundary through redisplay for Control and
64 for Regressed. These probes can perturb GC timing. They explain the
sensitivity of the rank, without attributing every slow step to one
function. The old unmodified build also sometimes crossed the 1% boundary.

Frame kept the lazy marker and brought collections down to 58 in both
runs. Its p99 was 1.608 and 1.619 ms. The change reduces allocation
pressure, leaving the duration of an individual GC pause a separate issue.

## Reproduction

Follow the [comparison procedure](redraw.md). Use the pre-redisplay
Lispect build as Previous.app. To extract counts and percentiles run

```sh
python3 bench/emacs/core/redraw-summary.py --php "$CORE_WORK"
```

The final build also includes the concurrent heap retirement changes
from 3fcf432. The isolated Frame comparison above excludes them.

## Final paired results

[Full comparison](php-redraw.tsv) and [per-launch PHP counters](php-tail.tsv)
report four paired GUI launches per condition. All PHP p99 times below
are medians of per-launch percentiles in ms. The reference for this
table is Previous, not the earlier Regressed build.

| Case | Previous | Final |
|---|---:|---:|
| PHP 600 steps | 3.7690 | 1.5065 |
| PHP 6000 steps | 4.8540 | 1.6535 |
| PHP 6000 including movement | 4.8375 | 1.6680 |
| Japanese truncated p99 | 5.4925 | 2.1895 |
| Japanese wrapped p99 | 1.7815 | 1.7715 |

All four long whole-step runs went from 74 collections to 59. At this
sample size 59 pauses are close to the rank boundary. The 6000-step
edit-only p50 and p95 were effectively unchanged. Individual GC pauses
still occur. Different modes, frame parameters or allocation rates may
shift the tail again. Window geometry matched across 576 edits, and
the selected upstream ERT suite passed 54 tests on each tested build.
