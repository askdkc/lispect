# Lispect native IR on Apple silicon

The shared unit of compilation is a UTF-8 file of S-expressions with the
extension `.lir`. The first form is `(native-module 1)`. Use trusted input.
The format carries target ABI and LLVM metadata supplied by the frontend.

## Emacs source builds

The Emacs application build uses a separate direct Darwin emitter for
the same typed module format. Run `PATH=/nonexistent target/arm64/lispect
compile "$EMACS_SOURCE" --work "$PWD/target/direct" -o "$PWD/target/Direct.app"`
after building Lispect. The [pinned input manifest](../ports/emacs-31.1.90/README.md)
identifies the source revision and platform. Lispect checks the supplied
sources against the manifest before reading the translated modules.
The native compiler checks SSA dominance, ownership and bounds and emits
the required guards. The Darwin backend checks frame storage and edges
before writing objects. Lispect also links the executable and builds ELNs.
The application build does not use the Python single-file driver, Clang
or LLVM code generation.

## Run a complete example

From a source checkout on an Apple silicon Mac, install Python 3, Xcode Command
Line Tools and Z3. Z3 checks the rewrite rules at compiler build time.

```sh
make test-native-ir
tools/lispect compile examples/arm64.lir -o target/scale-test
target/scale-test
tools/lispect compile examples/native-ir.ll --emit-ir -o target/compute.lir
target/arm64/lispect-unit --check-ir < target/compute.lir
tools/lispect compile target/compute.lir -c -o target/compute.o
otool -tv target/compute.o
```

[The executable](../examples/arm64.lir) returns zero if the call to
`scale(5)` returns 40. [The loop example](../examples/native-ir.ll) has
an external dependency on `adjust`, so the last command builds an object.
[The test harness](../tests/native-ir.py) defines that function.

