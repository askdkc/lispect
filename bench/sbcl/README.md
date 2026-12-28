# SBCL source port on Apple silicon

The [implementation notes](../../docs/sbcl-port.md) list the components
translated from SBCL 2.6.11 and the remaining bootstrap limitations.

## Execution time

These measurements predate the generational heap and in-process compiler.
They describe the earlier build. The porting work below measures correctness.

Apple M6, macOS 27.2.1, ARM64. Median microseconds per complete
workload call, excluding compilation, startup, loading and printing.

| Workload | SBCL 2.6.11 | Lispect AOT | Dynamic lispect-cl |
|---|---:|---:|---:|
| Squares | 37.606 | 1.821 | 172,398.667 |
| Uniform lists | 314.898 | 0.460 | 311,733.875 |
| GCD | 20.536 | 6.656 | 113,204.541 |
| Byte fields | 13.471 | 1.673 | 234,760.500 |
| Fixed alphabet | 46.200 | 7.792 | 631,688.042 |
| Materialized list spine | 29.860 | 5,810.130 | 164,849.250 |

Lispect AOT was faster on five closed calls. Standard SBCL was about
195 times faster on the last workload. The image evaluator was slower
on all six. The AOT compiler specializes at literal call sites, including
the input alphabet and list lengths. SBCL used its ordinary default
compilation policy without extra type declarations. The implementations
may perform substantially different work for the same observable result.


Run `make benchmark-sbcl-port` on Apple silicon with SBCL installed.
[Raw samples](times.tsv) contain elapsed nanoseconds per batch,
repetition counts and checksums. Recompute the medians with
`target/arm64/lispect run bench/sbcl/compare.lisp bench/sbcl/times.tsv`.

The test uses the [same source](workloads.cl) and [same calls](calls.cl)
for all engines. Standard SBCL loads compiled functions and compiles the
zero-argument thunks before warm-up. The Lispect AOT path compiles the
program to native ARM64. The dynamic image loads the same functions and
reads the argument forms before measurement. Each engine runs repeatedly
in one process. Calibration doubles the batch size until the interval is
at least 40 ms, followed by another full untimed batch. Nine measured
rounds rotate the order of the workloads. Median time is calculated from
elapsed time divided by repetitions for each round. Only the workload calls
and checksum additions run between the timer reads. Allocation and garbage
collection during those calls are included. Initialization, compilation,
loading, warm-up, checksum verification and printing are excluded.

The [SBCL harness](steady.cl) reads `get-internal-real-time`. The
[Lispect harness](steady.lisp) uses a [private timing service](clock.lisp)
backed by the macOS monotonic raw clock. The benchmark builds its own
runtime with that one extra service. The current image also uses the Darwin clock API for Common Lisp internal time functions.

### What each call does

* Squares sums the squares of 0 through 4,999.
* Lists creates and reverses 100 uniform lists of 1,024 integers. The
  AOT compiler can replace a nonescaping uniform list with its length
  and repeated value. The time measures that optimization.
* GCD accumulates 2,000 greatest common divisors. The compiler combines
  constant factors and emits the Euclidean loop in registers.
* Byte fields inserts and extracts 2,000 fields at varying bit offsets.
* Characters processes 5,000 indices into a fixed English and Japanese
  string. The AOT compiler can specialize classification and case conversion
  to the finite set of characters in that string.
* Spine uses 1,000 distinct list tails with `revappend` and `nreverse`.
  The resulting lists require actual allocation and traversal. The typed
  Lispect path uses integer lists and copies the unaliased spine for reversal.

All inputs are small closed calls. These results do not establish general
Common Lisp performance. The [typed differential fixture](../../tests/sbcl-typed.cl)
also covers boxed overflow, Unicode, wider fields and negative values.

## ANSI tests

### Intermediate native image diagnostics

These two diagnostic runs started before the decision to reserve further
full ANSI runs for final validation. Both used the upstream driver and
the same inventory. Both failed. Do not use these counts as a completion
gate or compare the two limits as an implementation improvement.

