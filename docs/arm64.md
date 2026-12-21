# Lispect 0.10 for Apple silicon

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
* `build --arm64-reference` forces the general frontend and original
  ARM64 encoder. This path also constructs and validates a parallel C
  translation in memory. It needs no C toolchain. Use it for an independent
  check of the optimized result.
* `build --c` on the native CLI selects C and Clang. Shared libraries,
  multiple execution jobs and interval specialization use the C route.
  For C compilation outside a checkout set `LISPECT_RUNTIME_DIR` to the
  directory containing `lispect.h`. Metal requires its own toolchain.
* For MLX tensor operations, use `tools/lispect-mlx` from the extracted
  archive. Run `tools/lispect-mlx check tests/vision.lisp` to type-check
  the example. See `docs/mlx.md` for the libraries and build instructions.
* For a source-only checkout without a native compiler, `make arm64`
  first uses Clang to build the C seed and the prelinked runtime. A change
  to the C runtime calls for `make bootstrap-arm64`.
* With a compatible native binary use `make selfhost-arm64 ARM_HOST=/path/to/lispect`
  to force two rebuilds with an empty toolchain path. This target checks
  byte equality, closures and collection. `make test-arm64` runs the
  Lispect integration tests. The output lives in `target/arm64`.

## Compilation and verification

A native build reads the entire input into a new process. The packed path
tokenizes the source into a flat array. Each group records its end index,
so skipping a subtree takes one lookup. Symbols are interned only for the
duration of this compilation. After all function signatures are available,
up to eight workers independently lower definitions. Assembly order follows
the source and places nested functions before their parents.

The Lispect visitor in [packed.lisp](../compiler/packed.lisp) drives
evaluation order, scopes, branches, loops, calls and closure conversion.
The prebuilt [runtime support](../compiler/arm64-packed.h) supplies the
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

The register interface passes result, arguments, captures and runtime
services in x0 through x3. Registers x19 through x23 hold the current
frame, arguments, captures, destination and services. Bounded numeric
leaves use stack slots. Heap references live in traced root frames.
For [direct tail recursion](language.md#direct-tail-recursion), both ARM64
encoders point x20 at the next arguments in the current root frame. They
patch the offset once the function's temporary slot count is known. A
backward branch skips the prologue and re-enters the function body,
including any precondition.

The [image writer](../compiler/arm64-image.h) takes the fixed runtime
sections from the running Mach-O, skips its entire program region and
writes new code into a fresh zero-filled image. It builds an ad hoc code
directory with SHA-256 page hashes using CommonCrypto and stages the
executable before renaming it. The code and literal region is bounded
at 4 MiB. Every executable has a logical size of roughly 4 MiB.

The release includes the runtime built for this compiler ABI. Lisp changes
can be rebuilt directly. Changing the C runtime, service table or ABI needs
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
with the checked-in seed, rebuilds the native compiler again and verifies
the executable signature.

[Six paired measurements](../bench/arm64-results.json) on macOS 27.2.1
arm64 with Apple Clang 21 produced median times of 7.164 ms for native
and 7,527.618 ms for C plus Clang, a ratio of 1,051×. Individual times
ranged from 4.97 to 8.57 ms and 5,493 to 8,523 ms, respectively. This
compares the entire pipelines, including their different checking costs.
It measures compiler rebuild time on this host. It does not predict the
execution speed of generated programs.
