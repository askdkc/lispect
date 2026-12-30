# Lispect for Apple silicon

## Install on macOS 13 or later

Run this in the extracted macOS folder.

```sh
./install.sh
```

Open a new terminal to use `lispect`.

## Build Emacs

Use the standalone Apple silicon package with GNU Emacs 31.1.90. From the top of a trusted source checkout, run

```sh
lispect compile . --plan
lispect compile .
open "../Lispect Emacs.app"
```

The default output is a sibling of the checkout. To keep scratch files, build products and the application on an external drive, choose a private work directory and an unused application path.

```sh
lispect compile . --work "/Volumes/G-DRIVE/emacs-work" -o "/Volumes/G-DRIVE/Lispect Emacs.app"
```

The packaged driver does not require an installed Emacs, Clang, LLVM toolchain, Python, Make, Autoconf or Texinfo. It uses the macOS shell, system frameworks and `codesign`. The package includes the runtime libraries for this profile, including GMP, GnuTLS, Tree-sitter and libgccjit. Lispect emits the distributed native Lisp units directly. A development checkout without the library pack uses the local runtime libraries listed in `ports/emacs-31.1.90/libraries`.

Lispect matches the supplied C, Objective-C and header files against the supported sources. It compiles 177 editable native Lispect modules and five port objects. The modules preserve the earlier source conversion. Changed native sources that have no corresponding port stop the build and identify the affected paths. This is a version-specific frontend. Use `--emit-lispect ../emacs-project` for an editable project, then `lispect compile ../emacs-project` to build it. Pick a separate `--work` after editing a previously exported project.

The driver converts Elisp in memory, generates the Unicode tables and autoloads with the newly built editor, and checks the actual primitive ABI. The pinned charset data and Info manuals have input digests. Lispect builds and signs the Mach-O images, verifies the startup dump, native functions, initializers, editor commands and garbage collection, then checks startup with both `-q` and `-Q`. The application still uses the Emacs object representation, its collector, bytecode for bootstrap and some nested closures, and macOS frameworks.

Repeat the same command to resume an interrupted build or verify the installed app. The driver checks content hashes before reusing native objects, batches and native Lisp units. A new output path can reuse the signed application. Existing applications are preserved. The older `emacs cross` and comparison commands have separate development dependencies.

## Rebuild the compiler

The native compiler targets macOS 13 or later on arm64. To rebuild, place
the executable and `compiler/lispect.lisp` in one directory as in the macOS
release archive. Run these commands there.

```sh
PATH=/nonexistent ./lispect build compiler/lispect.lisp -o second
PATH=/nonexistent ./second build compiler/lispect.lisp -o third
cmp second third
printf '(print (+ 40 2))\n' | PATH=/nonexistent ./third run -
```

The last command prints 42. Only the running compiler and the Lisp source
are required for the rebuild. There is no Clang, assembler,
linker, SDK, external code signer or Z3 invocation in these commands.
Z3 is still needed for proofs, including theorem-bearing programs.
Local outputs receive a new ad hoc signature. They do not inherit the
distribution certificate. Compare the second and third executables.

## Choosing a route

* The native binary defaults to ARM64 for single-job executable builds and
  runs. Use `--arm64` to request this explicitly.
* The default Lispect runtime uses the general frontend for both
  `--arm64` and `--arm64-reference`. It constructs and validates a C
  translation in memory and emits the executable directly as ARM64.
  The optional packed compiler uses `--arm64-reference` to bypass its
  optimized path.
* `build --c` on the native CLI selects C and Clang. Shared libraries,
  multiple execution jobs and the assembly listing use the C route.
  For C compilation outside a checkout set `LISPECT_RUNTIME_DIR` to the
  directory containing `lispect.h`. Metal requires its own toolchain.
* For MLX tensor operations, use `tools/lispect-mlx` from the extracted
  archive. Run `tools/lispect-mlx check tests/vision.lisp` to type-check
  the example. See `docs/mlx.md` for the libraries and build instructions.
* From a checkout, `make arm64` uses a Lispect seed to rebuild the
  [native runtime and compiler](self-hosting.md). Apple Command Line
  Tools supply the assembler and linker. Use `make bootstrap-arm64`
  to force a full rebuild.
