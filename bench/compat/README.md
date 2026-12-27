# Common Lisp and Emacs Lisp compatibility checks

The standalone compiler, stateful Common Lisp image, isolated ANSI case runner and Emacs
compilation unit generator are written in Lispect. The standalone compiler
links reachable helpers into each program. The hosted backend uses Emacs
objects, GC and primitives. These paths exercise different code. Passing
hosted tests does not establish standalone Emacs Lisp compatibility.

## Focused Common Lisp checks

Use a private checkout of ansi-test at revision
`941290a6151b1c0e5ede819739fe5f46d4b3d6b6` for each implementation.
The upstream helpers compile files and stream tests write local files.
The following runs just the reader, FORMAT slash, stream, pathname, file condition, symbol search and calendar
groups with an existing native Lispect image.

```sh
image="$PWD/target/arm64/lispect-cl"
suite=$(mktemp -d "$PWD/target/compat/io.XXXXXXXX")
git -C target/compat/ansi-test archive 941290a6151b1c0e5ede819739fe5f46d4b3d6b6 | tar -xf - -C "$suite"
cp bench/compat/reader-group.lsp bench/compat/stream-group.lsp bench/compat/path-group.lsp bench/compat/logical-group.lsp bench/compat/symbol-group.lsp bench/compat/calendar-group.lsp "$suite/"
(
  cd "$suite" || exit 1
  "$image" --build-root="$suite" --require-true reader-group.lsp &&
  "$image" --build-root="$suite" --require-true stream-group.lsp &&
  "$image" --build-root="$suite" --require-true path-group.lsp &&
  "$image" --build-root="$suite" --require-true logical-group.lsp &&
  "$image" --build-root="$suite" --require-true calendar-group.lsp &&
  "$image" --build-root="$suite" --require-true symbol-group.lsp
)
```

The six summaries count the upstream RT results for these groups only.
A duplicate NEWLINE name warning also occurs on SBCL. Check the registered
totals (155, 73, 108, 64, 30 and 34). The final group checks the ANSI
arity of APROPOS and APROPOS-LIST. SBCL accepts a third argument for both
and fails those two cases, as does Lispect. The runner reports both failures. Additional standalone regressions are
`tests/cl-image/reader-streams.cl`, `tests/cl-image/path-components.cl`,
`tests/cl-image/condition-fields.cl`, `tests/cl-image/logical-paths.cl` and
`tests/cl-image/symbol-search.cl`.

## Common Lisp

The results below are the pre-port baseline. See the [SBCL port
comparison](../sbcl/README.md) for the current image and steady-state
execution measurements.

