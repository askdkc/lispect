# Lispect

English · [日本語](GUIDE.ja.md)

**Turn an AI coding mistake into a rule the next build enforces.**

Lispect is a statically typed Lisp for coding agents and their reviewers.
When an agent fixes a bug, write down what must stay true alongside the fix.
If a later edit breaks that rule, Lispect rejects the verified build and can
show the agent an input that explains why. The rule survives a new session,
a new model, or a change of maintainer.

On Apple silicon, Lispect compiles directly to ARM64. The compiler,
runtime and bootstrap are written in Lispect. The current source build
uses [NEON instructions for eligible numeric loops](docs/arm64.md#numeric-optimization-in-the-direct-encoder)
and can use [Metal](docs/metal.md) and [MLX](docs/mlx.md) for GPU workloads.
[See the single-threaded comparison with hand-written C](#benchmarks).

## Build the current compiler

On an Apple silicon Mac with macOS 13 or later and
Apple Command Line Tools, run these commands from the repository root.

```sh
make bootstrap
target/arm64/lispect eval '(+ 20 22)'
target/arm64/lispect build --arm64 bench/mix.lisp -o target/checksum
target/checksum 100000000
```

The outputs are `42` and `214747980183327845`. The [bootstrap](docs/self-hosting.md)
rebuilds the runtime and compiler twice and compares the two generations
byte for byte. Install Z3 for proofs and automatic interval optimization.

To convert an existing Lispect ARM64 executable to Intel macOS, run
`tools/lispect rosetta target/checksum -o target/checksum-intel`.
The [x86-64 translator](docs/rosetta.md) also targets Linux with
`--target linux`.

## Windows x86-64

On Apple silicon with Zig installed, run `make windows-kit`. Extract
`target/windows/Lispect-Windows-x86_64.zip` on Windows and run
`.\lispect.exe check .\closures.lisp` in PowerShell. The
[Windows compiler](docs/windows.md) uses Zig for native builds and Z3
for verification. Run `.\Rosetta.exe .\closures.arm64` to print `42`
without either tool. Only run trusted programs.

## Linux x86-64

Run `make linux-x86_64` from a clean checkout on Linux with Python 3.9+,
Make, Clang and static libc development files. The bootstrap uses the
bundled seed and checks two generations of C output. Run
`tools/lispect run examples/closures.lisp` on Linux to print `42`.
On macOS, install Zig with `brew install zig` and use the same Make target
to cross-compile [the Linux compiler](docs/rosetta.md#linux).

## Default checks and scoped borrows

The source build infers missing function types and checks [ownership](docs/language.md#ownership)
by default. Binding a node to another name or inserting it into a graph
moves the handle. Use `(share child)` to keep a reference to the same node.
Use a [scoped borrow](docs/language.md#scoped-node-borrows) for stable reads
or exclusive mutation.

```lisp
(defun rename (tree label)
  (with-borrow-mut (view tree)
    (set-tag! view label)))

(let ((tree (node "old")))
  (rename tree "new")
  (print (tag tree)))
```

The compiler rejects use after a move, escaping views and conflicting
borrows. The runtime keeps its alias and bounds checks. Raw native
operations require an explicit `unsafe` form.
To add compile-time proofs, install Z3 and use `--safe`.

```sh
target/arm64/lispect run examples/ownership.lisp
target/arm64/lispect run examples/borrow.lisp
target/arm64/lispect translate --infer examples/safe.lisp
target/arm64/lispect run --safe examples/safe.lisp
```

`translate --infer` shows the inferred types. `--safe` requires proofs for
operations such as indexing a node or taking the head of a list, and
rejects native code and subprocess primitives. [The last example](examples/safe.lisp) prints
`empty`, `answer` and `1000000000000000000`. The ARM64 compiler evaluates
the billion-term sum of odd numbers in constant time.

Shared nodes, cycles and captured values still use tracing collection.
See the [verification limits](docs/verification.md#safe-mode) before
running code from others.

## Validate a change

The source build can [compare contracts and check the executable](docs/validation.md)
against a reviewed baseline. The following command runs the candidate. Keep the
baseline and expected outputs independent of the edits.

```sh
cp examples/clamp.lisp target/candidate.lisp
target/arm64/lispect --json validate --baseline-file examples/clamp.lisp \
  --requirements examples/clamp.checks --reference target/candidate.lisp
```

## Revise an answer with your current agent

Ask the agent already in your chat to use `$lispect-reasoning`. It writes
the draft and revisions. Lispect checks each listed premise and conclusion
locally with ACL2 (default) or Lean 4. The default needs `timeout` and a
prover. It makes no model calls and needs no API key.

An agent can submit its draft directly and follow the returned instruction.

```sh
target/arm64/lispect --json reasoning - <<'DRAFT'
(answer "Four." (= (+ 2 2) 4) (premise "Doubling two gives four." (= (* 2 2) 4)))
DRAFT
```

Use `--loops 1` through `--loops 5` to choose the number of revisions.
The default is one. Proofs cover the listed formulas. The agent must check
for missing premises and mismatches with the text. See the [agent skill,
revision protocol and optional Ollama and OpenCode integrations](docs/reasoning.md).

## Build Emacs on Apple silicon

Use the standalone Apple silicon package with GNU Emacs 31.1.90. From the top of a trusted source checkout, run

```sh
lispect compile . --plan
lispect compile .
open "../Lispect Emacs.app"
```

The default output is a sibling of the checkout. To keep scratch files, build products and the application on an external drive, choose a private work directory and an unused application path. Replace `EXTERNAL-DRIVE` with your drive’s volume name.

```sh
lispect compile . --work "/Volumes/EXTERNAL-DRIVE/emacs-work" -o "/Volumes/EXTERNAL-DRIVE/Lispect Emacs.app"
```

The packaged driver does not require an installed Emacs, Clang, LLVM toolchain, Python, Make, Autoconf or Texinfo. It uses the macOS shell, system frameworks and `codesign`. The package includes the runtime libraries for this profile, including GMP, GnuTLS, Tree-sitter and libgccjit. Lispect emits the distributed native Lisp units directly. A development checkout without the library pack uses the local runtime libraries listed in `ports/emacs-31.1.90/libraries`.

Lispect matches the supplied C, Objective-C and header files against the supported sources. It compiles 177 editable native Lispect modules and five port objects. The modules preserve the earlier source conversion. Changed native sources that have no corresponding port stop the build and identify the affected paths. This is a version-specific frontend. Use `--emit-lispect ../emacs-project` for an editable project, then `lispect compile ../emacs-project` to build it. Pick a separate `--work` after editing a previously exported project.

The driver converts Elisp in memory, generates the Unicode tables and autoloads with the newly built editor, and checks the actual primitive ABI. The pinned charset data and Info manuals have input digests. Lispect builds and signs the Mach-O images, verifies the startup dump, native functions, initializers, editor commands and garbage collection, then checks startup with both `-q` and `-Q`. The application still uses the Emacs object representation, its collector, bytecode for bootstrap and some nested closures, and macOS frameworks.

Repeat the same command to resume an interrupted build or verify the installed app. The driver checks content hashes before reusing native objects, batches and native Lisp units. A new output path can reuse the signed application. Existing applications are preserved. The older `emacs cross` and comparison commands have separate development dependencies.

[Native source port](ports/emacs-31.1.90/README.md) · [Comparison benchmarks](bench/emacs/core/README.md)

## Compile Common Lisp and Emacs Lisp scripts

The source build accepts a [subset of both languages](docs/dialects.md)
without type annotations. On Apple silicon, try the two equivalent scripts.

```sh
make bootstrap
target/arm64/lispect build examples/squares.cl -o target/squares-cl
target/arm64/lispect build examples/squares.el -o target/squares-el
target/squares-cl
target/squares-el
```

Both print `(36 9223372037000250000)`. Neither executable needs SBCL or Emacs.
Use `--lang common-lisp` for Common Lisp files ending in `.lisp`.
Both frontends share a runtime for closures, variable argument lists,
numeric operations and nonlocal exits. See the [compatibility tests](bench/compat/README.md)
for coverage and outstanding failures.

The [stateful Common Lisp image](docs/cl-image.md) now uses a
[partial SBCL source port](docs/sbcl-port.md) with a generational collector
and an in-process ARM64 compiler. The image compiles dynamic forms on
demand and reports unsupported operations as errors.
Build it with `make cl-image`
and run `target/arm64/lispect-cl tests/cl-image/start.cl`.
On macOS ARM64, `lispect-cl` passed **all 21,951 ANSI Common Lisp tests**
in the pinned suite. See the [verification record](docs/ansi-compat-checkpoint.md#2026-12-28-045351-jst--verified-2195121951)
for the suite revision and test inventory.
For the supported ahead-of-time subset, use `make sbcl-program`. See the
[execution benchmarks](bench/sbcl/README.md) for comparisons with SBCL.

The [experimental ELN target](docs/emacs-native.md) supports a specific
Apple silicon build of Emacs 31.1.90. See [editor measurements](bench/emacs/native/README.md)
for command timings in a running Cocoa window and the native function comparison.

For code that needs a running Emacs, `make emacs-module` builds an
[experimental dynamic module compiler](bench/emacs/README.md). The report
details mixed-mode coverage and compares selected functions with native-comp.

Both frontends infer types and integer bounds at call sites. Operations
that fit signed 64-bit arithmetic can use the typed Lispect backend
directly. Calls that may need larger integers keep the dynamic helpers.
See the [comparison with SBCL, Emacs and typed Lispect](bench/dialects/README.md).

## Examples for the extracted package

### Make a regression fail the build

Suppose an agent fixes a percentage clamp that used to turn valid inputs
into zero. Save this as `percent.lisp` in the extracted directory.

```lisp
(defun percent ((x i64)) i64
  (ensures (and (<= 0 result) (<= result 100)))
  (cond ((< x 0) 0)
        ((> x 100) 100)
        (else x)))

(defthm keep-valid-percentages ((x i64))
  (requires (and (<= 0 x) (<= x 100)))
  (= (percent x) x))

(print (percent (arg-int-or 0 42)))
```

Install Z3 for proofs if needed (`brew install z3` with Homebrew), then build
and run the standalone executable.

```sh
./lispect build --verified percent.lisp -o percent
./percent 140
./percent 37
```

The outputs are `100` and `37`. Now change `(else x)` to `(else 0)` and run
`./lispect verify percent.lisp`. You may see a counterexample like this one.

```text
lispect: E_PROOF: keep-valid-percentages: theorem (counterexample to obligation: x=37)
```

Zero still satisfies the range check in `ensures`. The theorem catches the
regression because **every valid percentage must pass through unchanged**.
A verified build now fails. Restore `(else x)` to pass again.

### Interactive work

Run `./lispect repl` to try expressions. The REPL can infer types for
`(defun square (x) (* x x))`. Enter `(square 6)` to get `36`, then `:quit`
to exit.

## Optional MLX support on Apple silicon

Lispect can run tensor operations with MLX, load SafeTensors weights,
crop and resize JPEG images, and read JSON. The v0.17.0 archive includes
the MLX build driver, runtime headers and [vision test](tests/vision.lisp).

To build the example, install Clang, Z3, MLX (including its headers,
native libraries and Metal shaders), json-c and jpeg-turbo. Run these
commands in the extracted directory, replacing `photo.jpg` with a local
JPEG. In a source checkout, run `make mlx` first. The test prints `OK`
on success.

```sh
tools/lispect-mlx check tests/vision.lisp
tools/lispect-mlx build tests/vision.lisp -o vision
./vision photo.jpg tests/vision.json
```

The executable needs MLX and its Metal shaders at runtime. It runs
without Python or Lispect. The compiler checks argument counts and
Lispect types. Proofs do not cover native library calls or GPU behavior.
See the [MLX guide](docs/mlx.md) for library paths and supported operations.

## How Lispect works

1. **Check the code.** `./lispect --json check percent.lisp` checks names,
   types and function calls without running the program.
2. **Prove the rules.** Lispect follows branches symbolically and asks Z3
   whether any allowed input can violate a contract, loop invariant or
   theorem. `./lispect --json verify percent.lisp` gives an agent the error
   location and, when available, a counterexample.
3. **Build a native executable.** `build --verified` requires the proof to
   succeed. The Mac compiler emits ARM64 directly by default. Use `--c` for
   Clang optimization. Programs built with `--jobs 4` use that route too.
   The finished program runs without Lispect or Z3.

## Design philosophy

**Keep the reason for a fix in the repository.** A test for `37` records
one failure. A theorem about every integer from 0 to 100 records what the
reviewer meant. Put verified builds in CI so each agent has to meet the
same requirement.

**Review the rule as carefully as the fix.** The example still allows
`(percent 140)` to return `0`. If inputs above 100 must return 100, make
that a separate claim. Proofs cover the stated properties and modeled safety
checks. Weakening a claim changes what the build guarantees.

[Language](docs/language.md) · [Proofs and limits](docs/verification.md) · [Native compiler](docs/arm64.md) · [Examples](examples/)

## Benchmarks

The [verified optimizer guide](docs/verified-optimizer.ja.md) includes
per-rule opt-ins, fallback conditions and offline replay instructions.

See the [application measurements](docs/application-performance.ja.md) for
historical Emacs and Groonga execution times (not re-measured in v0.17.0
because those benchmarks require external source trees outside this
repository). The [validation guide](docs/validation.md#application-benchmarks)
links the raw samples and reproduction commands.

Unless marked **Historical**, the tables below were measured on **2027-01-02**
using the published **Lispect 0.17.0** macOS ARM64 release binary
(`9cc7520`, SHA-256 `def0639a6ffeefbf289e5245e17429e53cec27a4c7ec99933363a79f52ba2e11`)
on an Apple M6 Mac mini (12 cores, 32 GB RAM, AC power) running macOS 27.3.1
with Apple Clang 21.0.0 and Z3 5.4.1.

### Direct ARM64 vs. hand-written C

We ran Lispect 0.17.0 (`9cc7520`) on an Apple M6 with macOS 27.3.1. Both
programs used one CPU thread. Lispect generated ARM64 directly with
`--arm64`. Apple Clang 21.0.0 compiled the C code with `-O3 -march=native`.

| Workload | Lispect 0.17.0 median (min–max), ms | C median (min–max), ms | C time ÷ Lispect time |
| --- | ---: | ---: | ---: |
| Checksum of 100 million integers | 7.156 (6.893–9.428) | 13.843 (13.555–23.213) | 1.93× |
| 256³ volume, voxel scan in both sources | 1.793 (1.466–2.726) | 12.577 (12.355–20.771) | 7.02× |
| Recursive Fibonacci(32) | 1.719 (1.458–4.834) | 4.544 (4.144–12.361) | 2.64× |
| 512³ volume, C tuned to count columns, per model | 0.120 (0.119–0.128) | 0.174 (0.173–0.175) | 1.45× |

In the companion `--cxx` run (C11, C++20 `-std=c++20 -O3 -march=native`, and
explicit-NEON `mix-neon`), Lispect 0.17.0 medians were 7.297 ms vs. 13.954 ms C
/ 13.963 ms C++ (`mix`, 1.91×), 1.970 ms vs. 12.715 ms C / 13.064 ms C++
(`volume`, 6.45× / 6.63×), 1.728 ms vs. 4.384 ms C / 4.358 ms C++ (`fib`,
2.54× / 2.52×), 0.121 ms vs. 0.175 ms C / 0.175 ms C++ (`batch`, 1.45×), and
7.346 ms vs. 17.682 ms C / 17.745 ms C++ (`mix-neon`, 2.41× / 2.42×).

The two volume rows show why the algorithm matters. Lispect used Z3 to
[verify a rewrite from voxels to columns](docs/intervals.md). The last
row compares it with C that already uses the column algorithm. Both
Fibonacci sources use two recursive calls. Lispect recognizes this
recurrence and computes consecutive terms together.

We measured 21 fresh processes per implementation after one warmup,
alternating execution order. Times include startup and output and exclude
compilation and proofs. For the last row, each process evaluated 16 models
16 times each, and we divided the elapsed time by 256. All outputs matched.
These results apply to the [tested programs](bench/native/) and inputs.

To reproduce the measurements, run the following from the repository root
with Python 3, Clang and Z3 on your PATH. The runner writes your results to
`target/native-results.json` (or `target/native-cxx-results.json` with `--cxx`).

```sh
make bootstrap
python3 bench/native/run.py
```

*Historical (Lispect 0.16.0, `771536b`, recorded in [bench/native/results.json](bench/native/results.json)):*
checksum 6.993 ms vs. 13.545 ms C (1.94×); 256³ volume 1.720 ms vs. 12.465 ms C (7.25×);
Fibonacci(32) 1.734 ms vs. 4.336 ms C (2.50×); 512³ column-tuned batch 0.117 ms vs. 0.171 ms C (1.47×).

### Checksum of 100 million integers in Lispect, SBCL and Python

The [checksum benchmark](bench/bench.py) applies the same bitwise operations to
100 million integers and prints the sum. Every implementation returned
`214747980183327845` on every run.

| Implementation | Threads | Median, ms | Min–max, ms |
| --- | ---: | ---: | ---: |
| Lispect 0.17.0 (direct ARM64) | 1 | 7.361 | 7.194–7.501 |
| Lispect 0.17.0 `--c` (Clang) | 1 | 14.167 | 13.956–14.293 |
| Lispect 0.17.0 `--jobs 4` (Clang) | Up to 4 | 5.885 | 5.672–6.220 |
| Common Lisp (SBCL 2.7.0, typed and precompiled) | 1 | 44.965 | 43.820–45.705 |
| Python (CPython 3.9.6) | 1 | 6,521.677 | 6,305.395–6,637.413 |

We ran the published Lispect 0.17.0 binary (`9cc7520`) on an Apple M6 running
macOS 27.3.1 with Apple Clang 21.0.0 and SBCL 2.7.0. After one warmup per
implementation, we rotated the execution order over seven trials. Each trial
used a fresh process. Times include startup and output but exclude compilation
and proof. In the same run, C `-O3` took 14.197 ms (13.874–14.263), C `-O3`
without auto-vectorization took 30.151 ms (25.632–30.380), and C `-O3` with
manual NEON took 17.823 ms (17.445–18.170).

With SBCL on your PATH, run these commands from the repository root to repeat the comparison.

```sh
make bootstrap
python3 bench/bench.py --iterations 100000000 --runs 7 --script-iterations 0 --compare-c
```

*Historical (Lispect 0.16.0, `771536b`, SBCL 2.6.11):*
direct ARM64 7.005 ms (6.865–7.339), `--c` 13.891 ms (13.511–13.986),
`--jobs 4` 5.821 ms (5.656–5.981), SBCL 2.6.11 40.840 ms (40.084–41.425),
CPython 3.9.6 6,251.525 ms (6,152.149–6,386.730).

### Text processing on repository files

Running [bench/native/text.py](bench/native/text.py) with the published Lispect
0.17.0 (`9cc7520`) compiler (`--arm64`, 5 runs after 1 warmup, byte-for-byte
verified against Python's standard library) measured **3.67 ms** / **4.60 ms**
(two paired passes) to [HTML-escape `compiler/lispect.lisp`](bench/native/escape-html.lisp)
(602,969 bytes in v0.17.0) and **4.19 ms** / **3.87 ms** to
[JSON-encode `bench/sbcl/ansi.tsv`](bench/native/escape-json.lisp) (711,217 bytes).

*Historical before/after comparison (`7093b5a` vs. updated build on macOS 27.3.1 ARM64;
not directly comparable to v0.17.0 because `7093b5a` is an earlier baseline and
`compiler/lispect.lisp` was 468,855 bytes at that revision):*

| Workload (Historical, `7093b5a` baseline) | Previous | Updated | Speedup |
| --- | ---: | ---: | ---: |
| [Escape compiler source for HTML](bench/native/escape-html.lisp), 468,855 bytes | 3,442.11 ms | 4.20 ms | 819× |
| [Encode the ANSI report as a JSON string](bench/native/escape-json.lisp), 711,217 bytes | 8,573.11 ms | 6.48 ms | 1,322× |

The old loops copied the entire growing prefix on every iteration. The
new [ARM64 byte substitution](docs/arm64.md#text-processing) sizes the
output once and fills a single allocation. The ratio depends on input
size and loop shape. See [historical raw samples](bench/native/text-results.json)
and [reproduction instructions](docs/validation.md#runtime-regression-measurement).

### Native compiler rebuild

Running the [rebuild benchmark](bench/arm64.py) with the published Lispect
0.17.0 (`9cc7520`) binary and v0.17.0 `compiler/lispect.lisp` (602,969 bytes)
for six paired builds on the same Mac gave a median of **609.109 ms**
(604.135–612.418 ms) for direct ARM64 and **9,938.613 ms**
(9,907.757–9,968.971 ms) for C via Clang (**16.32×**). The time covers
everything from compiler launch to the finished executable, including the
different checks each pipeline performs.

*Historical (Lispect v0.9.0 binary and smaller v0.9.0 compiler source):*
median **8.708 ms** for direct ARM64 and **7,940.565 ms** for C via Clang (912×).

### 3D volume calculation

Re-running the [3D solid benchmark](bench/solid/README.md) (`make benchmark-metal`)
with the published Lispect 0.17.0 (`9cc7520`) compiler on Apple M6 (15 rotating
trials, excluding process startup; aggregate min/median/max output only, without
per-trial raw samples) gave **0.0945 ms** per 512³ model (0.0880–0.1144 ms) for
automatic up-to-4-thread CPU and **0.0887 ms** (0.0829–0.1017 ms) for
hand-tuned four-thread C++ with hardware square root. For the 16-model 512³
batch (10 trials), automatic CPU took **0.0951 ms**/model, tuned C++ took
**0.0891 ms**/model, and automatic Metal GPU took **0.0358 ms**/model. All runs
matched the coordinate oracle.

*Historical (Lispect 0.7):* **0.0947 ms** per 512³ model for automatic
up-to-4-thread CPU and **0.0867 ms** for hand-tuned four-thread C++.
[MIT License](LICENSE) © 2026 dkc