* With a compatible native binary use `make selfhost-arm64 ARM_HOST=/path/to/lispect`
  to force two rebuilds with an empty toolchain path. This target checks
  byte equality, closures and collection. `make test-arm64` runs the
  Lispect integration tests. The output lives in `target/arm64`.

## Compilation and verification

The default frontend reads and checks the whole source, including
contracts, closures and macros. The [Lispect encoder](../compiler/arm64.lisp)
selects ARM64 instructions and resolves branches. The native runtime
provides managed frames, tracing collection and the service vector.

### Numeric optimization in the direct encoder

The [optimizer](../compiler/arm64-opt.lisp) runs in the Lispect compiler.
Use `--arm64` for the optimized native build and `--arm64-reference` for
the original encoder. Neither requires Clang. To disable just the grid
projection, use `--arm64 --no-interval`.

* **Registers and roots.** For a numeric `fold`, construct a graph of pure
  operations, share repeated values and schedule invariants first. The
  last use of each value determines when a register can be reused. Values
  used across iterations stay live. Only the numerical index and carry
  are written back. The optimized loop has no managed objects, calls to
  the collector or temporary root clears.
* **Inlining.** A small, total numeric leaf can be expanded inside a step.
  Evaluate actuals in the caller's scope and bind the formals in a fresh
  scope. Reject guards, partial primitives and effects. A separate rule
  computes pairs of consecutive results for the pure recurrence
  `f(n) = op(f(n-1), f(n-2))` with a constant threshold and an identity
  or constant base case. It keeps the original depth and frame checks.
* **Arithmetic series.** For a total step equivalent to `acc + a*i + b`,
  the scalar encoder can sum a range in constant time. It checks the
  dependency graph for a single positive use of the carry and permits
  scaling by loop invariants. For `lo < hi`, let `n = hi - lo` as an
  unsigned word. The sum of indices is `n*lo + floor(n/2)*(n-1+(n&1))`
  modulo 2⁶⁴. Halving before multiplying preserves the result across
  overflow. Empty ranges keep the seed. Nonlinear steps, effects and
  partial reads keep their existing paths.
* **SIMD.** An additive reduction can use four independent groups of four
  32-bit lanes when the contribution is known to be zero-extended. The
  encoder distinguishes operations preserving only the low word from
  those producing an exact unsigned word. It widens before accumulation.
  A shared affine progression can advance by a fixed stride. The ordinary
  loop consumes any remaining iterations.
* **Intervals.** The native path reuses the [interval proofs](intervals.md).
  When Z3 authorizes the projection, the checked column expression can use
  four signed lanes. Row invariants move outside the inner loop. If the
  final selection contributes zero in all four lanes, the encoder skips
  the remaining calculation. The original formula handles parameters
  outside the checked domain. Without Z3, the compiler skips projection.

The ordinary lowering is retained for unsupported expressions and register
pressure. The translation checker validates the corresponding C and the
solver checks the projection. The [arithmetic laws](../proof/semantics.lisp)
check the empty, even and odd cases of the series recurrence over 64-bit
words. The machine instructions, register allocation
and recurrence rule are tested by differential execution, outside the scope
of these proofs. Run `make test-arm64` with Z3 and `timeout` installed to exercise both
paths. Use `make sync-arm64-opt` after editing the standalone optimizer.

### Text processing

In a macro-free module, a string fold with a single `(cat acc suffix)`
step can reuse its accumulator if the suffix never mentions `acc`. The
first iteration copies the seed, preserving references that may exist
outside the loop. Growth allocates a larger traced object and copies the
prefix. The compiler and the independent C translation checker both check
the source shape. Ineligible loops retain ordinary immutable concatenation.

The optimized ARM64 encoder also recognizes a complete traversal from zero
to `(bytes text)` starting with an empty string. It evaluates an eligible
pure step for all 256 possible byte values. Each case must preserve the
prefix and either skip a byte, copy it, or append at most 255 known bytes.
The evaluator handles single bindings, branches, comparisons, Boolean
operators, simple integer arithmetic, masks, shifts and checked slices of
constant strings. Unsupported expressions keep the ordinary loop.
The encoder builds a 256-entry substitution table. The runtime sizes the result once
and checks remaining capacity during the copy. See the
[HTML](../bench/native/escape-html.lisp) and
[JSON](../bench/native/escape-json.lisp), [percent encoding](../bench/native/percent-encode.lisp)
and [TSV to CSV](../bench/native/report-csv.lisp) examples. The reference encoder
retains the per-byte loop. The table and copy instructions are covered by
execution tests, outside the Z3 proofs.