| Input | Default | Options |
| --- | --- | --- |
| `.ll` | Import, check and generate ARM64 | `--emit-ir` saves the imported module |
| `.lir` | Check and generate ARM64 | `-c` stops at the object |
| [C and C++](arm64.md#compile-c-and-c-through-native-ir) | Lispect or Clang frontend, checked IR, direct ARM64 | `--no-clang`, `--emit-ir`, `-c`, `-std`, `-I`, `-D` |
| `.m` | Lispect or Clang ARC frontend, checked IR, direct Darwin ARM64 | `--no-clang`, `--emit-ir`, `-c`, `-framework` |
| `.swift` | Import, check, regenerate LLVM and use Clang | `--emit-ir` saves the module, `--arm64` selects direct generation |

The source path follows `compile`. Use `-o PATH` for the result. For Swift,
`--arm64 -c` uses library mode for scalar exports such as `@_cdecl` functions.
C, Objective-C and C++ use the full Darwin SSA emitter. Replaying saved
IR uses the source filename to choose the appropriate emitter. Python
handles saved IR, Swift and the optional LLVM backend.

## Direct source frontend

The [Lispect source frontend](../compiler/ir-c-family.lisp) tokenizes
C-family source, checks types, builds blocks and selects the Darwin
ARM64 ABI. It constructs native-module forms directly. The existing
object writer and [Mach-O linker](../compiler/emacs-link.lisp) produce a
single-file executable without invoking Clang, LLVM, an assembler or ld.
To require that path, build the compiler first and use `--no-clang`.

```sh
make target/arm64/lispect-unit
tools/lispect compile examples/native-c.c --no-clang -o target/native-c
target/native-c a b
tools/lispect compile examples/native-scalar.cpp --no-clang -o target/native-scalar
target/native-scalar
tools/lispect compile examples/native-message.m --no-clang -c -o target/message.o
tools/lispect compile examples/native-scalar.cpp --no-clang --emit-ir -o target/scalar.lir
```

The C example prints `argc=3 sum=3`. The C++ example returns zero
when the sum of squares is 50. The Objective-C example is a translation
unit for linking with a separately implemented receiver.

The supported source language is a subset of each language.

* Local headers, object-like macros, include guards, simple conditional
  directives, and built-in declarations for selected standard types and
  libc functions. `-I` and `-D` add search directories and definitions.
* Integer and pointer expressions, narrow argument extension, fixed arrays,
  natural-layout records, if/else, short circuit evaluation, conditional
  expressions, while and for loops, break and continue. Scalar locals
  require initialization. The checker can reject known out-of-range
  accesses and add runtime checks when it knows an allocation's extent.
  External pointers generally have no known extent.
* Non-floating-point Darwin ABI arguments, stack arguments, direct calls,
  integer variadic arguments to printf, and plain 8- or 16-byte integer
  and pointer records passed and returned by value.
* C++ free functions, one enclosing namespace, overload selection by
  exact parameter types, C linkage, scalar Itanium symbol names and
  internal specialization of single-type, homogeneous function templates.
* Objective-C interface declarations with scalar returns, typed class and
  instance sends, selector registration and the runtime's receiver and
  selector parameters. The direct frontend does not implement ARC or
  Objective-C class definitions.

General system headers, function-like macros, floating-point source
expressions, arbitrary C++ classes, exceptions and the C++ standard
library exceed the direct subset. The [driver](../tools/compile-file)
tries the native frontend on ordinary single-file inputs. A source
diagnostic may trigger a reported compatibility retry. Explicit standard
and framework options select the compatibility route unless strict mode
is requested. With `--no-clang`, unsupported inputs fail and preserve the
previous output. The compatibility route uses the Clang frontend and
linker driver. Both paths use Lispect's checked ARM64 emitter.

The [frontend tests](../tests/native-frontend.py) run the unit compiler
with no programs on PATH and exercise C, C++ and Objective-C interoperability
using separate callers. For compile-only Ninja rules, set
`CMAKE_C_COMPILER_LAUNCHER`, `CMAKE_CXX_COMPILER_LAUNCHER` or
`CMAKE_OBJC_COMPILER_LAUNCHER` to `/absolute/path/tools/lispect-cc;--no-clang`.
The launcher accepts the build system's driver name but does not execute
it. Lispect writes a Make-style dependency file for `-MD -MT ... -MF ...`.
CMake's own compiler detection and final link remain separate steps.

## Inspecting optimization before ARM64 emission

The compatibility driver normally requests Clang's `-O2` frontend IR. To isolate
the Lispect passes, add `--no-clang-opt` with a C, Objective-C or C++ source.
It selects `-O0 -Xclang -disable-O0-optnone -Xclang -disable-llvm-passes`.
Clang still handles preprocessing, language semantics, constant expressions,
target layout and translation to LLVM IR.

```sh
printf '%s\n' 'unsigned f(unsigned x) { return (((x+19u)+23u)*16u/8u)%128u; }' > target/fields.c
tools/lispect compile target/fields.c --no-clang-opt --emit-ir -o target/fields.lir
tools/lispect compile target/fields.c --no-clang-opt -c -o target/fields.o
otool -tv target/fields.o
```

[The driver](../compiler/ir-cli.lisp) removes unreachable blocks in
simple functions with literal conditions, then audits the reconstructed
instructions. It preserves functions with phi nodes or unsupported
control transfers. [Lispect's IR pass](../compiler/native-ir.lisp)
combines consecutive unflagged integer operations and reduces power-of-two
products, unsigned divisions and remainders. The exported IR retains
SSA numbering. Later passes remove dead definitions and promote eligible
stack slots. For the example, the ARM64 backend combines the addition
constants into 42 and the three bit operations into `UBFIZ #1, #6`.
The [differential test](../tests/c-family.py) checks both source and
saved IR, 32- and 64-bit wrapping and non-power-of-two divisors.

## CMake builds on Darwin ARM64

Build `make target/arm64/lispect-unit` in this checkout. Set
`CMAKE_C_COMPILER_LAUNCHER` and `CMAKE_CXX_COMPILER_LAUNCHER` to the
absolute path of [tools/lispect-cc](../tools/lispect-cc) when configuring
a Ninja build with Clang and Clang++. The launcher takes one ordinary
`-c source -o object` command. Clang preprocesses the input, writes the
dependency file and optimizes the frontend IR. Lispect checks the
reconstructed instructions and emits the Mach-O object in a staging
directory on the destination volume. CMake still drives the system linker.
The default launcher strips debug information and rejects LTO.

To use the checked LLVM backend with CMake on this platform, append
`--llvm` to each launcher list. Run the following from this checkout.

```sh
cmake -G Ninja -S "$SOURCE" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/usr/bin/clang -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  "-DCMAKE_C_COMPILER_LAUNCHER=$PWD/tools/lispect-cc;--llvm" \
  "-DCMAKE_CXX_COMPILER_LAUNCHER=$PWD/tools/lispect-cc;--llvm"
```

Lispect audits the imported IR, regenerates LLVM from its checked module
and inserts runtime guards. Clang compiles that output with LLVM pass
verification enabled. The launcher forwards the optimization level,
`-flto=thin` or `-flto=full`, and `-fprofile-generate` or
`-fprofile-use=FILE` to this second stage. Apply the matching flags
at link time too. Use separate build directories for training and
profile use. The driver commits the object only after both stages succeed.

The common Darwin backend assigns registers along disjoint control-flow
paths, checks overlaps independently, and reserves returns-twice regions.
It can keep incoming arguments in their ABI registers until the first
call. Local array lookups can omit a bounds check when the entire index
range fits the defined allocation. Other accesses retain the ordinary
ownership and bounds rules. Those checks cover tracked allocations and
do not establish memory safety for arbitrary foreign pointers.

The [Groonga frontend test](../tests/groonga-frontend.py) compiles the
unchanged body of `lib/id.c` against a reduced set of declarations extracted
from the release. Its separate C caller checks three functions across
65,537 IDs. This test does not process the complete package headers.
The complete Groonga benchmark still uses Clang for preprocessing, source
analysis and the target IR. The Emacs port uses its pretranslated modules.

The [Groonga build test](../tests/groonga-build.sh) uses the unpacked
[16.1.8 release](https://github.com/groonga/groonga/releases/download/v16.1.8/groonga-16.1.8.tar.gz)
with SHA-256 `1aa4266e548fbafd65d5e481b6e536755c9ef48c8f6b6ed7240192edd015a0cb`.
It assumes CMake, Ninja, pkg-config and local libraries including Onigmo,
MeCab, MessagePack, LZ4 and Zstandard under the Apple silicon Homebrew prefix.

```sh
GROONGA_SOURCE=/absolute/path/to/groonga-16.1.8 sh tests/groonga-build.sh
```

The tested configuration uses RapidJSON, disables simdjson and bfloat16
and selects `-O1 -DNDEBUG`. The frontend uses `-O0` for
`lib/db_wal_recover.cpp` because its optimized conditional pointer fails
the static global offset check. The test leaves that check enabled.
This configuration built [191 C and 29 C++ objects](../bench/native/groonga-arm64.json).
It exercises acquire and release operations, atomic additions, weak C++
definitions, exception tables and typed catch handlers. Ordinary C++
startup functions use the default-priority Mach-O initializer list.
The unoptimized frontend also needs static object-size queries. Lispect
computes the remaining extent of tracked objects and uses the intrinsic's
minimum/maximum convention when the size is unknown. Checked libc calls
remain in the generated program.

The [smoke test](../tests/groonga-smoke.py) checks the Ninja compile
commands and Mach-O headers and verifies the loaded library path in each
client process. It creates a database, closes it and reopens it to test
a filter and an indexed Japanese text search. Neither the upstream
Groonga test suite nor the default Release configuration is covered.
The script removes its build directory on exit.

For a search benchmark, set `GROONGA_BENCH_DATA` to a private directory
outside this checkout. The [runner](../bench/native/groonga-search.py)
reads a local `corpus.json` descriptor. Its `files` array lists JSON files
containing rows of four strings (key, headword, reading, body). For object
records, set `columns` to the four field names in that order. Use unique
keys. Supply 12 alphabetic terms in `fulltext` and six pairs in `combined`.
Each pair is a string of two terms separated by a space or by ` OR `.
The runner samples exact matches and prefixes from alphabetic fields.

```sh
GROONGA_SOURCE=/absolute/path/to/groonga-16.1.8 \
  GROONGA_BENCH_DATA="/absolute/path/to/groonga-benchmark/input" \
  LISPECT_GROONGA_REPORT="/absolute/path/to/groonga-benchmark/run.json" sh tests/groonga-build.sh
```

Each build has a separate temporary database. The runner reopens the
database, disables result caching, warms each group once and compares
all hit counts and sorted result keys. Wall time includes pipe I/O and
JSON decoding. The load timer includes indexing and flushing. The
[summary tool](../bench/native/groonga-summary.py) sums the four groups
in each round before taking the median. Keep local reports, hashes,
queries and profiles private. Share only aggregate results.

The default comparison includes the original frontend, the build with
optimization passes disabled, and Clang. Use `LISPECT_GROONGA_PAIR=1` for
a two-way run. To compare with an earlier checkout, specify its absolute
path as `LISPECT_GROONGA_BEFORE` and a new report path. Reuse matching
builds with `LISPECT_GROONGA_REUSE`. The script never removes a reused
directory. See [the port](../ports/groonga-16.1.8/README.md) for the
separate direct ARM64 comparison.

### Profile-guided Groonga comparison

The six-way run uses the same corpus and queries across builds. It compares plain Clang, direct ARM64 and checked
LLVM at `-O3`, then repeats with profiles. Lispect retains `-O0` for
`db_wal_recover.cpp` in all four builds. The [training script](../bench/native/groonga-train.py)
uses paragraphs from the Japanese manual shipped with Groonga. It derives
training queries from that separate corpus. Direct ARM64 uses the Clang
profile in the frontend. Clang and checked LLVM each train their own
pipeline and use ThinLTO. Repeated plugin entry names and the different
optimization level of the recovery unit can cause profile mismatches.
Clang discards the mismatched counts.

To collect fresh profiles and build all variants, run once in the checkout.

```sh
GROONGA_PROFILE=1 GROONGA_SOURCE=/absolute/path/to/groonga-16.1.8 \
  GROONGA_BENCH_DATA="/absolute/path/to/groonga-benchmark/input" \
  LISPECT_GROONGA_REPORT="/absolute/path/to/groonga-benchmark/profiled.json" sh tests/groonga-build.sh
```

For existing builds the timing step alone needs no compilation.

```sh
python3 -B bench/native/groonga-search.py "$GROONGA_BENCH_DATA" "$CLANG_BUILD" "$LISPECT_PGO" \
  --llvm "$LISPECT_LLVM" --profiled "$DIRECT" "$DIRECT_PGO" "$CLANG_PGO" \
  --rounds 48 --load-rounds 12
```

## Guarded LLVM backend

Use `--llvm` to select the comparison backend explicitly.
The [shared driver](../tools/native-unit.py) also supports the optional
Emacs comparison build.

```sh
tools/lispect compile table.c --llvm -o table
tools/lispect compile table.c --llvm --emit-ir -o table.lir
tools/lispect compile table.lir --llvm -c -o table.o
```

C and C++ retain Clang's normal optimization and vectorization settings
on this path. Every function must pass the typed import and independent
round-trip comparison. Saved modules are lowered again and their guard
helpers checked before LLVM code generation. The compiler sends the
instrumented IR to Clang with LLVM verification enabled. The compact
scalar emitter still rejects modules requiring dynamic guard helpers.
Indirect call checks validate known signatures and guard null targets.
They cannot prove that an arbitrary non-null external function address
is valid. Use trusted source and IR.

## Module and checks

The [importer](../compiler/llvm-import.lisp) represents each function as
`(native (name abi notes...) result-type argument-count slots blocks...)`.
Slots are pairs of type and original register spelling. The first slots
are parameters. An unquoted integer operand refers to a slot. A quoted
operand carries an LLVM constant or global spelling. Blocks have the form
`(block label (parameter-slots...) statements... terminator)`. A branch
edge passes an argument per target parameter. The direct emitter stages
all arguments before overwriting any target slot, including on back edges.

The [shared checker](../compiler/native-ir.lisp) validates module version,
signatures, slot definitions, dominance, edge types and return types.
It tracks allocation extents, derived addresses and lifetime events for
recognized stack, global and heap operations. It rejects provable violations.
The full Darwin and LLVM paths both emit dynamic access guards. A successful
`--check-ir` permits such guards. It does not guarantee direct code generation
or prove arbitrary external pointers safe.

Both `lispect-unit --rewrite` (LLVM output) and the compact direct target check
the input, apply the [same rules](../compiler/ir-rewrite.lisp) once, and
check the result. The default LLVM round trip without rewrites retains the
original operations for comparison. The Z3 proof covers the specified pure
i64 identities. It does not establish whole-module equivalence, absence
of undefined behavior, ARC correctness or correctness of the encoder.

## Shared native optimization

The [native optimizer](../compiler/arm64-opt.lisp) supplies the expression
graph, interning, simplification, scalar selection, register scheduling,
vector opcodes and polynomial series reduction. The [SSA adapter](../compiler/native-ir.lisp)
runs after type, ownership and bounds checks. It accepts adjacent,
single-consumer i32/i64 add, subtract, multiply and bitwise chains.
For defined inputs, add, subtract and multiply with `nsw` or `nuw` have
the same low bits as wrapping arithmetic. These can use MADD and MSUB too.
A call, memory operation, guard, unsupported flag or width change terminates
a chain. Register exhaustion retains the original operations. A leaf whose
only operation is the returned arithmetic expression can write directly
into W0 or X0. Series reduction still requires wrapping arithmetic.

A complete four-block signed i64 fold with a unit increment can use the
same [series reduction](arm64.md#numeric-optimization-in-the-direct-encoder)
as Lispect when the step adds a polynomial of degree at most three in
the index to the accumulator exactly once. The empty range returns its seed.
Higher degrees, effects and unrecognized loops retain their CFG. Native Lisp
keeps its own root and calling convention. Imported Darwin code retains
the SSA control-flow and frame checks and its own ABI. The Lisp-specific
byte substitution and verified voxel projection passes still require
their original source representations.

### Bounds and terminal calls in the full Darwin backend

The [Darwin emitter](../compiler/emacs-ssa-arm64.lisp) also handles
direct C-family input and imported native modules. After checking a
function, it promotes nonescaping integer temporaries to SSA, including
allocations inside loops if the allocating block initializes the slot
before any read. Volatile, atomic and indirect uses prevent promotion.

For a fixed stack allocation or a locally defined array, the emitter can
prove that an access fits from an unsigned conditional edge, a constant
AND mask or a zero extension. A sign extension requires a separate proof
that its sign bit is clear. For an allocation of E bytes, a W-byte access
at stride S needs an unsigned index at most floor((E - W) / S). The proof
matches the exact allocation base, address and extent in the inserted
guard. A join discards the conditional bound. Unknown ranges retain the
runtime check. This pass runs during object emission, after the IR dump.

The checker also summarizes local integer functions with at most eight
arguments and 64 SSA slots. The body must consist entirely of pure
integer expressions, jumps, conditional branches and returns. For each
direct call with matching types, it passes numeric argument bounds into
a private copy of the summary and takes the largest bound over **all**
returns. A missing bound on any exit prevents elimination based on the
result. Logical right shifts, OR and XOR participate in this analysis.
The walk stops after twelve expression levels.

An independent fact is that these leaves cannot change an allocation.
A successful span check can therefore cover the same typed address,
extent and access width across the call even when the return value is
unbounded. An external or indirect call, a store or an unrecognized
body still invalidates that fact. The pass does not move memory accesses
or assume that a function is pure based on its name or attributes.

In a register-only function, a block that returns a local function call
directly can branch to that function with the original return address.
This avoids saving registers on the other paths. The transfer requires
a fixed ABI, a word result and up to six plain i64 or pointer arguments.
The emitter saves arguments that would be overwritten by earlier moves.

Sparse switches compare small literals directly. If a case edge needs
no argument moves, the emitter can use a conditional branch to its
successor, including CBZ for zero. Edges with arguments retain parallel
copies. In framed functions the register allocator considers a value
used in a self-loop a repeated use even if it has only one textual
reference. This allows a saved register to replace a stack access on
every iteration, at the cost of a save and restore per invocation.

Run `python3 -B tests/shared-arm64.py target/arm64/lispect` after building
`target/arm64/lispect-unit`. The checks cover generated branches, traps,
argument permutations, call effects, sparse switches, fused multiply-add
and wrapping series.

To compare two builds, save the old `lispect-unit` before rebuilding.
The [benchmark](../bench/native/index-bounds.py) generates each module
once with the old frontend and passes identical IR to both emitters.

```sh
python3 -B bench/native/index-bounds.py /path/to/old/lispect-unit target/arm64/lispect-unit
```

On macOS 27.3.1 arm64, [16 paired rounds](../bench/native/index-bounds.json)
gave these medians in milliseconds (min–max in parentheses).

| Input | Before | After | Before / after |
| --- | ---: | ---: | ---: |
| C, direct frontend, 16-bin histogram | 33.781 (32.169–34.909) | 8.134 (8.099–8.195) | 4.15× |
| C++, Clang frontend, masked alphabet lookup | 23.566 (18.373–26.807) | 14.618 (14.536–14.820) | 1.61× |

The harness alternates execution order after one warmup pair. Each
process warms the kernel eight times, then times 512 calls over prefixes
of the same 32 KiB buffer, excluding startup, compilation and input
generation. Every checksum matched a Python reference. Both kernels
deliberately exercise bounded indices. The histogram also benefits from
eliminating local storage in the loop. The ratios include all changes
to the backend and do not predict general application speedups.

### Reusing facts across calls

The [follow-up comparison](../bench/native/call-facts.json) uses the
previous candidate as its baseline. The C++ `call_lookup` case passes a
zero-extended byte to a local helper. Clang preserves that call in the
input module. Lispect infers a maximum of 31 for both the low five bits
and the value shifted right by three, so their XOR also fits the table.
Both emitters inline the helper in the final machine code. The new one
also removes the guard and keeps the loop state in registers. Separate
IR tests keep a real call and check that only the redundant guards go.

Across 16 alternating rounds the median for 512 calls fell from 15.359
to 14.682 ms. The previous histogram and direct lookup changed by less
than 0.1%. The time difference includes register allocation. An earlier
experiment removed the guard but left a spill in the loop and was slower.

### Emacs batch comparison

The [editor results](../bench/emacs/native/ssa-bounds.json) compare two
Lispect builds of GNU Emacs 31.1.90. The file labels the previous build
`standard`. Both use the same 177 translated inputs, three unchanged
assembly objects, the same Lisp preloads and a fresh dump for each
executable. The primitive and sort objects were regenerated from the
same port inputs. All 179 recompiled objects matched the measured
candidate byte for byte after the final rebuild.

The [runner](../bench/emacs/native/whole-runtime.py) ran twice with
`--rounds 24`, one warmup pair per session and alternating order.
All returned values and buffer digests matched, with no skipped or
retried trials. Medians below pool the 48 trials. Elapsed time ratios
across all 14 workloads had a geometric mean of 0.991 (after / before).
This small overall difference includes regressions. The runs do not
measure GUI latency or isolate the contribution of each pass.

| Selected workload | Before ms | After ms | Faster pairs |
| --- | ---: | ---: | ---: |
| Keyboard macro | 55.531 | 50.109 | 47/48 |
| Lisp mode and sexp motion | 9.074 | 8.760 | 40/48 |
| Replace | 6.152 | 6.005 | 46/48 |
| Lisp reader | 3.547 | 3.653 | 5/48 |
| Allocate and collect | 13.099 | 13.430 | 3/48 |

### Investigating the reader and GC regressions

[Diagnostic and final samples](../bench/emacs/native/call-facts.json)
use the same batch runner. `original` predates the bounds and terminal
call changes, `previous` includes them, and `current` adds call facts,
sparse switch lowering and loop register allocation. Each comparison
rotated executable order after one warmup per executable. The final
comparison used 24 rounds. All return values and buffer digests matched,
with no skipped or retried measurements. The editors used the same
preloads and separate dumps. These are batch timings, not GUI latency.

| Task | Original ms | Previous ms | Current ms | Current faster than previous |
| --- | ---: | ---: | ---: | ---: |
| Allocate and collect | 13.870 | 14.206 | 13.364 | 24/24 |
| Lisp reader | 3.712 | 3.757 | 3.611 | 19/24 |
| Keyboard macro | 58.198 | 52.097 | 50.760 | 22/24 |
| UTF-8 round trip | 21.196 | 20.943 | 21.607 | 5/24 |

The geometric mean of current / previous median times across all 14
tasks was 0.984. The reader is noisier than GC. The current reader beat
the original in only 14 of 24 pairs. UTF-8 took 3.2% longer than the
previous build, and bytecode and sorting took 1.8% and 1.2% longer.

Two experiments helped separate causes. Compare variants within each
run because machine load varied between runs.

* **Layout.** Sampling for two seconds at 1 ms intervals attributed
  748 of 1,546 GC samples in the previous build to `lp_host_visit`.
  The original and previous object files contained identical instruction
  words for that function, `read0` and `source_buffer_get`. Other code
  shrank, shifting their linked addresses. For an 18-round control,
  insert nonexecuted text padding equal to the difference in text sizes
  after each shortened core object in link order, except before the
  reader object to compensate for a shorter function at its start.
  Restoring the hot code addresses moved GC from 16.228 to 15.797 ms
  and reading from 4.148 to 4.022 ms. GC improved in 16 pairs and reading
  in 11. Layout explains part of the variation. The experiment does not
  identify a particular cache or predictor effect.
* **Passes.** In 20 rounds, bounds and call summaries alone changed 4 of
  the 177 translated modules. GC moved from 13.456 to 13.313 ms and
  reading from 3.637 to 3.742 ms. Adding direct sparse branches moved
  those times to 12.429 and 3.465 ms. This intermediate build predates
  CBZ and loop register changes. The GC visitor's six-way tag dispatch
  went from five instructions per case to two for small literals.
  Branch shortening also changes code layout, so its entire benefit
  cannot be attributed to instruction count.

## Compact direct backend scope

[The bridge](../compiler/ir-arm64.lisp) uses the existing ARM64 instruction
buffer, integer ALU selector, immediate emitter, branch patching and call
fixups. Its stack layout follows the Darwin ABI for scalar functions.
The current limit is eight register arguments and 170 slots per function.

- Integer slots use i1, i8, i16, i32 or i64. Functions return void, i32 or
  i64. Operations include arithmetic, signed and unsigned division and
  remainder, bitwise operations, shifts, comparisons, selection, integer
  truncation and extension, branches, switch and block parameters.
- Integer min/max intrinsics over i32 and i64 lower to compare and select.
  Internal functions use local symbols. C++ `linkonce_odr` functions use
  weak definitions. Template instantiation runs in the frontend.
- Direct calls take i32, i64 and addresses of private byte literals.
  The supported `printf` ABI uses a literal format and at most seven
  integer or literal-pointer arguments in Darwin stack slots.
  General variadic functions remain unsupported. Supported memory accesses
  use matching i32 or i64 locals allocated in the entry block. Pointer
  arguments are not a general memory interface.
- The emitter supports scalar Swift entry and reflection records. General
  globals, ARC, indirect calls, floating point, vectors, unwinding and
  accesses requiring dynamic guard helpers exceed this compact subset.
  Swift and Objective-C frontend support is still limited to the subset
  accepted by the importer.

### Groonga search measurements

The [application report](application-performance.ja.md) gives aggregate
results for a Japanese dictionary sample. The search benchmark uses a
persistent Groonga CLI, without a PostgreSQL or HTTP layer.