Use the [ansi-test repository](https://gitlab.common-lisp.net/ansi-test/ansi-test)
at revision `941290a6151b1c0e5ede819739fe5f46d4b3d6b6`. The upstream README
describes the suite as partial. Run from the Lispect repository root.

```sh
make bootstrap
git clone https://gitlab.common-lisp.net/ansi-test/ansi-test.git target/compat/ansi-test
git -C target/compat/ansi-test checkout 941290a6151b1c0e5ede819739fe5f46d4b3d6b6
make test-ansi
```

The [stateful image](../../docs/cl-image.md) runs the original
`doit.lsp` with its own `rt.lsp`, macros, generated tests, notes,
handlers, evaluator and comparisons. It uses the default EVAL mode.
The upstream `compileit.lsp` mode is outside this measurement.
`make test-ansi` requires the driver to return true. The target
therefore exits nonzero when the upstream suite reports failures.

### Full default run before the SBCL port

| Upstream RT result | Count |
|---|---:|
| Registered by `init.lsp` | 21,953 |
| Removed by upstream `doit.lsp` | 2 |
| Executed | 21,951 |
| Passed | 9,438 |
| Unexpected failures | 12,513 |

The [per-test inventory](image.tsv) contains one row per name. The
unmodified driver reached the end and returned NIL. The command exited
with status 1, as expected for a failing suite. The final run on Apple M6
took 328.99 seconds including startup, loading, test execution, tracing and
export of individual results. An earlier image running the same 21,951 names
passed 8,572 in 313.35 seconds. In the final run 866 additional tests passed
and no previously passing name failed. The runs covered different amounts
of implemented behavior. They do not demonstrate an overall speedup.

Failure counts by test-name prefix include 830 for `FORMAT`, 453 for
`FORMATTER`, 420 for `LOOP`, 318 for `PRINT`, 275 for `SUBTYPEP` and 191
for `OPEN`. The log includes 131 lines reporting an evaluation step limit.
The image still lacks complete stream, filesystem, CLOS, macro, reader,
condition, type, sequence and numeric behavior. Some failures reflect
limits in the image's implementation of the test framework's dependencies.
A passing case is evidence for that input only.

### Registration and completeness

For the same upstream revision, Lispect and SBCL 2.6.11 registered
21,953 entries apiece after loading `init.lsp`. Sorted names were
byte-identical. The SHA-256 of each newline-separated inventory was
`fbaf3fd51781641bae7f0f5f1d4492366154015a9cac3045689ad0260f162a96`.
SBCL was used independently for the inventory comparison. It did not
evaluate the Lispect test cases. The upstream entry point removes
`LOAD-PATHNAME.1` and `LOAD-TRUENAME.1` when invoked by loading a file.

Generate the inventory and capture the results from the upstream variables.
Run in the same checkout as the earlier commands. The invocation of
`doit.lsp` exits nonzero if the suite fails. Retain the log for the final check.

```sh
make test-cl-image
root="$PWD"
cd target/compat/ansi-test
"$root/target/arm64/lispect-cl" init.lsp \
  '--eval=(dolist (e (cdr rt::*entries*)) (format t "~&ENTRY ~A~%" (rt::name e)))' \
  | grep '^ENTRY ' | cut -c7- | LC_ALL=C sort > ../registered.txt
"$root/target/arm64/lispect-cl" --trace --require-true doit.lsp \
  '--eval=(progn (dolist (test rt::*passed-tests*) (format t "~&PASS ~A~%" test)) (dolist (test rt::*failed-tests*) (format t "~&FAIL ~A~%" test)) (list (length rt::*passed-tests*) (length rt::*failed-tests*)))' \
  > ../full.out 2> ../full.err
cd "$root"
target/arm64/lispect run bench/compat/check-image.lisp target/compat/registered.txt target/compat/full.out > target/compat/image.tsv
```

For the independent registration check, load only `init.lsp` under SBCL
in a separate temporary copy. The upstream initialization removes existing
compiled test artifacts. The following commands leave the source checkout
alone and use the same Git revision for both inventories.

```sh
root="$PWD"
ref=$(mktemp -d "$root/target/compat/ref.XXXXXXXX")
git -C target/compat/ansi-test archive HEAD | tar -xf - -C "$ref"
cd "$ref"
sbcl --noinform --no-userinit --no-sysinit --non-interactive --load init.lsp \
  --eval '(let ((*print-pretty* nil)) (dolist (e (cdr rt::*entries*)) (format t "~&ENTRY ~A~%" (rt::name e))))' \
  > ../sbcl-registration.log 2>&1
grep '^ENTRY ' ../sbcl-registration.log | cut -c7- | LC_ALL=C sort > ../sbcl-names.txt
cmp ../registered.txt ../sbcl-names.txt
cd "$root"
```

The [checker](check-image.lisp) rejects unknown test names, duplicate
results, incomplete runs or a disagreement with the upstream pending
count. It reads the lists produced by RT and performs no test selection.
The `--continue-load` flag is reserved for debugging and was disabled for
the reported run.

### Retrying evaluation step limits

[retry-ansi.py](retry-ansi.py) reads the `--details` report and selects
rows whose first RT value was the evaluation step-limit condition.
Use the original image and pass its recorded SHA-256. The runner copies
that executable and exports the specified suite commit. On Darwin ARM64,
it loads upstream `init.lsp` once per cap and calls RT's original
`do-entry` for each selected form in a fresh fork of the loaded image.
An external wall-clock deadline applies to each fork. Timed-out forks
are killed and the parent remains available for the next case.

For the [1,189-case replay](../sbcl/README.md#evaluation-step-limit-replay),
use the baseline image and detail report from that run:

```sh
python3 bench/compat/retry-ansi.py \
  --image "$baseline/lispect-cl" \
  --image-sha256 a82da27c912d8f95aa1086b6c8052d6afaf84f197d496497f6ca67f0f4756ecd \
  --suite target/compat/ansi-test --revision 941290a6151b1c0e5ede819739fe5f46d4b3d6b6 \
  --baseline "$baseline/bounded.detail.tsv" --expected-count 1189 --baseline-cap 2000 \
  --caps 10000 50000 250000 1250000 1000000000 --timeout 8 --jobs 6 \
  --output target/compat/step-retry
```

The control and first higher cap each run all selected entries. Each
later cap receives the cases that reported a step limit at the previous
cap. `results.tsv` records the isolated control and final outcome per
case. Each cap directory contains all attempts, elapsed times and the RT
output. `PASS_AFTER_LIMIT` requires the isolated control to reproduce
the limit. `PASS_WITHOUT_CONTROL_LIMIT` records the other isolated
passes. `FAIL` is a completed RT failure without a reported step limit.
`TIMEOUT`, a remaining `STEP_LIMIT` and `HARNESS_ERROR` are inconclusive.
Each fork starts before any other test has run, so suite order and
state left by earlier tests can affect agreement with the original run.

### Image primitive timings

On the Apple M6, the [primitive benchmark](image-primitives.lisp) compared
the original helpers with two fast paths used by the evaluator. The string
case quotes 11,776 bytes containing ASCII, Japanese, double quotes and
backslashes. The image copies spans between escapes and joins once. The
numeric case converts integers from 100,000 through 100,999 to doubles.
The image avoids rounding and rational arithmetic for values known to fit
exactly. Both pairs produced the same output bytes or normalized checksum.

| Operation | General helper | Image path | Ratio |
|---|---:|---:|---:|
| Quote one string | 19.50 ms | 0.88 ms | 22.2× |
| Convert one small integer | 42.0 µs | 0.69 µs | 61.3× |

These are medians from [five alternating batches](image-primitives.tsv)
with different repeat counts to reduce timing noise. Each measurement
includes process launch, image initialization and the output check value.
Timing ratios use the unrounded batch medians. These figures apply only
to the two primitives. The live evaluator still dispatches forms at run
time and has substantial overhead for complex arithmetic.

```sh
make cl-image
mkdir -p target/compat
sed '$d' target/arm64/cl-image.lisp > target/compat/primitives.lisp
cat bench/compat/image-primitives.lisp >> target/compat/primitives.lisp
target/arm64/lispect build target/compat/primitives.lisp -o target/compat/primitives
cd target/compat
/usr/bin/time -p ./primitives quote-reference 20 > reference.txt
/usr/bin/time -p ./primitives quote 500 > image.txt
cmp reference.txt image.txt
/usr/bin/time -p ./primitives float-reference 10000
/usr/bin/time -p ./primitives float 700000
```

### Earlier standalone compiler diagnostic

The [isolated results](ansi.tsv) contain 650 matches and 323 errors.
All 973 cases finished within the timeout. None of the completed programs
returned a different printed result. Many error cases failed during
translation, before they could exercise the behavior being tested.

| Selected files by directory | Cases | Matched | Errors |
|---|---:|---:|---:|
| data-and-control-flow | 545 | 395 | 150 |
| cons | 139 | 77 | 62 |
| iteration | 49 | 47 | 2 |
| numbers | 150 | 51 | 99 |
| arrays | 90 | 80 | 10 |

The frequent failures include 30 references to `macro-function`, 33
references to the condition classes `program-error` and `type-error`,
28 unsupported loop clauses or drivers and missing test suite globals.
Each row contains the relative path, test name and result or first error.

For a separate diagnostic, use the [55-file list](../../tests/ansi-files.txt)
and [Lispect case runner](../../tests/ansi.lisp). The runner reads top-level
`deftest` forms, includes selected upstream helper definitions on demand,
reprints each test expression, captures all values via `multiple-value-list`
and compares the printed representation with the expected literal forms.
It handles a small arithmetic subset of read-time expected expressions.
Each test runs in its own Lispect process with a ten-second timeout.
A diagnostic report can contain failures. The test target requires a
complete pass.

```sh
make ansi-report
make test-ansi-cases
```

The diagnostic omits generated tests, shared initialization, RT's object
comparison and the upstream notes and expected-failure machinery. Missing
helpers, unsupported syntax and runtime failures all contribute to the
error count. A match can miss identity or type differences that print the
same way. This sample cannot estimate coverage of the entire ANSI standard.

The [integer comparison](integers.cl) separately checks 90 sets of arithmetic
results and 400 sets of GCD results against SBCL. The outputs agreed byte
for byte across 490 lines. This includes signed division, large common
factors, consecutive Fibonacci numbers and values near decimal limb boundaries.

```sh
make test-compat-integers
```

## Hosted Emacs Lisp

Use a matching Emacs 31.1.90 source tree and a trusted executable with the
[reviewed ABI profile](../../docs/emacs-native.md).

```sh
export EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
make test-emacs-compat EMACS_TARGET=emacs
make test-emacs-compat EMACS_TARGET=emacs-lispect
make test-emacs-editor test-emacs-module
```

The compatibility target loads each compilation unit in a fresh process,
forces GC and checks the backing file of each top-level `defun`. Eight
files contained 85 such functions. All 85 matched on each build. Other
top-level forms can still run through Emacs evaluation. Five upstream test
files ran 64 ERT tests per build. The [registration table](emacs.tsv) uses
a dash for libraries without an attached ERT file.

For the additional 38 selected Emacs core tests per executable, load the
compiled `seq` library, then run the existing GC stress and ERT scripts.

```sh
for app in emacs emacs-lispect; do
  id=$(target/arm64/lispect-emacs abi --emacs="$app")
  seq="$PWD/target/compat/$id/seq.lp.eln"
  "$app" -Q --batch -l "$seq" -l bench/emacs/core/stress.el
  "$app" -Q --batch -l "$seq" -l bench/emacs/core/ert.el
done
```

These cover selected allocation, keyboard, display and local process cases.
The core tests exercise the installed Emacs executables. They do not show
that Lispect compiled every function involved. The editor tests separately
compare 600 search and 60 word-count cases against the preloaded commands.

## Runtime measurements

Apple M6, macOS 27.2.1, SBCL 2.6.11 and Emacs 31.1.90. Both benchmarks
checked the returned values. Each cell is the median after warm-up across
nine trials. The [standalone samples](dialects.json) include compilation
and launch timings separately. The table uses microseconds per call.

| Engine | Sum of squares | Fibonacci | List pipeline |
|---|---:|---:|---:|
| SBCL | 317.928 | 200.589 | 40.827 |
| Emacs native-comp | 340.018 | 570.171 | 538.117 |
| Lispect Common Lisp | 11.295 | 0.630 | 1.179 |
| Lispect Emacs Lisp | 11.279 | 0.633 | 1.180 |
| Typed Lispect | 11.310 | 0.632 | 1902.335 |

The [kernels](../dialects/kernels.lisp) use small, statically bounded
inputs. Recurrence optimization changes the work done by Fibonacci.
The dialect optimizer fuses a list producer, map and reduction into one
fold. The typed reference allocates the lists. These tests do not measure
general list allocation, dynamic Lisp performance or interactive latency.

The [hosted samples](hosted.tsv) compare Emacs native-comp with a Lispect
compilation unit in Emacs. Both artifacts were built from the same source.
Seven of eight functions had a lower median with Lispect. The elapsed time
for `rot13-string` increased by 8.0%. These are nanoseconds per call.

| Function | Emacs native-comp | Lispect ELN |
|---|---:|---:|
| calendar-french-leap-year-p | 26.566 | 18.928 |
| calendar-french-trim-feast | 175.413 | 51.487 |
| calendar-mayan-long-count-from-absolute | 109.930 | 93.430 |
| nxml-namespace-name | 70.890 | 63.790 |
| seq--count-successive | 191.067 | 106.750 |
| rot13-string | 4857.600 | 5248.200 |
| comp-tests-pure-fibn-entry-f | 247.867 | 36.333 |
| range-length | 42.380 | 25.700 |

To repeat the measurements after building the compiler and Emacs tool,
set `EMACS_SOURCE` as above and run the following commands.

```sh
python3 bench/dialects/compare.py --compiler target/arm64/lispect --runs 9 --out target/compat/dialects.json
mkdir -p target/compat/eln-timing
target/arm64/lispect run bench/emacs/compare.lisp "$EMACS_SOURCE" "$PWD/target/compat/eln-timing" "$PWD/target/arm64/lispect-emacs" eln > target/compat/hosted.tsv
```
