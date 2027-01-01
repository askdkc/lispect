# Lispect for Apple silicon

## Install on macOS 13 or later

Run this in the extracted macOS folder.

```sh
./install.sh
```

Open a new terminal to use `lispect`.

## Compile a PHP script (experimental)

Install PHP 8 CLI with the tokenizer extension and Python 3. In a source
checkout, use `tools/lispect` or put `target/arm64` on your PATH after
running `make arm64`.

```sh
cat > hello.php <<'EOF'
<?php
$name = $argv[1] ?? 'world';
echo "Hello, {$name}!", PHP_EOL;
EOF
lispect compile hello.php -o hello
./hello
./hello Lispect
```

The two runs print `Hello, world!` and `Hello, Lispect!`. PHP tokenizes and
syntax-checks the script without running it. Lispect compiles the translated
expressions into an ARM64 executable that runs without PHP or Python.

The frontend accepts straight-line scripts with `echo`, `print`, `<?=`,
inline HTML, variable assignments, string interpolation, concatenation,
`strlen`, and integer addition, subtraction and multiplication. Use UTF-8
strings without NUL bytes and keep integer results within signed 64-bit
range. PHP's conversion to floating point on overflow is unsupported.
Use `$argc` and positive constant indices into `$argv`. Supply each argument
or provide a string fallback with `??` to avoid a runtime error.

Functions, loops, includes, and general arrays are unsupported. A failed
build preserves the previous executable. Run `make test-php` to compare
the native output with PHP CLI.

## Compile a Go file (experimental)

Use a single `package main` file with a `main` function. Install Go on your
PATH. From a checkout, use `tools/lispect` or put `target/arm64` on your
PATH after running `make arm64`.

```sh
cat > hello.go <<'EOF'
package main

import "fmt"

func main() {
    fmt.Println("Hello, world!")
}
EOF
lispect compile hello.go -o hello
./hello
```

Go runs the frontend, which parses and type-checks your file with the Go
standard library. Lispect compiles the translated functions into a native
ARM64 executable. The executable runs without the Go toolchain.

The frontend supports straight-line functions, constants, initialized
locals, and expressions over strings, booleans, `int` and `int64`. Output
supports `fmt.Print`, `fmt.Println`, and constant `fmt.Printf` formats with
`%s`, `%d`, `%t`, `%v` and `%%`. The built-ins `print` and `println` write to
stderr. Read arguments with `os.Args[1]` and other positive constant
indices, or use `len(os.Args)` for the count including the executable.

Loops, reassignment, goroutines, other imports and multi-file packages
are unsupported. A failed build leaves an existing executable intact.
Run `make test-go` to compare sample programs against Go's compiler.

## Compile native IR directly

Use `tools/lispect compile examples/arm64.lir -o target/scale-test` to try the
[shared IR and direct ARM64 backend](native-ir.md). The same path accepts
LLVM text files and can be selected with `--arm64` for scalar Apple source files.

## Compile C and C++ through native IR

On Apple silicon, install Xcode Command Line Tools, Python 3 and Z3. In
a source checkout try the [C](../examples/native-c.c) and
[C++](../examples/native-cpp.cpp) programs.

```sh
make test-c-family
tools/lispect compile examples/native-c.c --no-clang -o target/native-c
target/native-c a b
tools/lispect compile examples/native-cpp.cpp --arm64 -o target/native-cpp
target/native-cpp a b
tools/lispect compile examples/native-cpp.cpp --emit-ir -o target/square.lir
tools/lispect compile target/square.lir -c -o target/square.o
clang++ target/square.o -o target/square
```