| Snapshot | Per-EVAL cap | Passed | Failed | First reported value was the step limit |
|---|---:|---:|---:|---:|
| [Native division](native-image.tsv) | 50,000 | 16,225 | 5,726 | 358 |
| [Later snapshot with documentation changes](native-image-bounded.tsv) | 2,000 | 15,558 | 6,393 | 1,097 |

Both used `--step-limit=1000000000` for top-level processing and
`--eval-step-limit` as shown. Neither changed any upstream test. The
inventory had 21,953 entries. The upstream driver removed the same two
load-context tests, leaving 21,951. The initial attempt to measure the
pre-change workspace timed out and supplies no comparison.

The executable SHA-256 digests, in row order, were
`159d31b2d758a38d368c04d6450bd7b88453571ca7ad465598d5430904bf2c20`
and `5e855a1d36c4a8cf1860aa1083d97d74687d0f6f901959000acfd658b6f07beb`.
The later bootstrap changes have not undergone final ANSI validation.

The optional `--details` output of
[check-image.lisp](../compat/check-image.lisp) records the first printed
condition class or `other`. This describes the first observed value,
not a root-cause analysis. It checks the individual failure headings,
printed failure list, final RT variables and independent inventory.
The failed column preserves RT's raw verdicts. The evaluator's step
limit is a resource setting of the image. An ANSI compatibility count
needs a separate outcome for each case stopped by that setting.

### Evaluation step-limit replay

The later 2,000-step diagnostic recorded 17,427 passes and 4,524 RT
failures. The first reported value identified the evaluator's step
limit in 1,189 of those failures. All 1,189 were replayed with the
original executable and the upstream test forms at revision
`941290a6151b1c0e5ede819739fe5f46d4b3d6b6`. The executable SHA-256 was
`a82da27c912d8f95aa1086b6c8052d6afaf84f197d496497f6ca67f0f4756ecd`.
Each attempt ran in a separate child process with an 8-second
wall-clock deadline.
The first two stages ran every selected case. Each subsequent stage
ran only the cases that reported the step limit at the preceding cap.
The top-level budget was 1,000,000,000 throughout.

| Per-EVAL cap | Attempted | Passed | RT mismatch | Step limit | Timeout |
|---:|---:|---:|---:|---:|---:|
| 2,000 (isolated control) | 1,189 | 4 | 0 | 1,173 | 12 |
| 10,000 | 1,189 | 388 | 27 | 743 | 31 |
| 50,000 | 743 | 321 | 12 | 313 | 97 |
| 250,000 | 313 | 60 | 1 | 12 | 240 |
| 1,250,000 | 12 | 1 | 0 | 2 | 9 |
| 1,000,000,000 | 2 | 2 | 0 | 0 | 0 |

| Final outcome | Cases |
|---|---:|
| Passed after reproducing the control step limit | 768 |
| Passed at the original cap in isolation | 4 |
| Completed RT mismatch, passed by reference SBCL | 31 |
| Completed RT mismatch, also failed by reference SBCL | 9 |
| Timed out | 377 |
| Remaining step limit or harness error | 0 |

The nine shared failures are on the [expected-failure list](reference-failures.tsv)
for the reference SBCL 2.6.11 runner. `NTH.1` and `NTH.2` passed only at the
highest cap. The four passes at the original cap are
`WITH-PACKAGE-ITERATOR` cases. The isolated run starts each case from
suite initialization, so it leaves out state established by earlier
tests in the full run.

