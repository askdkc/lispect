# Lispect

Lispect is a small, statically typed Lisp for coding agents and the people reviewing their changes. Write a function and its contract together, try it in a REPL, get a counterexample when a claim fails, then build a standalone native executable from the same file.

[Self-hosting guide](docs/self-hosting.md) · [Language specification](docs/language.md) · [Proof system](docs/verification.md) · [Performance measurements](docs/performance.md)

## Direct ARM64 self-hosting

The [Apple silicon compiler](docs/arm64.md) can rebuild itself from one Lisp
file with no Rust, Cargo, Clang or external signer. In the macOS binary
archive, run the following from the extracted folder.

```sh
PATH=/nonexistent ./lispect build compiler/lispect.lisp -o second
PATH=/nonexistent ./second build compiler/lispect.lisp -o third
cmp second third
```

With only a source checkout, use `make arm64` for the initial bootstrap.
It uses Clang once to build the seed and runtime. The native compiler then
lives at `target/arm64/lispect`.

[Six paired, uncached rebuilds](bench/arm64-results.json) took 7.16 ms
through ARM64 and 7,528 ms through C and Clang at the median on one Mac.
The 1,051× ratio applies to full compiler rebuilds. The packed path uses
direct type checks and binary emission. Use `--arm64-reference` for the
general frontend with an independent C translation check.

## Python shared libraries

The self-hosted compiler automatically places bounded numeric leaves on the stack.
Use [the shared ABI](docs/shared.md) to call them from Python with ctypes or pass
strided input buffers to native sum and early-exit scans.

```sh
make bootstrap
target/selfhost/lispect build --shared --batch '(sum add-one (i64 1 0))' examples/shared.lisp -o target/math.dylib
```