The programs print `argc=3 sum=3` and `square=9`. The C example uses
[Lispect's own source frontend and linker](native-ir.md#direct-source-frontend).
The C++ example uses standard library headers and requires Clang compatibility.
For a C++ example that compiles with `--no-clang`, use
[native-scalar.cpp](../examples/native-scalar.cpp). The compatibility
driver receives LLVM IR and checks the reconstructed instructions before
adding guards. Both drivers emit the Darwin object in Lispect.

The defaults are C17 for `.c` and C++17 for `.cpp`, `.cc`, `.C`, `.cxx`
and `.c++`. Use `-std=c++20` to select another standard and repeat `-I`
and `-D` for include paths and macro definitions. Compile one translation
unit at a time. All three C-family frontends use the checked Darwin
emitter shared with Emacs, including supported globals, indirect calls and
dynamic bounds guards. The emitter writes default-priority initializer
pointers to Mach-O `__mod_init_func`. Custom priorities, associated
initializers and thread-local storage still stop the build. There is
no automatic fallback to Clang object generation.

Use `--no-clang-opt` to feed the direct compiler IR from Clang with
LLVM optimization passes disabled. This keeps Clang's parser, type
checker and platform ABI. The [native IR guide](native-ir.md) describes
how to inspect Lispect's own optimizations.

[Single-file measurements](../bench/native/c-family-arm64.json) record the
source, object code size and elapsed times. Each of three multiply-add
functions lowered to one MADD and one RET for C, Objective-C and C++.
The comparison used an already built checkout. A read-only distribution
still compiles the helper in private storage on each invocation.

## Compile an Objective-C or Swift file (experimental)

Install Xcode Command Line Tools, Python 3 and Z3 on Apple silicon. Building
the importer verifies its built-in i64 rewrite with Z3. From a source
checkout, use `tools/lispect` in place of `lispect` to build the importer on demand.

```sh
printf '%s\n' '#import <Foundation/Foundation.h>' \
  'int main(void) { @autoreleasepool { puts([@"hello" uppercaseString].UTF8String); } return 0; }' > hello.m
lispect compile hello.m -o hello
./hello
lispect compile hello.m -c -o hello.o

printf '%s\n' 'import AppKit' 'print(NSStringFromClass(NSWindow.self))' > window.swift
lispect compile window.swift -framework AppKit -o window
./window
```

Objective-C uses ARC and links Foundation by default. Repeat `-framework NAME`
to link other frameworks. For either language, use `-c` without link flags to
emit an ARM64 Mach-O object. Swift input uses executable mode with top-level code.

Clang or Swift emits optimized LLVM IR. Lispect imports the function bodies
as typed native blocks, checks them and compares regenerated IR with the input.
Objective-C uses Lispect ARM64 generation, including supported ARC runtime
calls and attached return-value handshakes. Swift uses Clang for object
generation by default. The original language driver links the result.
Unsupported instructions stop the build and leave previous output intact.
These checks do not prove ARC ownership or program equivalence. Only single
source files are supported. Run `make test-apple` to exercise both frontends.

## Build Emacs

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
  overflow. Empty ranges keep the seed.
* **Quadratic and cubic sums.** For a step of the form `acc + p(i)`,
  the compiler tracks polynomial degree through addition, subtraction
  and multiplication. It samples the contribution at three or four
  consecutive indices starting at `lo` and computes forward differences.
  The sum over `n` indices is the sum of each difference of order `j`
  multiplied by `choose(n, j+1)`, including the original value at order
  zero. This takes constant time even with runtime coefficients.
  To compute `choose(n,4)`, let `k = floor(n/2)` and `u = n-1+(n&1)`.
  The encoder uses `choose(k,2) * u * (u-2) / 3`. All factors of two
  are removed before multiplication, and division by three uses its
  inverse modulo 2⁶⁴. Higher degrees, effects, partial reads and products
  involving the accumulator keep their existing paths.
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
check the affine recurrence and the polynomial recurrence for the empty
range and all four residues of the trip count modulo four over 64-bit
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
The evaluator handles parallel `let` and sequential `let*` bindings,
including the [hex encoder](../bench/native/hex.lisp). Every initializer
must be supported, even if its value is unused. The evaluator also handles
branches, comparisons, Boolean operators, simple integer arithmetic,
masks, shifts and checked slices of constant strings. Unsupported expressions keep the ordinary loop.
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
