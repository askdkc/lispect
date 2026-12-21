# Native Common Lisp and Emacs Lisp comparison

Run from the repository root on Apple silicon with SBCL, native-comp Emacs
and the local ARM64 compiler available.

```sh
python3 bench/dialects/compare.py --runs 9 --out target/dialect-results.json
```

The [recorded samples](results.json) contain milliseconds, environment
information and SHA-256 fingerprints. The Lispect version string identifies
the release series. This test used a working tree build with the dialect
frontends and ARM64 optimizations.

## Apple M6 results

Medians in milliseconds after one warm-up and nine measured trials on
macOS 27.2.1 with GCC and libgccjit 16.2.0. The first three timing columns
cover the whole suite. The remaining columns give time per invocation.

| Engine | Compile | First run | Relaunch | Squares | Fib | Lists |
|---|---:|---:|---:|---:|---:|---:|
| SBCL 2.6.11 | 13.97 | 10.74 | 10.60 | 0.317400 | 0.198849 | 0.042419 |
| Emacs 31.1.90 | 289.92 | 109.84 | 85.80 | 0.301326 | 0.509750 | 0.513333 |
| Lispect, Common Lisp | 12.26 | 57.85 | 2.21 | 0.010869 | 0.000569 | 0.001134 |
| Lispect, Emacs Lisp | 12.82 | 40.60 | 2.06 | 0.010819 | 0.000568 | 0.001133 |
| Typed Lispect reference | 11.01 | 45.25 | 4.39 | 0.010921 | 0.000562 | 1.681890 |

Both frontends came within 1.3% of typed Lispect on squares and Fibonacci.
The [inference pass](../../compiler/dialect-types.lisp) turns the list
pipeline into a single numeric fold. This eliminates both temporary lists.
The typed reference still constructs both lists, so this column measures
an algorithmic improvement specific to a single-use list and pure reduction.
First launch varied considerably, from 32 to 64 ms across the two dialects.

### Before static inference

The [earlier run](before-inference.json) used the same suite source hash,
machine and input sizes. Both dialects used boxed values throughout,
including decimal strings for arithmetic. Medians below are milliseconds.

| Engine | Compile | Squares | Fib | Lists |
|---|---:|---:|---:|---:|
| Lispect, Common Lisp | 59.00 | 160.841 | 141.527 | 24.855 |
| Lispect, Emacs Lisp | 59.14 | 161.359 | 142.040 | 24.848 |

The changes include unboxing, lowering loops to folds, eliminating temporary
lists and enabling the existing ARM64 recurrence optimization. Timing ratios
from these inputs do not predict speedups for other scripts.

## Method

[The shared source](kernels.lisp) contains three untyped functions accepted
by all four language paths. The driver checks all answers in every sample.

| Function | Work per invocation | Expected |
|---|---|---:|
| lp-squares | Sum the squares of 0 through 49,999 | 41,665,416,675,000 |
| lp-fib | Two-branch recursive Fibonacci at 22 | 17,711 |
| lp-lists | Construct 5,000 elements, map 1+ and sum | 12,502,500 |

SBCL uses `compile-file` to produce a FASL. Emacs uses `native-compile` at
speed 2 to produce an ELN. Both load their compiled files in fresh processes
with user initialization disabled. The harness checks `compiled-function-p`
and `native-comp-function-p` for the respective kernels. Lispect takes the
same program as .cl or .el and emits a standalone Mach-O ARM64 executable
using `build --arm64`. No type hints were added to the shared program.

[Typed Lispect](typed.lisp) is a separate reference. It uses fixed-width
integers, folds and typed lists. It sums the mapped values in reverse order.
The ARM64 backend can [recognize the Fibonacci recurrence](../../compiler/arm64-opt.lisp)
and compute consecutive terms together, reducing the number of recursive
calls. This result is specific to that optimization.

## Reading the measurements

* `compile` covers one compiler process from launch to exit, including
  writing the complete suite artifact. These artifact formats differ.
* `first_run` and `relaunch` each time a fresh process running all three
  functions once, including loading, output and exit. The first process
  follows a rebuild. The second reuses the same artifact. The harness warms
  up once and rotates the order of engines between trials.
* The three function columns measure repeated computation within one
  process per engine. A pseudo-terminal provides line-buffered output.
  The harness discards one warm-up cycle, then times intervals between
  checksum lines, dividing by the number of calls. Times include loop,
  checksum, output and GC costs. They exclude launch and compilation.
  The driver repeats short kernels more often to reduce timing noise.
  Each JSON case stores input, answer, SBCL count and Emacs count.
  Each Lispect dialect now uses 2,000, 50,000 and 20,000 calls per interval
  for squares, Fibonacci and lists respectively. The earlier run used one
  call per interval. The new times are too short for reliable single-call
  measurements. Typed Lispect uses `typed_repeats`. Each engine runs the
  same inputs in the same order.

These microbenchmarks do not measure interactive Emacs latency or the
performance of an entire editor. They do not isolate individual allocation,
arithmetic, dispatch or garbage collection costs.
