# Emacs runtime comparison on Apple silicon

The primary comparison is an already running Cocoa Emacs. The [compiler](../../../compiler/emacs-native.lisp) generates native Emacs compilation units. Measurements use Apple M6, macOS 27.2.1, the locally built Emacs 31.1.90 with GCC/libgccjit 16.2.0, and Apple Clang 21. The installation and user startup files were left unchanged.

## Editing in a Cocoa window

[The extraction tool](../editor.lisp) copies nine original definitions from simple.el, subr.el and replace.el. The strict artifact must supply all nine, including interactive command metadata. [The benchmark](../editor-driver.el) runs in a new Emacs -Q process. It compares the preloaded native functions with the Lispect functions in the same window. It verifies the source unit of each function, alternates bindings each round, restores the original definitions on exit, and checks the return value, buffer contents, boundaries and point after each run. Trials use a new copy of the same Japanese and English text in Fundamental mode with undo enabled. Preparation and a forced GC precede timing. Two warm-ups are followed by nine paired samples.

| Operation | Preloaded (ms) | Lispect (ms) |
|---|---:|---:|
| Visit beginning, indentation and end of 5,000 lines | 30.198 | 30.401 |
| Remove leading space on 5,000 lines | 2.958 | 2.972 |
| Count regex matches on 5,000 lines | 0.589 | 0.451 |
| Replace 5,000 occurrences | 1.397 | 1.411 |
| Count words on 5,000 lines | 2.427 | 1.295 |
| Count regex matches on 100,000 lines | 11.681 | 8.986 |
| Count words on 100,000 lines | 47.928 | 25.871 |
| 100 cursor movements, inserts and redisplays | 40.988 | 40.755 |

Search time fell by 23% and word counting by 46% on 100,000 lines. These specific counting loops can use counted Emacs primitives to reduce repeated calls. Navigation, editing, replacement and redisplay changed by about 1% or less. [Cocoa samples](gui.tsv) and [batch samples](batch.tsv) are in milliseconds.

During the last test, each step calls two interactive motion commands, inserts one character, adds an undo boundary and calls `redisplay` with force enabled. [The 900 measured steps per engine](latency.tsv) took 0.385 ms at the median in both cases. At the 95th percentile they took 0.659 and 0.657 ms respectively. This measures synchronous work up to return from redisplay. Hardware input, OS event queuing, display scanout and time spent in user packages are outside this interval.

## Same eight functions as the module experiment

The same [runner](../compare.lisp) uses identical inputs, repetition counts, one warm-up and nine batches per implementation. It checks both native function objects against the actual loaded file and also checks answers against uncompiled source. The timer is a native loop using `apply`. The figures include that loop and garbage collection during timing. Each column gives median nanoseconds per call.

| Function | Emacs native-comp | Lispect ELN | Standard time / Lispect time |
|---|---:|---:|---:|
| calendar-french-leap-year-p | 24.120 | 16.932 | 1.42 |
| calendar-french-trim-feast | 173.360 | 52.907 | 3.28 |
| calendar-mayan-long-count-from-absolute | 97.580 | 87.330 | 1.12 |
| nxml-namespace-name | 74.350 | 68.720 | 1.08 |
| seq--count-successive | 169.417 | 108.533 | 1.56 |
| rot13-string | 4237.500 | 4210.600 | 1.01 |
| comp-tests-pure-fibn-entry-f | 245.067 | 69.267 | 3.54 |
| range-length | 40.970 | 25.890 | 1.58 |

The rot13-string measurements overlap substantially. The earlier [module comparison](../README.md) used a different ABI. [Per-call samples](times.tsv) include the results checked in each run. [Build samples](build.tsv) are secondary measurements of fresh-process wall time in milliseconds.

## Reproduce

Use a trusted source tree matching the local Emacs build. The ABI-specific output is experimental. Run the interactive benchmark in its own process because the driver exits after measurement.

```sh
export EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
make test-emacs-native test-emacs-editor
emacs -Q --no-splash --no-desktop -l "$PWD/bench/emacs/editor-driver.el"
make benchmark-emacs-native
make emacs-tree EMACS_FORMAT=eln EMACS_OUT=target/emacs/eln-current
```

The editor driver writes to `target/emacs/editor/`. See the [backend notes](../../../docs/emacs-native.md) for compatibility limits.

## Scope of native coverage

The [verification table](verified.tsv) records 85 of 85 direct definitions
in the eight selected libraries loaded from the expected Lispect ELN,
including all timed functions. The five upstream ERT suites passed 64
tests. This check verifies function provenance after a GC. It does not
imply that every callee or initializer was compiled by Lispect.

The bulk build scanned 2,329 paths, skipping the bytecode fixture
`test/src/lread-resources/lazydoc.el`. All 2,328 text inputs produced
an artifact using -O0. The [per-file inventory](coverage.tsv) describes
pre-load candidates, including units containing only load-time code.
Of 47,889 top-level defuns, 43,750 (91.4%) received native candidates,
and 4,139 retained their host definitions. A further 57,157 other
top-level forms used host evaluation. The Emacs lisp/ directory itself
accounted for 42,179 of 45,960 defuns. Some runtime guards can decline
native registration. No mass loading of initialization scripts, test
fixtures or platform-specific libraries was attempted.

The older dynamic-module pass counted 44,051 candidates. The new pass
declines some constructs at compile time, including macro uses it cannot
expand and generalized assignment places it cannot lower. Those could
previously be rejected during registration. The file inventory is a
coverage measurement, not proof of full source compatibility.
