# Rebuilding Lispect from Lispect

On Apple silicon, the [compiler](../compiler/lispect.lisp),
[bootstrap](../bootstrap/build.lisp) and [native runtime](../runtime/)
are written in Lispect. The machine still needs a first executable. This
checkout ships a compressed, ad hoc signed Lispect compiler for macOS
arm64. Its program and runtime were both generated from Lispect source.
You can supply a compatible compiler of your own instead.

## From a source checkout

Use macOS 13 or later on Apple silicon with Apple Command Line Tools.
Rebuilding the runtime uses the system assembler, linker, SDK and
libSystem. The native build needs no C source, C headers, GPU or Z3.

```sh
make bootstrap
target/arm64/lispect eval '(+ 20 22)'
make test-bootstrap
make test-arm64
make stress-gc-arm64
```

The first command installs the same compiler in `target/arm64` and
`target/selfhost`. The expression prints 42. The bootstrap test copies
only the build inputs into an empty directory, rebuilds and compares the
result with the working compiler. The stress test forces collection before
every managed allocation in the test program.

Use `make native-kit` to package a compiler and only its Lispect sources
in `target/arm64/lispect-native.tar.gz`. The target runs the complete
bootstrap inside the kit and compares the result before packaging it.

To bypass the bundled seed, use a trusted native host such as the 0.10.0
release. The host only has to understand the bootstrap driver and compiler.

```sh
make bootstrap BOOT_HOST=/path/to/lispect
```

For compiler-only changes, `make selfhost-arm64` reuses the installed
runtime and needs no assembler or linker. Supply `ARM_HOST=/path/to/lispect`
to select a different starting image. Use `make bootstrap` after changing
runtime sources or the ABI.

## How the bootstrap works

1. Make verifies the compressed seed's SHA-256 digest and the decompressed
   executable's signature, or uses `BOOT_HOST`. The host runs
   [build.lisp](../bootstrap/build.lisp) in a temporary directory.
2. The driver combines the compiler definitions with
   [native.lisp](../bootstrap/native.lisp). This compiler checks runtime
   definitions with Lispect's type checker. It lowers scalar functions to
   ARM64 assembly using the Darwin calling convention and invokes `as` and
   `ld` to produce a fresh runtime with an empty program section.
3. The general Lispect frontend and ARM64 encoder translate
   `compiler/lispect.lisp` into machine words. The new runtime writes those
   words into a fresh, signed executable. No runtime sections from the
   starting compiler enter this image.
4. That compiler repeats steps 2 and 3. The driver compares both runtime
   images and both compiler executables byte for byte. Make runs two more
   compiler-only generations with `PATH=/nonexistent`, checks equality,
   runs the closure and collector examples and installs the result.

### Trust and reproducibility

The first generation was built using the previous 0.10.0 compiler. The
bundled seed comes from the subsequent fixed point. The checksum detects
corruption and the ad hoc signature checks integrity. Neither authenticates
the publisher. Matching generations show reproducibility under the same
tools and inputs. They do not prove the seed or compiler correct.

To check the bundled seed against an independent host on the same toolchain,
run the following from this revision.

```sh
make bootstrap BOOT_HOST=/path/to/trusted/lispect
gzip -dc bootstrap/lispect-arm64.gz | cmp - target/arm64/lispect
```

Different linker versions can produce different Mach-O layouts. After
reviewing a new fixed point and running the tests, a maintainer can update
the seed with `gzip -n -9 -c target/arm64/lispect > bootstrap/lispect-arm64.gz`
and `shasum -a 256 bootstrap/lispect-arm64.gz > bootstrap/lispect-arm64.sha256`.
The C translation regression fixture in `tests/translation.sha256` is the
digest of `lispect emit-c compiler/lispect.lisp`. Update it separately
after reviewing any intentional changes to the C backend.

### Runtime language and platform boundary

The [heap](../runtime/heap.lisp), [values](../runtime/values.lisp),
[text I/O](../runtime/io.lisp), [terminal](../runtime/console.lisp),
[processes](../runtime/process.lisp) and [image writer](../runtime/image.lisp)
use a restricted Lispect profile with scalar parameters and results.
The runtime must run before the managed heap exists. Its functions use
native stack frames, byte addresses represented as i64, explicit loads
and stores, and a fixed set of Darwin imports. The driver supplies their
type signatures and lowers calls directly. These unchecked operations
are private to the bootstrap. Ordinary Lispect programs cannot use them.
The scalar encoder and memory accesses are outside the formal proofs.