The [per-case table](ansi-step-replay.tsv) records every cap and the
independent reference status. A dash marks a cap the case did not
reach. The input details SHA-256 was
`f3276f84644135f1fdf1ae3f165196eda3226d7352d39ba37f4833a2a6124895`.
See the [commands and classifications](../compat/README.md#retrying-evaluation-step-limits).

### Generational heap and in-process ARM64 compiler

The [new run](heap-compiler.tsv) compares the previous image with the
current image on the same revision and includes a fresh SBCL run.

| Runtime | Passed | Failed | Pass rate |
|---|---:|---:|---:|
| Previous port | 11,232 | 10,719 | 51.2% |
| Current Lispect image | 12,106 | 9,845 | 55.2% |
| SBCL 2.6.11 | 21,778 | 173 | 99.2% |

All 874 changed results moved from failure to success. Changes include
list and set operations, mapping, compiler entry points, object access and
error handling. The two engines passed 12,057 tests in common and failed
124 in common. Another 9,721 passed only on SBCL. Large groups of Lispect
failures by test-name prefix include FORMAT (829), FORMATTER (452),
PRINT (316), SUBTYPEP (275) and LOOP (265). These counts cover the whole
image and do not isolate the effect of the collector or compiler.

The inventory contains 21,953 registrations and two upstream removals.
The verifier checks that RT's printed failure count and ordered list
match the statuses collected from RT's variables. Two intermediate runs
ended with output errors and are excluded. Two complete runs of the
final executable, with direct and gzip-piped logs, gave byte-identical
status tables. The tested executable's SHA-256
was `63d5a075460c8dd5e36be978ebd40fd59e2d5bdf270d80fb90133f364b32f807`.

#### Interpreting the SBCL failures

All 49 tests that passed only on Lispect already passed on the previous
image. All 49 are in the expected list of the pinned
[SBCL runner](https://github.com/sbcl/sbcl/blob/deb779f4c2a8997a4d7aae4882e95cb90a718215/tests/ansi-tests.sh#L20-L80).
The runner uses its own checkout and setup. For this comparison both
engines ran the same upstream `doit.lsp` with no exclusions added.
The [classification](reference-failures.tsv) applies the runner's rules
after measurement. It leaves the raw pass and fail counts unchanged.

| Reference failure classification | Count |
|---|---:|
| In the expected list for Darwin ARM64, Unicode, without SB-FASTEVAL | 120 |
| Tagged `:nil-vectors-are-strings` in the upstream test metadata, a note the SBCL runner disables | 47 |
| Excluded from the runner's difference check (`FORMAT.E.26`) | 1 |
| Outside these categories and also failing on Lispect | 5 |

A difference alone cannot establish a new SBCL defect. For example,
`PRINT.ARRAY.LEVEL.8` expects `#2A((#))`, while an isolated SBCL 2.6.11
run produced `#2A((#2A#))`. This is a difference in where the nested
array is abbreviated. The interpretation requires considering both
[printing arrays](https://www.lispworks.com/documentation/HyperSpec/Body/22_ach.htm)
and [print depth](https://www.lispworks.com/documentation/HyperSpec/Body/v_pr_lev.htm).
The five unclassified cases remain open.

### Before the generational heap

| Runtime | Passed | Failed | Pass rate |
|---|---:|---:|---:|
| Previous Lispect image | 9,438 | 12,513 | 43.0% |
| Lispect image with SBCL components | 11,232 | 10,719 | 51.2% |
| SBCL 2.6.11 | 21,778 | 173 | 99.2% |

All 1,794 changes from the previous Lispect image were failures that
became passes. The two engines in that run agreed on 11,183 passes and
124 failures. The image passed 49 cases where SBCL failed. That does
not establish the image's correctness for these cases. It failed 10,595
cases that passed under SBCL. Examples of outstanding areas by test-name
prefix are FORMAT (829 failures), FORMATTER (452), PRINT (316), LOOP (278)
and SUBTYPEP (275).


The [per-test results](ansi.tsv) compare the [earlier Lispect image](../compat/image.tsv),
the first ported image and standard SBCL. The same [upstream suite](https://gitlab.common-lisp.net/ansi-test/ansi-test)
at revision `941290a6151b1c0e5ede819739fe5f46d4b3d6b6` ran in default EVAL mode.
The unmodified driver removes two entries when loaded. The other 21,951
tests run under the upstream RT framework. The individual statuses come
from that framework. A passing case cannot establish conformance of a
function beyond the behavior tested. The tests exercise the live image,
not the subset supported by the closed-program converter.

### Reproduction

Follow the [inventory and run instructions](../compat/README.md) to generate
`target/compat/full.out` and `target/compat/image.tsv` for the current build.
For the independent standard SBCL run, use a fresh copy and keep the debugger
hook available to the tests. Noninteractive debugger suppression aborts the
run in `INVOKE-DEBUGGER.1`. Use the following commands from the repository
root. The comparison command validates the RT summary before joining the
failure names with the inventory.

```sh
root="$PWD"
ref=$(mktemp -d "$root/target/compat/ansi-reference.XXXXXXXX")
git -C target/compat/ansi-test archive HEAD | tar -xf - -C "$ref"
cd "$ref"
sbcl --noinform --no-sysinit --no-userinit --load doit.lsp --quit </dev/null \
  > ../reference.out 2> ../reference.err
cd "$root"
cut -f1,3 bench/sbcl/ansi.tsv > target/compat/baseline.tsv
target/arm64/lispect run bench/sbcl/ansi-report.lisp target/compat/baseline.tsv \
  target/compat/image.tsv target/compat/reference.out > target/compat/compared.tsv
```

Both implementations returned failure status. Some results depend on
implementation choices or on the environment. Treat the raw counts as
measurements of these builds and this suite. The image still has incomplete
I/O, conditions, object dispatch, numeric and reader semantics. Its evaluation
budget can also stop a test before it finishes.

### Paired runtime comparison on macOS arm64

From the repository root, use a new output directory.

```sh
work=$(mktemp -d)
lispect run bench/sbcl/general-driver.lisp > "$work/general.cl"
sbcl --script "$work/general.cl" > "$work/sbcl.log"
lispect-cl "$work/general.cl" > "$work/lispect.log"
```

The driver rotates the 12 workloads over nine rounds. Output columns
are name, calls, elapsed ticks, ticks per second, and checksum. Match
all checksums before comparing median elapsed seconds per call. The
two systems run identical code, including the timed dispatch loop.
All twelve workloads use 256 calls on both systems. Compilation and the
first invocation are outside the timed interval. This is a local
optimization suite. Escape analysis can eliminate intermediate data
structures. These times do not measure general hash table throughput.

For the large-input comparison run `lispect run bench/sbcl/general-driver.lisp distinct`
and redirect that output to a second file. Each trial calls the same
functions on the 64 distinct arguments 1,000,000 down to 999,937.
Tree walk uses exponential recursion and is only in the original suite.
Keep the two results separate. The consecutive modular product includes
a multiple of its modulus in the large run, making its result zero.
The original suite also exercises products shorter than the modulus.
Run both versions with the same generated file and compare the nine
per-workload checksums before computing ratios.

### Consecutive stopping points

The distinct-input sum can share a loop prefix when the compiler proves
that the transition does not read the final bound. The runtime checks
every argument for unit stride in ascending or descending order. The
result is the sum of the requested states, with no persistent cache.
The original alternating-input run is not eligible. To measure a single
call separately, set the repetition count of the generated distinct
workload to 1 while keeping its size fixed. Report batch elapsed time
separately from single-call latency. The binary64 path preserves the
order of additions and only projects the primary value in an addition.

### Isolating periodic loop reduction at 92a891b

Use the repository root on macOS ARM64 with Python 3, SBCL and a working
`target/arm64/lispect` (or set `LISPECT` to a compatible bootstrap executable).

```sh
build=$(sh bench/sbcl/periodic-build.sh) &&
python3 bench/sbcl/periodic.py "$build"
```

The [build script](periodic-build.sh) archives the pinned source and uses
the same bootstrap executable and CL driver twice. It edits only a temporary
copy of the generated image. **short** is the stock image. **full** makes
the two period lookups return zero and removes the product zero guards.
The four independent modular multiplication chains, reciprocal reductions,
checked map batching and other optimizations stay enabled. This isolates
the work saved for these kernels. Later prefix sharing is absent from both.
The original general and distinct drivers remain separate.

The [runner](periodic.py) appends a [timing harness](periodic.cl) to
the archived [general.cl](general.cl) from 92a891b. Both images and default SBCL run identical CL.
A fourth run adds bounded integer and simple-vector declarations and
`(optimize (speed 3))` to the SBCL kernels, keeping default safety. These
declarations expose some of the information Lispect infers. In particular
the histogram still uses boxed vector elements.

Each timed batch computes the bounds at runtime as
`n - ((4051 * j) & 8191)`. The odd multiplier permutes 8192 offsets.
Use `--shift 0..8191` to move the base down from 65536 (up from 73728
for zero), `--reps 1..8192` for batch size and `--rounds N` for rotations.
Compilation, reference checks, warm-up and printing are outside the timer.
Dispatch, argument generation, guards and summation are included. The
runner saves periodic.cl, typed.cl and the four periodic.* logs in a new
samples-* directory under the build directory. Each log records case, calls, ticks, tick rate and sum.

Python computes independent exact prefixes and checks every batch sum,
including nonzero products individually in the reference. CL assertions
cover 0 through 5, period boundaries and multiples for 32 and 97, the
128 mask period and 129 fallback, 65535 through 65538 and both endpoints
of distinct. A negative mapped bound tests fallback. Separate probes cross
signed 64-bit limits inside a leaf and when adding valid leaf results.
The mapped runtime can retry with exact chunks before committing a sum.

#### Local results

macOS 27.3.1 ARM64, SBCL 2.6.11, default shift, nine rotated rounds of
256 calls. [Raw batch microseconds](periodic.tsv). Median microseconds
per call are batch time divided by 256. The shortest batches take only
tens of microseconds, so small ratio differences are noisy.

| Case | short | full | SBCL | Typed SBCL | full / short | Typed SBCL / full |
|---|---:|---:|---:|---:|---:|---:|
| Branch count | 0.125 | 26.141 | 397.375 | 43.637 | 209.12 | 1.67 |
| Histogram | 0.145 | 35.578 | 333.957 | 146.426 | 246.16 | 4.12 |
| Zero product | 0.121 | 43.086 | 516.105 | 181.531 | 355.81 | 4.21 |
| Nonzero product | 37.832 | 38.066 | 452.762 | 160.090 | 1.01 | 4.21 |
| XOR with shifted index | 18.629 | 18.586 | 460.789 | 19.914 | 1.00 | 1.07 |
| State-dependent polynomial | 158.695 | 158.379 | 568.531 | 176.305 | 1.00 | 1.11 |

For an integer polynomial P, P(i+d) and P(i) agree modulo d.
[periodic.lisp](../../compiler/sbcl/periodic.lisp) uses the checked
nonnegative domain and periods up to 128. A tally uses a whole-period
total times the quotient plus a prefix lookup. Private counters start
with whole-period frequencies and process only the tail. The product
uses a different fact. Any d consecutive factors include a multiple of
d. For n! modulo 65537 all original distinct bounds (999937 to 1000000)
therefore give zero. At 65536 the result is 65536. The zero row times
the same shortcut at smaller bounds to keep the full run affordable.

Use full / short for the effect of skipping iterations within Lispect.
The nonzero product still benefits from four chains. XOR and the nonlinear
recurrence are better controls for ordinary native integer loops. Even
there, SBCL / full includes differences in batching and code generation.
These ratios cannot predict general CL throughput or bootstrap time.

#### Application to the SBCL port

At 92a891b, [ur-install](https://github.com/askdkc/lispect/blob/92a891b885ca4984fe85a297f5a67515f8c15eb3/compiler/sbcl/reduction.lisp#L171-L181)
explicitly skips reduction installation under `--sbcl-source-host`.
The pinned benchmark retains this behavior. The current source host
enables only a [guarded subset](../../docs/sbcl-port.md#source-host-reductions).
Use the [bootstrap comparison](source-host.py) for evidence on SBCL inputs.

In ordinary CL mode, look for pure index-only counts and private histograms.
Check interval bounds, binding dependencies, array escape and evaluation
budget before substitution. A period in an address alone says nothing
about the values read. For example, [bn-window](../../compiler/sbcl/bignum-bits.lisp)
has a repeating bit offset but reads different 29-bit limbs. In
[bb-fill and bb-copy](../../compiler/sbcl/bit-bash.lisp), specialize the
partial boundary words and bulk-process whole words while preserving
overlap direction. Every visible write still matters. Likewise
[mt-init](../../compiler/sbcl/random-state.lisp) depends on the previous
word and writes the state vector. These typed port routines run outside
the CL pattern matcher. Applying similar ideas requires separate changes.
Profile cold-host and XC stages first, then compare stage times, output
artifacts and differential tests on the same inputs before attributing
any port improvement to this optimization.

### Source host dispatch and FASL replay

Use a configured SBCL 2.6.11 tree containing the first 18 Lispect host
FASLs. Retain the earlier image before rebuilding. From the repository root run

```sh
python3 bench/sbcl/host-speed.py "$tree" "$before" target/arm64/lispect-cl
```

The [runner](host-speed.py) copies the tree to a temporary directory,
prints its location and alternates the image order across seven pairs.
Each process runs either [the upstream loader and first 18 host files](host-prefix.cl)
or [five call workloads](host-dispatch.cl). The loader checks the
322-entry build inventory. Each workload checks its result independently.
The runner checks process status, trace counters and printed checksums.
It records elapsed LOAD time and cumulative process GC time in nanoseconds.
The five inner timings are microseconds for the complete loops on Darwin.
Missing inner measurements are marked with a dash.

The seven changes remove temporary prefixed operator names, skip the
empty lexical scope on global reads, fuse table hashing and lookup,
read boxed variable cells once, handle simple call trees up to four
levels directly, allocate two-slot environment frames in one block
with their storage, and reuse the disabled trace marker on calls.
The host still performs dynamic lookup, primary value projection and
budget checks. The normal dispatcher handles other expressions.

[Raw measurements](host-speed.tsv) from macOS ARM64, median milliseconds.
Other builds were active. The numbers compare the complete changeset.

| Workload | Before | After | Elapsed reduction |
|---|---:|---:|---:|
| First 18 host files including setup | 3268.38 | 3252.87 | 0.5% |
| Call workload file including checks | 820.95 | 698.90 | 14.9% |
| Ordinary calls | 245.13 | 219.87 | 10.3% |
| EVAL with two arguments | 162.73 | 141.93 | 12.8% |
| Dynamic variable reads | 185.26 | 165.30 | 10.8% |
| List scan | 109.87 | 95.62 | 13.0% |
| Four nested calls | 118.68 | 74.39 | 37.3% |

For the call workload file, separately compiled dynamic sites went
from 1501 to 1. Median process GC time fell from 182.62 to 127.81 ms.
The small change for the 18-file replay does not establish a bootstrap
speedup. The earlier and later image SHA-256 digests were respectively
`9a2a6827f82c51085445f52cd9d803948b88be66eaf95c618b3ef06a3b84be8c`
and `71ee5b84553a9c73c3e3bc653e1fcc29586b57412dab37cef6cbaed7291f9765`.

A separate [94-file replay](host-replay.tsv) used the same input hashes
and order in both processes. The processes ran concurrently once. Total
LOAD time including setup was 179.27 s before and 165.58 s after.
Within those totals, fndb.lpc took 119.39 s and 108.33 s respectively.
Use `--count 94` to include this heavier file in alternating trials.
The 94-file replay and the 18-file measurements use existing host files.
As a separate correctness check, three compilations of ARM64 parms.lisp
per image produced six identical files with SHA-256
`4d177dae7efbbaa72eec70325e49dfe1af697afca9740c1c04d441ee2659bca5`.
