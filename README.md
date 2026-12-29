# Lispect

English · [日本語](README.ja.md)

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

## Install the macOS command

On Apple silicon with macOS 13 or later, open the unpacked [package](https://github.com/askdkc/lispect/releases/tag/v0.13.0) directory
containing `install.sh` and paste this block into zsh.

```sh
./install.sh
export PATH="$HOME/.local/bin:$PATH"
lispect eval '(+ 20 22)'
```

You should see `42`. The installer copies the package to
`~/.local/share/lispect/releases` and links `~/.local/bin/lispect` to its launcher.
You can move or delete the unpacked directory. The installer adds the PATH setting to `~/.zshrc` once.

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

## Emacs core experiment

[Build and install Emacs from source with Lispect on macOS (step-by-step guide in Japanese)](docs/emacs-macos.ja.md)

`make emacs-core` builds an experimental scalar C and Objective-C translator
for Apple silicon. The [core comparison](bench/emacs/core/README.md) describes
the selected Emacs 31.1.90 kernels, build steps, and measurements of
rendering, input, garbage collection and local subprocess I/O.

The Emacs 31.1.90 ELN build supports Darwin 27.2.0 and 27.3.0 on Apple silicon.
With Command Line Tools and Homebrew installed, run this inside the
extracted Emacs source directory. Use paths without spaces.

```sh
brew install autoconf texinfo gcc libgccjit gnutls tree-sitter pkgconf
lispect emacs cross all
```

This builds both apps, compares them and generates ELNs in a new
`lispect-emacs31` directory next to the source. From another directory,
pass just the source path instead.

```sh
EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
lispect emacs cross all "$EMACS_SOURCE"
```

To install the app, run this from the Emacs source directory after the build.

```sh
lispect emacs install ../lispect-emacs31 "$HOME/Applications/Lispect Emacs 31.app"
```

Choose a fresh work directory and destination. The app loads nine
strictly compiled editor commands on ordinary startup. The full ELN
tree, including test resources, stays in the work directory. The port
still requires the host C and Objective-C toolchain for initial import.

To rebuild without an Emacs C checkout, export a source kit once on
the configured build machine. Use a matching Lispect checkout and
the same Darwin toolchain and libraries for the rebuild.

```sh
tools/lispect emacs export "$EMACS_SOURCE/../lispect-emacs31" target/kit31
tools/lispect emacs rebuild target/kit31 target/rebuilt31
python3 tests/emacs-kit.py target/kit31 target/rebuilt31
```

The rebuild compiles the core, gnulib and helper programs, bootstraps
Emacs Lisp from source, then creates a new portable dump. It retains
external libraries and the host byte compiler. Only the 28 list selectors
and nine editor commands are installed as strict Lispect ELNs.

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

## Quick start with v0.13.0

[Download Lispect 0.13.0](https://github.com/askdkc/lispect/releases/tag/v0.13.0)
for macOS ARM64, Windows x86-64 or Linux x86-64. Each archive has a
matching SHA-256 file. See the [Windows and Linux quick start](docs/binaries.md)
for the tools needed to compile and verify programs.

On an Apple silicon Mac running macOS 13 or later, download and verify
the archive before running the compiler. The standard macOS archive contains a
Developer ID signed CLI from CLICKEYS Inc. (team `A5ADGHS2V7`). Apple
notarization has not been performed for this release.

```sh
curl -fLO https://github.com/askdkc/lispect/releases/download/v0.13.0/lispect-0.13.0-macos-arm64.tar.gz
curl -fLO https://github.com/askdkc/lispect/releases/download/v0.13.0/lispect-0.13.0-macos-arm64.tar.gz.sha256
shasum -a 256 -c lispect-0.13.0-macos-arm64.tar.gz.sha256
tar -xzf lispect-0.13.0-macos-arm64.tar.gz
cd lispect-0.13.0-macos-arm64
codesign --verify --strict ./lispect
./install.sh
export PATH="$HOME/.local/bin:$PATH"
lispect eval '(+ 20 22)'
```

This prints `42`. You can also rebuild the compiler from the included source
without installing a compiler toolchain.

```sh
./lispect build compiler/lispect.lisp -o second
./second build compiler/lispect.lisp -o third
cmp second third
```

A silent `cmp` means the two generations are byte-for-byte identical.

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
crop and resize JPEG images, and read JSON. The v0.13.0 archive includes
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

### Text processing on repository files

These are same-source comparisons with the previous Lispect build
(`7093b5a`) on macOS 27.3.1 ARM64. Both compilers used `--arm64`.
Each median covers five fresh processes per compiler after one warmup.
Measurements include input and output. Python independently checked
every output byte.

| Workload | Previous | Updated | Speedup |
| --- | ---: | ---: | ---: |
| [Escape compiler source for HTML](bench/native/escape-html.lisp), 468,855 bytes | 3,442.11 ms | 4.20 ms | 819× |
| [Encode the ANSI report as a JSON string](bench/native/escape-json.lisp), 711,217 bytes | 8,573.11 ms | 6.48 ms | 1,322× |

The old loops copied the entire growing prefix on every iteration. The
new [ARM64 byte substitution](docs/arm64.md#text-processing) sizes the
output once and fills a single allocation. The ratio depends on input
size and loop shape. See [raw samples](bench/native/text-results.json)
and [reproduction instructions](docs/validation.md#runtime-regression-measurement).

### Direct ARM64 vs. hand-written C

We ran the current source build on an Apple M6 with macOS 27.2.1. Both
programs used one CPU thread. Lispect generated ARM64 directly with
`--arm64`. Apple Clang 21 compiled the C code with `-O3 -march=native`.

| Workload | Lispect | C | C time ÷ Lispect time |
| --- | ---: | ---: | ---: |
| Checksum of 100 million integers | 7.195 ms | 14.097 ms | 1.96× |
| 256³ volume, voxel scan in both sources | 1.762 ms | 12.913 ms | 7.33× |
| Recursive Fibonacci(32) | 1.792 ms | 4.577 ms | 2.55× |
| 512³ volume, C tuned to count columns, per model | 0.122 ms | 0.178 ms | 1.46× |

The two volume rows show why the algorithm matters. Lispect used Z3 to
[verify a rewrite from voxels to columns](docs/intervals.md). The last
row compares it with C that already uses the column algorithm. Both
Fibonacci sources use two recursive calls. Lispect recognizes this
recurrence and computes consecutive terms together.

Each entry is the median of 21 runs after one warmup, alternating
execution order. Times include startup and output and exclude compilation
and proofs. The last row divides each process time by 256 models. All
outputs matched. These results apply to the [tested programs](bench/native/)
and inputs.

To reproduce the [recorded measurements](bench/native/results.json), run
the following from the repository root with Python 3, Clang and Z3 on
your PATH. The runner writes your results to `target/native-results.json`.

```sh
make bootstrap
python3 bench/native/run.py
```

### Earlier releases compared with other languages

The [checksum benchmark](bench/bench.py) mixes 100 million integers and
prints their sum. Every implementation returned `214747980183327845`.
We ran the comparison twice, changing only how Lispect compiled the loop.
The single-threaded build used direct ARM64 in the first run and Clang
in the second. The four-thread build used Clang in both runs.

| Implementation | Threads | Run 1 · default | Run 2 · `--c` |
| --- | ---: | ---: | ---: |
| Lispect 0.9.0 | 1 | 811.146 ms | 16.500 ms |
| Common Lisp (SBCL 2.6.11, typed and precompiled) | 1 | 43.224 ms | 41.089 ms |
| Python (CPython 3.9.6) | 1 | 7,475.764 ms | 7,055.964 ms |
| Lispect 0.9.0 `--jobs 4` | Up to 4 | 6.871 ms | 7.548 ms |

These are historical 0.9.0 results. In the current source build,
[direct ARM64 generation](docs/arm64.md#numeric-optimization-in-the-direct-encoder)
vectorizes this loop with NEON. Use `--arm64-reference` for a comparison
with the original encoder.

Apple M6, macOS 27.2.1, Apple Clang 21. Each median covers seven fresh
processes after one warmup, including startup and output. Compilation and
proof time are excluded.

### Native compiler rebuild

The [rebuild benchmark](bench/arm64.py) used the same v0.9.0 binary and
compiler source for six paired builds on the same Mac. Median time was
**8.708 ms** for direct ARM64 and **7,940.565 ms** for C via Clang.
The 912× difference covers everything from compiler launch to the finished
executable, including the different checks each pipeline performs.

### 3D volume calculation

In the [Lispect 0.7 benchmark](bench/solid/README.md), Lispect automatically
converted a 512³ voxel scan into column counts. It took **0.0947 ms** per
model with up to four CPU threads. Hand-tuned four-thread C++ using the
same method took **0.0867 ms**. These are medians of 15 interleaved trials
on an Apple M6, excluding process startup.

[MIT License](LICENSE) © 2026 dkc