The [Astrally benchmark](bench/astrally/README.md) compares generated libraries
with the previous C++ pixel counter and measures a three-frame EXR finish.
The [Apple silicon comparison](bench/astrally/README.md#apple-silicon-and-metal)
covers GPU EXR checks, contour distances and parallel CPU controls.

## Automatic interval reductions

Compile the [ordinary solid-modeling loop](bench/solid/volume.lisp) directly. No GPU syntax, geometry hint or problem-specific theorem is required. The [optimizer](compiler/interval.lisp) discovers eligible 2D and 3D counts and asks Z3 to check the proposed rewrite before using it.

```sh
make bootstrap
target/selfhost/lispect optimize bench/solid/volume.lisp
target/selfhost/lispect emit-proof bench/solid/volume.lisp > target/volume.smt2
target/selfhost/lispect build --jobs 4 bench/solid/volume.lisp -o target/solid-volume
./target/solid-volume 9 224 56
target/selfhost/lispect emit-kernel bench/solid/volume.lisp > target/auto.lisp
```

The program prints `36046920`. For a different geometry see [the 2D ring](examples/ring.lisp). [Discovery rules and proof scope](docs/intervals.md) describes the supported language fragment and the guarded fallback.

## Native Metal compute

```sh
make bootstrap
target/selfhost/lispect verify bench/solid/voxel.lisp
target/selfhost/lispect emit-metal bench/solid/voxel.lisp
target/selfhost/lispect build --verified bench/solid/voxel.lisp -o target/volume
./target/volume 9 224 56
```

On a Mac with Metal access the last command prints `36046920`. [Kernel language and runtime](docs/metal.md) covers typed vectors, matrices, buffer files, proof rules and batch dispatch. See [the vertex transform](examples/transform.metal.lisp) for a matrix example. Run `make benchmark-metal` for the hardware comparison.

## Checking the compiler

Run `make self-verify` from the project root with Clang, Make and Z3. It checks two generations of the compiler's sequential C translation, proves nine theorems about selected compiler code and verifies programs using mutable graphs, general loops and I/O. No Rust installation is needed for this target.

[Self-verification scope](docs/self-verification.md) · [Translation checker](proof/translation.lisp) · [Compiler theorems](proof/laws.lisp)

The standalone compiler checks each CPU C translation against its source before publishing or executing the output. The [semantic checks](docs/preservation.md) include 55 obligations for frames, control, reductions, collector graphs, streams and selected runtime primitives. The solver checks 222 obligations over 29 source helpers with [explicit input conditions](proof/domains.sexp). A general proof of correctness for the whole compiler remains open.

## Standalone compiler

[Lispect 0.8](compiler/lispect.lisp) implements its own reader, type checker, macro expander, closure conversion, verifier, parallel reduction optimizer and C generator. A clean bootstrap uses Make, Clang and the checked-in C seed. Proofs use the `z3` executable. Rust and Cargo are optional.

```sh
make bootstrap
target/selfhost/lispect verify examples/higher-order.lisp
target/selfhost/lispect build --verified --jobs 4 bench/mix.lisp -o target/mix
target/mix 10000000
make selfhost
make test-hosted
```

The higher-order example proves 23 obligations. The checksum is `21474829453926644`. Run from the project root so the compiler can find [its runtime header](compiler/lispect.h). For other working directories set `LISPECT_RUNTIME_DIR` to the absolute path of `compiler/`.

Here is one property the verifier can prove without knowing what `f` computes.

```lisp
(defun apply-twice ((f (fn (i64) i64)) (x i64)) i64
  (ensures (= result (funcall f (funcall f x))))
  (funcall f (funcall f x)))

(defthm repeat ((x i64) (f (fn (i64) i64)))
  (= (apply-twice f x) (funcall f (funcall f x))))
```

The claim holds for every pure, total callback of this type. The [full example](examples/higher-order.lisp) also applies a closure that captures an offset. The [deliberately false example](examples/rejected/callback.lisp) produces a counterexample with a callback input and output.

## Optional combined CLI

Use this entry point for the interactive REPL, the legacy interpreter, assembly inspection and structured diagnostics. Its Cargo build embeds the same Lispect compiler. Both CLIs run the same Lispect verification and parallelization code.

```sh
cargo build --release --locked
export PATH="$PWD/target/release:$PATH"

lispect eval '(+ 20 22)'
lispect examples/clamp.lisp 140
lispect verify examples/clamp.lisp
lispect build --verified examples/clamp.lisp -o target/clamp
./target/clamp -20
```

The first two commands after setup print `42` and `100`. The executable prints `0`. It runs without the Lispect compiler, source file or Z3. The default native target is the build host's CPU.

Here is [clamp.lisp](examples/clamp.lisp) in full.

```lisp
(defun clamp ((x i64) (lo i64) (hi i64)) i64
  (requires (<= lo hi))
  (ensures (and (<= lo result) (<= result hi)))
  (cond ((< x lo) lo)
        ((> x hi) hi)
        (else x)))

(defthm already-in-range ((x i64))
  (requires (and (>= x 0) (<= x 100)))
  (= (clamp x 0 100) x))

(print (clamp (arg-int-or 0 42) 0 100))
```

The postcondition alone would allow a function that always returns the lower bound. The theorem rules that implementation out by requiring every in-range value between 0 and 100 to stay unchanged. Writing independent claims helps a reviewer see what the code actually promises.

## Using it with an agent

1. Read the existing signatures with `lispect --json describe FILE`. Each function produces a JSON line with its source line, signature and contract flags.
2. Run `lispect --json check FILE` for a quick static pass over the whole file. Untyped arguments, wrong return types, missing names and impure contracts fail before any script expression runs.
3. Run `lispect --json verify FILE` to check domains, safety, termination measures, invariants, postconditions and theorems. Inspect the witness before editing the implementation or the contract.
4. Build with `lispect build --verified FILE -o EXE`. A failed verification or Clang invocation preserves the previous output. Check the exit status before running it.

```sh
lispect --json verify examples/rejected/overflow.lisp
```

This intentionally fails. A signed integer cannot increase past its maximum.

```json
{"ok":false,"file":"examples/rejected/overflow.lisp","line":2,"column":1,"code":"E_PROOF","message":"strictly-larger: theorem (counterexample to obligation: x=9223372036854775807)"}
```

Errors go to stderr with one-based line and column, or zeros for a tool error without a source position. Successful `check` and `verify` summaries go to stdout. The `obligations` field is `null` for typechecking alone. Script stdout belongs to the program. File commands exit with 0 on success or 1 on error.

### Interactive work

```sh
lispect repl
```

Press **Tab** to complete built-ins, names defined in this session and commands such as `:describe`. Press Tab twice to list alternatives. Use **↑** and **↓** to recall entries, **Ctrl-R** to search history and **Ctrl-C** to cancel the current input. A multiline form is one editable entry.

The REPL can infer parameter and return types for `defun`. Try these forms one at a time.

```lisp
(defun square (x) (* x x))
(square 6)                       ; 36
(defun identity (x) x)
(identity 42)                    ; 42
(identity "hello")               ; hello
:describe
```

Multiplication fixes the type of `x` and the result of `square` to `i64`. For `identity`, `:describe` shows `(defun identity ((x ?1)) ?1)`. The two occurrences of `?1` mean that each call returns the same type it receives. Each call is checked before execution. Source files and `lispect eval` still require explicit signatures.

Use `:verify` to check stored definitions. Give any remaining generic functions concrete types first. A failed redefinition leaves the previous definitions available. Use `:reset` to clear definitions and `:quit` or **Ctrl-D** to exit.

The terminal saves up to 1,000 entries in `~/.lispect_history` on exit. Start a submission with a space to keep it out of history. Recalling a definition requires submitting it again. Piped input never reads or writes history. The REPL recovers from individual errors. For a pass/fail process in CI, use a file command.

### More examples

| Goal | Command |
| --- | --- |
| Check cyclic graph updates | `lispect verify examples/graphs.lisp` |
| Prove a general loop terminates | `lispect verify examples/while.lisp` |
| Check symbolic I/O requests | `lispect verify examples/compiler-io.lisp` |
| Run a shebang script | `./examples/script.lisp 3` |
| Check the safety of list reversal | `lispect verify examples/lists.lisp` |
| Prove the odd-number sum by induction | `lispect verify examples/invariant.lisp` |
| Expand a macro with a fresh binding | `lispect examples/macros.lisp` |
| See a contradiction rejected | `lispect verify examples/rejected/contradiction.lisp` |
| Inspect optimized assembly | `lispect asm bench/mix.lisp` |
| Build the parallel checksum | `lispect build --verified --jobs 4 bench/mix.lisp -o target/mix` |

Use `-` for standard input. With `run`, all tokens after the file name become program arguments. A plain script enforces runtime contracts. A `defthm` automatically requires a whole-file proof before execution or compilation. Use `--verified` before the file to enforce that requirement even when a file has no theorems.

## Implementation and boundaries

In [the compiler](compiler/lispect.lisp), `verify-all` checks functions, claims and script expressions. `symbolic` interprets expressions under path conditions. `apply-symbolic` handles concrete and unknown callbacks. `reduction` and `parallel-fold` select eligible loops and generate their worker, partition and merge code. The [C runtime](compiler/lispect.h) provides the tracing collector, Z3 process transport, primitive operations and thread launch/join.

The optional combined CLI keeps the Rust [interpreter](src/eval.rs) and [serial backend](src/native.rs) for ordinary first-order programs. `--verified`, `verify`, theorem-bearing builds, closures and `--jobs N` with N greater than one select Lispect. Use `--hosted` after a command to select it explicitly.

Proofs trust the translation and Z3, with no independently checked Lean proof term. Verification covers explicit claims and modeled safety properties. List proofs track lengths and treat elements read with `car` as arbitrary. Mutual recursion and strict `arg-int` are outside the proof fragment. See the [verification guide](docs/verification.md) for the full limits.

## 3D modeling benchmark

The [Apple M6 results](bench/solid/README.md) show a 515× single-thread speedup at 512³ for identical Lispect source with interval projection on versus off. Tuned four-thread C++ had a 0.0867 ms median for one model, followed by automatically optimized four-thread Lispect at 0.0947 ms. In batches of 16, automatically generated Metal reached 0.0356 ms per model, with substantial timing overlap with handwritten Metal.

## Historical checksum benchmark

On the 0.1 optimized first-order path on an Apple M6, the verified 100-million-item checksum took 14.213 ms on one thread and 5.931 ms with `--jobs 4`. The four-thread run was 1,112× faster than a CPython loop and 6.86× faster than typed SBCL, including process startup. These historical ratios apply to that workload and compiler version. Version 0.6 uses different code generation. [See the measurements and reproduce them](docs/performance.md).

## Development checks

```sh
cargo fetch --locked
cargo fmt --all -- --check
cargo clippy --offline --all-targets -- -D warnings
cargo test --offline
```

The optional Rust tests require Z3 and Clang. Use `make test-hosted` after bootstrap to exercise the standalone compiler without Cargo. Integration tests run scripts, compile native binaries, compare their results and failures, and check that rejected builds leave existing artifacts untouched.