Rebuild the runtime with `make bootstrap` before using these compiler
changes. The current ARM64 service vector includes the new string and
borrow operations.

### Optional packed compiler

Use `make packed` to build `target/packed/lispect` and `make test-packed`
to exercise the separate C accelerator. Before publishing packed code,
the compiler runs ordinary typed lowering and ownership checks on the
same source. This increases compilation time. The packed path
tokenizes the source into a flat array. Each group records its end index,
so skipping a subtree takes one lookup. Symbols are interned only for the
duration of this compilation. After all function signatures are available,
up to eight workers independently lower definitions. Assembly order follows
the source and places nested functions before their parents.

The Lispect visitor in [packed.lisp](../compiler/packed.lisp) drives
evaluation order, scopes, branches, loops, calls and closure conversion.
The prebuilt [runtime support](../optional/packed/arm64-packed.h) supplies the
scanner, indexed workspace, type and arity checks, binary instruction
templates, relocation and worker scheduling. Each worker has a private
numeric frame stack. Heap allocation and arbitrary runtime services are
unavailable to the visitor. The compiler writes fresh machine words and
patches references after measuring all functions. It reuses no compiled
function, output file, code page or signature digest.

The optimized fragment accepts ordinary definitions followed by one
expression. It supports scalar values, nodes, lists, unary closures and
control flow. Macros, contracts, theorems, explicit verification and forms
outside the fragment use the general translator. Resource limits and
unrecognized operations also select that path. Set `LISPECT_TRACE_ARM64=1`
to see the result of an attempted packed build. `run` uses the general
ARM64 code path. The fast path checks the source types and operands directly
and omits the reference path's parallel C validation. Neither ARM64 encoder
has an end-to-end formal proof. The [differential tests](../tests/arm64.lisp)
compare complete signed executables and exercise changed source, disabling
the visitor, invalid programs, failed publication and independent execution.

### Native ABI and image writer

The register interface passes result, arguments, captures and runtime
services in x0 through x3. Registers x19 through x23 hold the current
frame, arguments, captures, destination and services. Bounded numeric
leaves use stack slots. Heap references live in traced root frames.
For [direct tail recursion](language.md#direct-tail-recursion), both ARM64
encoders point x20 at the next arguments in the current root frame. They
patch the offset once the function's temporary slot count is known. A
backward branch skips the prologue and re-enters the function body,
including any precondition.

The [image writer](../runtime/image.lisp) takes the fixed runtime
sections from the running Mach-O, skips its entire program region and
writes new code into a fresh zero-filled image. It builds an ad hoc code
directory with SHA-256 page hashes using CommonCrypto and stages the
executable before renaming it. The code and literal region is bounded
at 4 MiB. Every executable has a logical size of roughly 4 MiB.

The release includes the runtime built for this compiler ABI. Lisp changes
can be rebuilt directly. Changing the runtime, service table or ABI needs
a matching runtime build. Keep the embedded sources synchronized with
`make sync-packed`, `make sync-arm64` and `make sync-kernel`.

## Measuring a full rebuild

```sh
python3 bench/arm64.py --runs 6
```

The [runner](../bench/arm64.py) starts the same native compiler with
`--arm64` and `--c` on the same source. Each run uses a new process, source
copy, directory and destination. It alternates the order and retains every
timing, including the first. Timing covers launch through publication.
There is no build cache. OS filesystem and process scheduling effects can
still influence results. After timing, the runner compares the emitted C
against the stored translation digest, rebuilds the native compiler again and verifies
the executable signature.

[Six historical paired measurements of the packed compiler](../bench/arm64-results.json) on macOS 27.2.1
arm64 with Apple Clang 21 produced median times of 7.164 ms for native
and 7,527.618 ms for C plus Clang, a ratio of 1,051×. Individual times
ranged from 4.97 to 8.57 ms and 5,493 to 8,523 ms, respectively. This
compares the entire pipelines, including their different checking costs.
It measures compiler rebuild time on this host. It does not predict the
execution speed of generated programs.