### Optional components and other platforms

`make packed` builds a separate accelerated compiler at
`target/packed/lispect` with the previous C runtime. Use `make test-packed`
to compare its packed and general frontends. This option is useful for
rapid compiler rebuilds. The default Lispect runtime uses the general
frontend, which also validates a C translation in memory.

`--c`, parallel jobs, shared libraries, Metal and MLX retain their platform
backends. These paths and the cross-language benchmarks include non-Lispect
sources. On other POSIX hosts, `make bootstrap HOST=/path/to/lispect`
requires an existing compatible Lispect host and Clang. The bundled seed
only runs on Apple silicon.

## Compiler and REPL

Both `target/selfhost/lispect` and `target/arm64/lispect` include the REPL, command-line driver and verifier. Run `lispect --help` for commands. Use `--json` before `describe`, `check` or `verify` for machine-readable output. The `asm` command uses Clang. The `emit-c` output includes `lispect.h` by reference.

The [REPL](../compiler/repl.lisp) retains the original definitions and infers missing types for each submission. A child compiler checks the candidate definitions and dependent calls. The session commits them only after compilation and execution succeed. The native Apple silicon REPL can evaluate expressions with an empty toolchain PATH. The portable REPL uses Clang. Proofs still require Z3. Run only trusted code. The language exposes file reads and process execution.

After editing `compiler/repl.lisp`, run `make sync-repl` to embed the changes in the single-file compiler. `make check-kernel` rejects differences. The [Lispect tests](../tests/suite.lisp) link against the same compiler definitions. Run `make test` from the repository root.

## Runtime and limits

Every managed function reserves a contiguous frame on a shadow stack. All values with references carry an explicit object pointer. Generated code stores intermediate results before issuing another allocating operation. The calling frame retains the callee's arguments and closure throughout the call. Returning drops the frame. Discarded expressions and completed binding scopes clear temporary roots.

Each list cell owns a single header. Its integer head occupies the code word and its tail occupies the traced label slot. A closure owns its fixed capture vector in the same allocation. The native runtime encodes its capacity as the bitwise complement of the capture count. The C runtime uses a flag. Only growable nodes allocate a separate child buffer. Shared tails and captured objects remain reachable through the usual tracing rules.

For ordinary nodes the code word holds zero, a positive shared reader
count, or a negative exclusive generation. A mutable view carries the same
generation in its numeric slot. Release invalidates the generation. The
runtime rejects conflicting reads and writes and refuses to wrap the
generation counter. A borrow keeps the owner rooted and never exposes an
address into the growable child vector.

An allocation triggers collection when accounted heap storage reaches the threshold. After collection the next threshold is twice the retained size plus 256 KiB. The collector traces roots iteratively through closure environments, list tails, node labels and children. Each object is marked at most once. Sweeping unlinks and frees unreachable objects, including cycles. Live objects have stable addresses. This is a single-threaded, non-moving, stop-the-world collector. Some temporaries can remain rooted until their surrounding function returns. Macro use can cause conservative capture of additional in-scope bindings.

The hosted runtime allows 1,048,576 root slots and 1,024 active frames including the script entry, subject to available memory and C stack. The compiler reuses the current frame for [direct tail recursion](language.md#direct-tail-recursion) without a pending postcondition. Each iteration stores the next arguments in a traced area beyond the temporary slots and clears the used temporaries before jumping back to the precondition.

## Verification and parallelism

The standalone compiler checks runtime contracts and assertions. `verify`, `--verified` and theorem-bearing builds also run the [Lispect verifier](verification.md). The runtime sends SMT-LIB to a Z3 child process. Native binaries do not consult Z3 when evaluating their contracts.

For a parallel fold, the Lispect optimizer emits the worker and chooses its captures, identity, partitions and final combination. The C runtime launches and joins POSIX threads. Workers use private numeric slots and never allocate managed objects or enter the collector. The parent waits before resuming managed execution.

The standalone compiler validates emitted CPU C before use. [Metal kernels](metal.md) require their own proof pass. The Metal backend is maintained in [compiler/metal.lisp](../compiler/metal.lisp). After edits, embed it with `make sync-metal`. The bootstrap compares both copies. The compiler itself can be bootstrapped without GPU access. See the [preservation checks and remaining assumptions](preservation.md). Use `make self-verify` for the [separate translation and source checks](self-verification.md). The target requires Z3. The plain bootstrap still runs without Z3.
