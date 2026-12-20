# Rebuilding Lispect from Lispect

[compiler/lispect.lisp](../compiler/lispect.lisp) reads source, parses forms, expands macros, resolves lexical bindings, checks types, converts closures, verifies claims, optimizes reductions, assigns root slots and generates C11. It uses its own first-class functions and managed data structures. [compiler/lispect.h](../compiler/lispect.h) supplies the object representation, garbage collector, primitive operations, file access and process support. Clang compiles and links the generated C.

## Apple silicon without a development toolchain

Use the [direct ARM64 backend](arm64.md) with a native Lispect image and the
compiler source. It emits a signed Mach-O executable. The remainder of this
guide covers the portable C bootstrap and optional Cargo CLI.

## From a source checkout

Use Clang and Make on a POSIX host. The bootstrap runs without Rust, Cargo or Z3. Install Z3 for verification and `make test-hosted`. This release was exercised on macOS arm64.

```sh
make bootstrap
target/selfhost/lispect check compiler/lispect.lisp
target/selfhost/lispect run examples/closures.lisp
target/selfhost/lispect build examples/collector.lisp -o target/counter
./target/counter
make test-hosted
```

The closure example prints `42`. The counter prints `41` and `42`. The tests run assertions on the number of collections and remaining heap objects.

## With an existing Lispect compiler

Once `target/selfhost/lispect` exists, edit the Lisp source and run the following from the project root.

```sh
make selfhost
```

This target has no Cargo or Rust step. To start from a different installation, use `make selfhost HOST=/path/to/lispect`. The compiler looks for `lispect.h` in `compiler/` relative to the working directory. Set `LISPECT_RUNTIME_DIR` to an absolute directory containing that header when working elsewhere. Generated applications need neither the header nor a compiler at run time.

The individual steps can also be run by hand.

```sh
target/selfhost/lispect build compiler/lispect.lisp -o target/b
target/b build compiler/lispect.lisp -o target/c
target/b emit-c compiler/lispect.lisp > target/b.c
target/c emit-c compiler/lispect.lisp > target/c.c
cmp target/b.c target/c.c
target/c run examples/collector.lisp
```

The comparison checks for a fixed point in **generated C**. Executable bytes can differ due to linker metadata. A fixed point alone cannot establish correctness. The integration suite also compiles a modified copy of the compiler and observes the changed diagnostic in the new executable.

## How the bootstrap works

1. Clang compiles [bootstrap/seed.c](../bootstrap/seed.c) against [compiler/lispect.h](../compiler/lispect.h). The seed is a frozen C translation of the Lispect source.
2. That executable reads [compiler/lispect.lisp](../compiler/lispect.lisp) and builds the next compiler. The next compiler builds its successor. Both read and recompile the same source, including the verifier and optimizer.
3. `make selfhost` compares their generated C and runs closure and collector examples before promoting the rebuilt executable. `make test-hosted` adds positive and negative proof tests and a verified parallel build.

Reproduce the release seed with `target/selfhost/lispect emit-c compiler/lispect.lisp > target/candidate.c` and `cmp bootstrap/seed.c target/candidate.c`. After editing the compiler, expect the candidate to change. Refresh the frozen seed only after checking the new fixed point. Changes to the language used by the compiler itself may require an intermediate compiler that understands the new syntax.

The optional [Cargo build script](../build.rs) compiles the same seed and uses it to build the compiler embedded in the combined CLI. No Rust translator participates in the standalone bootstrap.

## Choosing a compiler

| Entry point | Behavior |
| --- | --- |
| `target/selfhost/lispect` | Standalone Lispect compiler with `check`, `verify`, `eval`, `emit-c`, `build FILE -o EXE` and `run FILE [ARGS...]`. Use `--verified` before the file to gate a build or run, and `--jobs N` for parallel reductions. `--json verify FILE` prints a machine-readable success summary. Errors go to stderr as text. Use `-` for stdin. |
| `target/release/lispect` | Combined CLI. Rust provides the REPL, legacy first-order interpreter and serial code generation. The embedded Lispect compiler handles all proofs, parallel builds and higher-order programs. |
| `target/release/lispect build --hosted FILE -o EXE` | Explicitly select the Lispect compiler, including for a first-order program. The same option works after `check`, `run`, `eval`, `describe`, `emit-c` and `asm`. |

The combined CLI accepts managed code in the REPL. Each managed submission compiles to a temporary executable. The REPL retains definitions, and the temporary process owns its heap. The standalone compiler's `emit-c` output includes `lispect.h` by reference. The combined CLI inlines the header. Run only trusted code. The language exposes file reads and primitives that can compile and execute C.

## Runtime and limits

Every generated function reserves a contiguous frame on a shadow stack. All values with references carry an explicit object pointer. Generated code stores intermediate results before issuing another allocating operation. The calling frame retains the callee's arguments and closure throughout the call. Returning drops the frame. Discarded expressions and completed binding scopes clear temporary roots.

An allocation triggers collection when accounted heap storage reaches the threshold. After collection the next threshold is twice the retained size plus 256 KiB. The collector traces roots iteratively through closure environments, list tails, node labels and children. Each object is marked at most once. Sweeping unlinks and frees unreachable objects, including cycles. Live objects have stable addresses. This is a single-threaded, non-moving, stop-the-world collector. Some temporaries can remain rooted until their surrounding function returns. Macro use can cause conservative capture of additional in-scope bindings.

The hosted runtime allows 1,048,576 root slots and 1,024 active frames including the script entry, subject to available memory and C stack. It has no general tail-call elimination. Use `fold` or `while` for long iterations. Hosted errors currently have less precise source locations than first-order diagnostics.

## Verification and parallelism

The standalone compiler checks runtime contracts and assertions. `verify`, `--verified` and theorem-bearing builds also run the [Lispect verifier](verification.md). Z3 receives SMT-LIB through a narrow C process interface. Native binaries do not consult Z3 when evaluating their contracts.

For a parallel fold, the Lispect optimizer emits the worker and chooses its captures, identity, partitions and final combination. The C runtime launches and joins POSIX threads. Workers use private numeric slots and never allocate managed objects or enter the collector. The parent waits before resuming managed execution.

The standalone compiler validates emitted CPU C before use. [Metal kernels](metal.md) require their own proof pass. The Metal backend is maintained in [compiler/metal.lisp](../compiler/metal.lisp). After edits, embed it with `make sync-metal`. The bootstrap compares both copies. The compiler itself can be bootstrapped without GPU access. See the [preservation checks and remaining assumptions](preservation.md). Use `make self-verify` for the [separate translation and source checks](self-verification.md). The target requires Z3. The plain bootstrap still runs without Z3. Both leave the first compiler and generated translations available for inspection.
