# SBCL components in lispect-cl

This is a partial source port from SBCL 2.6.11, revision
[deb779f4](https://github.com/sbcl/sbcl/tree/deb779f4c2a8997a4d7aae4882e95cb90a718215).
The [generated Lispect](../compiler/sbcl/generated.lisp) ships with the
source tree. Building or running the image requires no installed SBCL.
The reference comparisons do require SBCL.

## How to count progress

The [source map](sbcl-port-map.tsv) records one module per tracked source
file in the repository root, `src/`, `tools-for-build/` and `contrib/`.
The pinned inventory includes other architectures and bundled libraries.
It includes Lisp, Lisp expressions, ASDF, grovel, C, headers and assembly.
The exact suffixes are in [the inventory tool](../compiler/sbcl/inventory.lisp).
Data files, shell orchestration and the upstream test tree are separate.
These 1,242 files form a conservative inventory of the whole source port,
not the smaller set loaded by an individual ARM64 build.

The [manifest](../compiler/sbcl/ports.lisp-expr) identifies the upstream
file, owning implementation, focused test and scope. Unlisted files count
as unported. Only complete adaptations count in the numerator. A verified
partial entry has evidence only for its stated scope. A Lispect-specific
entry identifies an existing alternative implementation. Running original
Lisp source on the image does not establish a source port.

| File classification | Count |
|---|---:|
| 移植済み | 8 |
| 部分移植 | 59 |
| Lispect固有実装 | 8 |
| 未移植 | 1,167 |

Use `make check-sbcl-map` to compare the published map and license
notices with the pinned checkout. It checks file coverage and references.
The behavioral evidence is a separate check. For a change, run only the
focused command covering the changed function and its immediate caller.

| Contract | Focused verification |
|---|---|
| Finite single and double float kernels, isolated from the CL image | `make test-sbcl-float-functions` with an existing Lispect executable. The matching SBCL reference is [float.cl](../tests/cl-image/float.cl). |
| IEEE bit fields and signed bit access | `make test-sbcl-unit-fields` or `make test-sbcl-unit-constructors` |
| Floating-point masks and flags | `make test-sbcl-unit-traps`, `make test-sbcl-unit-mask` or `make test-sbcl-unit-rounding` |
| Numeric conversions and complex division | `make test-sbcl-unit-bignum`, `make test-sbcl-unit-ratio` or `make test-sbcl-unit-complex` |
| Cross-compiler arithmetic | `make test-sbcl-unit-cross-reader`, `make test-sbcl-unit-cross-arithmetic` or `make test-sbcl-unit-cross-sqrt` |
| Character codes and ordering | `make test-sbcl-cross-char` or `make test-sbcl-char-order` |
| Numeric and string hashes | `make test-sbcl-unit-sxhash`, `make test-sbcl-unit-crosshash` or `make test-sbcl-unit-string-hash` |
| Reader and math journal | `make test-sbcl-unit-reader`, `make test-sbcl-unit-journal` or `make test-sbcl-unit-memo` |
| Early list and type helpers | `make test-sbcl-unit-list`, `make test-sbcl-unit-type-fold` or `make test-sbcl-unit-type-macros` |
| Function names and cyclic trees | `make test-sbcl-unit-names` or `make test-sbcl-unit-tree` |
| Numeric intervals, NaN and complex component types | `make test-sbcl-unit-numeric-type` |
| ARM64 structure field offsets and signed layout bitmaps | `make test-sbcl-unit-raw-layout` |
| Structure storage, inheritance, copying, #S arguments and circular references | `make test-sbcl-unit-raw-slots` |
| Dispatch reader tokens, feature expressions and base character names | `make test-sbcl-unit-sharp-reader` |
| Array shapes and element types | `make test-sbcl-unit-array`, `make test-sbcl-unit-array-types` or `make test-sbcl-unit-array-storage` |
| All 978 external symbol spellings | `make test-sbcl-exports` |
| Early clock constants, lambda-list keywords, BOOLE and implementation identity | `make test-sbcl-early` |
| Host standard input, propagation of errors, relative paths and restarts | `make test-sbcl-host` |
| String views passed to packages, streams and pathnames | `make test-sbcl-views` |
| Upstream UCD parser, ranges and record interning | `make test-sbcl-ucd` |
| List keys, collisions and UCD interning under a fixed budget | `make test-sbcl-hash` |
| Structure stores and canonical versus compatibility decomposition | `make test-sbcl-decomposition` |

The UCD probe extracts original definitions with `lispect-sbcl --defuns`
and runs identical input under each engine. Stock SBCL is used only as a
separate reference. Preserve [COPYING](../compiler/sbcl/COPYING) and
[CREDITS](../compiler/sbcl/CREDITS), including the PCL and LOOP notices.

## Build and use on Apple silicon

```sh
make cl-image
target/arm64/lispect-cl '--eval=(list (digit-char-p #\９) (ldb (byte 4 4) #xAB))'
make sbcl-program
target/sbcl-port/suite
```

The first invocation prints `(9 10)`. The second runs the precompiled sample.
For a custom closed program, set `SBCL_PROGRAM` and `SBCL_APP` explicitly.

```sh
make sbcl-program SBCL_PROGRAM=tests/sbcl-typed.cl SBCL_APP=target/typed-example
target/typed-example
```

Run `make benchmark-sbcl-port` to compare in-process execution time with
standard SBCL. This target requires SBCL. Timing uses the same workload
sources for all engines. It omits the time spent compiling, loading and
starting the processes.

The program converter supports a smaller language than the live image.
It accepts fixed-arity definitions and a subset of literals, calls,
branches, local bindings and single-accumulator `dotimes` reductions.
It rejects unknown operations. Use `lispect-cl` for the dynamic path.

## Reproduce the translation

```sh
git clone --depth 1 --branch sbcl-2.6.11 https://github.com/sbcl/sbcl.git target/sbcl-port/sbcl
make test-sbcl-port
```

An existing checkout can be supplied with `SBCL_SOURCE=/absolute/path/to/sbcl`.
The build checks the [input hashes](../compiler/sbcl/inputs.sha256), translates
the selected roots, type-checks them as part of the image, and compares
the generated text byte for byte. `make sync-sbcl-port` publishes the
translation locally after validation. The source selection is in
[`sc-units`](../compiler/sbcl/convert.lisp). The C tokenizer comes from
the Lispect scalar C frontend.

## Coverage

| SBCL input | Converted native definitions |
|---|---:|
| src/code/list.lisp | 61 |
| src/code/numbers.lisp | 24 |
| src/code/target-char.lisp | 17 |
| src/code/string.lisp | 15 |
| src/code/pred.lisp | 2 |
| src/code/funutils.lisp | 1 |
| src/code/seq.lisp | 1 |

Of the 121 converted definitions, 108 are public entry points. Some source
definitions are wrappers around compiler intrinsics. The [image ABI](../compiler/sbcl/runtime.lisp)
supplies operations on Lispect pairs, numbers, strings and error transfers.
The Lisp source for 14 additional functions and three macros is embedded
for evaluation at initialization, including tree substitutions, `tree-equal`,
`complement` and `constantly`. The image compiles these definitions at initialization.

The Common Lisp package is seeded from the 978 names in SBCL's
`src/cold/common-lisp-exports.lisp-expr`. Exported names do not imply
complete function implementations. The [Unicode converter](../compiler/sbcl/unicode.lisp)
compresses the corresponding source data into 2,174 searchable character ranges.
It covers letter categories, simple reversible case pairs and decimal
digits. It does not implement the complete Unicode database or normalization.
The C translation covers the unsigned mixing operations in `hopscotch_hmix`
from `src/runtime/hopscotch.c`, adapted to keys without SBCL pointer tags.
The enclosing hash table is still Lispect's. The image also adapts
[association-list searches and set operations](../compiler/sbcl/lists.lisp)
from `src/code/list.lisp` and the integer length and bit counts from
`src/code/bignum.lisp`.

## Numeric, character and early compiler functions

The `test-sbcl-unit-*`, `test-sbcl-char-order` and `test-sbcl-cross-char`
targets use an existing Lispect executable and isolated source definitions.
They have no build prerequisites. The [image-level IEEE checks](../tests/cl-image/ieee.cl) cover the public
entry points. Only selected image calls have been checked. The new FASL,
constructor and compiler changes still need integration verification.

| SBCL source | Lispect adaptation |
|---|---|
| `float-from-bits.lisp`, `target-float.lisp`, `float.lisp` | [Field assembly, rationalization, signaling NaNs, signed zeros and conversion](../compiler/sbcl/float.lisp). The image stores finite dyadics and preserves the sign and fraction of nonfinite values. |
| `float-trap.lisp`, `arm64/parms.lisp` | [Mode and flag fields](../compiler/sbcl/float-trap.lisp) are private to each image. [Mask expansion](../compiler/sbcl/float-api.lisp) uses the image's existing nonlocal exit cleanup. Hardware signal handling is absent. |
| `bignum.lisp`, `numbers.lisp`, `irrat.lisp` | [Bignum conversion](../compiler/sbcl/bignum-float.lisp), [component arithmetic](../compiler/sbcl/complex.lisp) and [selected nonfinite mathematical functions](../compiler/sbcl/irrat.lisp). |
| `cross-char.lisp`, `target-char.lisp` | [Host ASCII](../compiler/sbcl/cross-char.lisp) and [target case ordering](../compiler/sbcl/characters.lisp) have separate entry points. |
| `string-hash.lisp`, `cross-sxhash.lisp`, `target-sxhash.lisp` | [Word and character-code hashes](../compiler/sbcl/sxhash.lisp) and [image entry points](../compiler/sbcl/hash-api.lisp). Public SXHASH uses four cons levels. The image's EQUAL table still uses eight for Unicode record keys. |
| `reader.lisp`, `cross-float-reader.lisp`, `cross-float.lisp` | [Reader](../compiler/cl-reader.lisp), [target conversion](../compiler/sbcl/cross-float-reader.lisp), [exact host calculations](../compiler/sbcl/cross-float.lisp) and [in-memory memoization](../compiler/sbcl/cross-api.lisp). The math journal reader and package cleanup still need an image-level check. |
| `array.lisp`, `generic/vm-array.lisp` | [Bounds, shape comparison, row-major indexing and numeric element widths](../compiler/sbcl/array.lisp). The [array bridge](../compiler/sbcl/packed-array.lisp) roots a single numeric data vector. Displaced arrays use the original data and an element offset. |
| `early-extensions.lisp`, `function-names.lisp` | [Early predicates and type combinators](../compiler/sbcl/early-extensions.lisp), [name checks](../compiler/sbcl/function-names.lisp) and [macro expansion](../compiler/sbcl/early-api.lisp). Custom names still need compiler linkage. |

### Numeric data and relocation tests

Each command below exercises an individual source unit with the existing
Lispect executable. None has an image or compiler build prerequisite.

| Source | Adaptation | Focused command |
|---|---|---|
| `src/compiler/arm64/array.lisp` | [Packed fields](../runtime/sbcl/lanes.lisp) and [heap access](../runtime/sbcl/packed.lisp) | `make test-sbcl-unit-packed-lanes` |
| `src/code/specializable-array.lisp` | [Target widths and retained host arrays](../compiler/sbcl/specializable-array.lisp) | `make test-sbcl-unit-xc-registry` |
| `src/compiler/dump.lisp` and `src/code/load.lisp` | [Float and vector](../compiler/sbcl/numeric-fop.lisp), [integer and rational](../compiler/sbcl/exact-fop.lisp) and [text](../compiler/sbcl/text-fop.lisp) operations | `make test-sbcl-unit-fop-roundtrip` |
| `src/code/debug-var-io.lisp` | [Delta-coded fixup lists](../compiler/sbcl/debug-var-io.lisp) | `make test-sbcl-unit-fixup-locs` |
| `src/compiler/arm64/insts.lisp` | [Instruction fixups](../compiler/sbcl/arm64-fixup.lisp) | `make test-sbcl-unit-arm64-fields` |

The [array examples](../tests/cl-image/packed-arrays.cl) cover shared storage
across minor and full collections, 64-bit unsigned values, complex NaN
payloads and adjustment. These cases were checked in an existing image
that included the array bridge. That image predates the new FOPs and ARM64
fixups. Their file and native integration remain unverified.

## Compiler and runtime boundaries

The [program compiler](../compiler/sbcl/program.lisp) uses the existing
range inference pass and an [additional specialization pass](../compiler/sbcl/unbox.lisp)
for pure, closed calls. The latter checks integer intervals, byte-field
bounds and possible accumulator values. If the proof fails, the generated
program retains checked calls with dynamic values. A literal alphabet
permits compile-time Unicode projection. A uniform list used only through
length, known element indices and reversal can be eliminated. This does not
apply to arbitrary mutable lists. When integer elements and a fresh
unaliased spine can be proved, the compiler can use Lispect's native
integer lists. The ARM64 scalar optimizer can emit signed remainders
with a nonzero constant divisor and an exact Euclidean recurrence
directly. It tries a second register allocation order when hoisted
constants consume too many registers.

## In-process compiler

The converter takes `compile` and `compile-file-pathname` from
`src/compiler/main.lisp`. It checks the shape of the `binding*` expansion,
removes timing collection and adapts SBCL's arena and generic-function
hooks. The image loads these two entry points with the dynamic library.
The implementation of `compile-in-lexenv` is a Lispect backend. It is
[separate from the closed-program compiler](../compiler/sbcl/compiler.lisp).

The [source converter](../compiler/sbcl/convert.lisp) reads the destructuring
signatures of the 25 Common Lisp special operators from SBCL's
`ir1-translators.lisp`, `ir2tran.lisp` and `ltv.lisp`. It emits operand
checks for the Lispect backend. The converter also reads the early
constants and the cardinal and ordinal tables from `target-format.lisp`.
The backend implements the translations in Lispect. The full SBCL
optimization pipeline and machine backends remain unported.

The [native component layer](../compiler/sbcl/native.lisp) compiles source,
`eval`, macro expansions and lambda bodies in the image. It partitions
deep expressions and wide calls into regions before emitting ARM64 code.
Each component has a traced constant pool. Machine code with the same
instruction shape can share a mapping. A full explicit GC drops cache
references, leaving live closures responsible for retaining their code.
Some direct self calls in argument position save a native return component
and previously evaluated arguments on the heap. Other recursive calls
remain subject to the native depth limit.

The old expression interpreter and its heap-frame evaluator are no longer
part of this image. Dynamic calls use runtime dispatch. Some operations
such as general `loop` clauses, generalized places and handler clauses
still inspect syntax at run time. Their compound operands are compiled
on demand. This is a JIT path with runtime helpers. It does not promise
an entirely ahead-of-time executable. Unsupported forms can signal
conditions. Some language definitions still only register metadata.

`lispect:code-info` preserves the old architecture and explicit interpreter
site count. It cannot tell how much work a runtime helper performs.
Use `--trace` to see native component and dynamic operand compilation
counts for the image, including initialization.

```sh
target/arm64/lispect-cl "--eval=(let ((f (compile nil '(lambda (n) (+ n 2))))) (list (lispect:code-info f) (funcall f 40)))"
```

The expected result is `((:ARM64 0) 42)`. The [code allocator](../runtime/sbcl/code.lisp)
writes each component into a private mapping, flushes the instruction
cache and switches to read and execute permissions. A full collection
unmaps unreachable code. No executable mapping is needed to store the
constant pool. The file compiler queues executable top-level forms
and separates `eval-when` compilation, loading and execution situations.
Package and macro definitions may also run during compilation. Ordinary
function definitions become visible when the component loads. This
format does not persist across processes.

The image adapts the class precedence graph and initialization keyword
checks from SBCL's `src/pcl/cpl.lisp` and `src/pcl/init.lisp`. It detects
inconsistent precedence, resolves inherited slot options, and checks
slot initargs. Method combination and user-defined initialization
protocols remain incomplete.

`RENAME-FILE` adapts the pathname defaulting and three-value contract in
SBCL's `src/code/filesys.lisp`. By default, it transfers stream-overlay or
compiled-cache objects and refuses host files, wild pathnames and open
streams. The cold-build helper can promote temporary files on disk when
the caller supplies a trusted `--build-root`.

## Heap and object layout

`lispect-sbcl --tags SRC` reads the 64-bit lowtag and widetag enumerations
in `src/compiler/generic/early-objdef.lisp` for ARM64 with Unicode enabled.
The [bootstrap driver](../compiler/sbcl/link-runtime.lisp) resolves VM
names against the [generated table](../compiler/sbcl/arm64.tags).
`make check-sbcl-port` regenerates and compares the table and the source
translation. A tag's presence in the table only records its value.

The [object accessors](../runtime/sbcl/objects.lisp) and
[layout rules](../runtime/sbcl/layout.lisp) implement two-word conses,
fixnums and character immediates in object fields, simple vectors, packed
bit vectors, packed numeric vectors, 32-bit character strings, signed 64-bit bignum digits, ratios,
complex pairs, value cells and part of the symbol layout. Variable bindings
use movable cells. A symbol's name is a traced string. Package metadata,
global values and function bindings still use image tables. Numeric helpers
can use decimal temporaries. Some arrays and other objects still use
Lispect nodes. NIL and host references have private encodings.

The [multi-precision division routine](../runtime/sbcl/division.lisp)
adapts SBCL's `%bignum-truncate` to the image's decimal interface.
It works on normalized base-1,000,000,000 limbs. The single-limb
case carries a remainder between successive divisions. The wider
case corrects a quotient estimate before and after subtraction.
The [differential fixture](../tests/sbcl-port.cl) checks signed
quotients and remainders against SBCL, including a 2,048-bit operand.

The [collector](../runtime/sbcl/gc.lisp) uses a copying nursery and one
old generation. The list transport follows SBCL's `trans_list` in
`src/runtime/gc-common.c`. Full collections alternate between following
references in the copied area and marking nonmoving Lispect objects.
Writes to old objects and host nodes record edges into the nursery.
A [private calling convention](../compiler/sbcl/arm-args.lisp) keeps
arguments in the root arena so the collector can update them. This
collector depends on Lispect's precise roots and its single-threaded
image. SBCL's complete page management, concurrent mutators, weak
references, finalizers, pinning and core relocation remain outside it.

`make test-cl-image` runs the [heap tests](../tests/cl-heap.lisp) with
ordinary allocation and collection on each allocation. It also runs the
[image tests](../tests/cl-image/native.cl) with a 64 KiB nursery. The
image exports `lispect:representation`, `lispect:heap-statistics` and
`lispect:gc` with the options `:minor` and `:full`.

## Bootstrap status

Run `make bootstrap-sbcl` from the repository root. This starts the
pinned upstream `make.sh` in a fresh local clone and records a build log
beside a snapshot of the host executable. Each invocation has its own
output directory. The host reads real forms over standard input, which
includes the host check, whitespace script and `loader.lisp`. The build
uses Lispect's own implementation identity. Configuration and the five
following stages are counted separately from the final startup checks.

| Stage | Upstream entry | Evidence needed |
|---|---|---|
| 1 | `make-config.sh` | Configuration, working host check, target features |
| 2 | `make-host-1.sh` | Unicode outputs, loaded cross-compiler and first Genesis headers |
| 3 | `make-target-1.sh` | Target runtime and generated symbol tables |
| 4 | `make-host-2.sh` | Target code, second Genesis and cold core |
| 5 | `make-target-2.sh` | Warm image and final core |
| 6 | `make-target-contrib.sh` | Required contrib build and tests |

The unmodified build reached stage 2. The first configuration probe
failed before host code ran because the command line lacked standard
input support. It now accepts `--stdin` or `-`. The UCD output path
previously lost a relative `:up` component and resolved to `/output/ucd/`.
The corrected trace preserves `tools-for-build/../output/ucd/`. That run
used process-local writes. Later stages need the generated files on disk.
Completing the stock shell sequence would still require a
separate source audit to establish that its runtime is Lispect code.

### Host-stage fault record

On Darwin ARM64, `make bootstrap-sbcl` at Lispect `c3e5732` passed
configuration and stopped in stage 2. The Unicode generation form in
`make-host-1.lisp` (line 78, byte 3412) exhausted its 100,000,000-step
budget in `SB-COLD::SLURP-PROPLIST`. The last trace entry opened
`DerivedNormalizationProps.txt` for output. The build passed
`FIXUP-DECOMPOSITIONS` and stopped before the cross-compiler or Genesis
ran. It produced no SBCL core.

Earlier runs exhausted the budget in `SB-COLD::HASH-MISC`, reached via
`ENCODE-UCD-LINE`. Structural hashing of cons keys fixed the 256-record
probe at the same 30,000-step limit and the host passed that point.
The next failure was `SB-COLD::FIXUP-DECOMPOSITIONS`. Native boxed
slot writes reduced dynamic operand compilations in the 512-record
probe from 544 to 31. The repaired probe finishes at 10,000 steps
and matches SBCL's record offsets and decomposition vector. Neither
probe replaces the full Unicode generation gate.

### Separate ARM64 diagnostics

The earlier stock target used unmodified SBCL sources and process-local writes.
The following historical checks changed the inputs or host options to isolate failures.
The current target verifies the pinned vendor checkout, applies the two source
translators only in its temporary clone, and passes that clone as the trusted
physical build root. Completion of all six stages remains unverified.

| Check | Result |
|---|---|
| Run `lispect:ucd-normalize-stream` on the full `DerivedNormalizationProps.txt` | All 1,396,896 output bytes matched the SBCL reference. |
| Enable both source ports, `--build-root` and `--step-limit=1000000000` | Compiling `tools-for-build/ucd.lisp` failed with `unsupported FASL object closure`. The first failing definition was `PARSE-CODEPOINTS`, which passes a lambda to `MAPCAR`. |
| Supply all 36 Unicode outputs generated by SBCL and enable the ported cold reader and persistent writes | The timestamp check in `OUTPUTS-UP-TO-DATE` failed because Lispect's `REDUCE` ignored `:KEY` and passed filenames to `MAX`. |
| Apply `FILE-WRITE-DATE` with `MAPCAR` before `REDUCE` in the timestamp check | Seven cross-compiler files compiled and loaded through `backq.lisp`. The FASL writer then rejected an `SB-IMPL::COMMA` structure while compiling `cross-byte.lisp`. |

Focused review covers the host input boundary (`code.boundary.v1`),
the upstream inventory (`code.modeling.v1`), restart and slot semantics
(`code.domain.v1`), isolated builds and streams (`code.effects.v1`),
and differential checks (`code.verification.v1`). The remaining
handoff is from Unicode generation to the cross-compiler in the
unmodified upstream host script.

The cross-compiler, Genesis, core loader, complete CLOS implementation,
C/assembly runtime, full IR1 and IR2 passes and SBCL machine backends
remain incomplete. There is no SBCL core or SBCL FASL compatibility. The
[stream layer](../compiler/sbcl/streams.lisp) uses a process-local overlay
for writes by default and imports read-only inputs from the host. An explicitly
selected existing trusted build directory (`--build-root=/absolute/path`) enables
physical character/unsigned-octet output, directory creation, rename and delete.
Output is published on successful close; abort does not publish. Paths escaping the root and symlink components are rejected. Internal parent components are permitted for SBCL's actual UCD output directory. The Unix adapter invokes Perl with literal
argv and hex input; it is intended for a private build tree, not an adversarial
concurrently modified filesystem. The default image behavior is unchanged.
The pinned `tools-for-build/ucd.lisp` output macros use precisely these
character/octets modes. Physical FILE-WRITE-DATE uses the platform's stat
format and reports missing/wild pathname errors; overlay-only dates remain
incomplete.

With the same explicit trusted root, COMPILE-FILE writes a private LPCF2
file containing a versioned LPCG1 object table, using the SBCL unsigned
32-bit variable integer and little-endian word codecs. Supported objects
include shared/circular conses and vectors, strings, characters, integers,
declared-package symbols, uninterned symbols, numbers, simple numeric
arrays and bit vectors. The graph retains the original Lisp numeric and
text record readers. New records wrap SBCL integer, ratio, complex, IEEE
float, specialized vector and character payloads in the private graph
envelope. They retain signed zero and NaN bits. Older readers do not
recognize the added records. ARM64 instruction words and the constant pool are stored
separately, not as process addresses or a printable source substitute.
Existing package objects resolve by their primary name without creating
new packages. Structures are supported only for an already-registered
type with an installed compiled MAKE-LOAD-FORM method whose sole executable
form is a direct MAKE-LOAD-FORM-SAVING-SLOTS call for all slots.
Shared references and cycles are preserved; load verifies ordered slot
layout and method before constructing the graph. Unknown types, arbitrary
methods and changed layouts are rejected. `tests/cl-image/fasl-structure.sh`
checks source-removed persistence and rejection cases. This is a bounded
host prerequisite, not general CLOS FASL support.
The object-table lookup avoids repeating kind classification for each
previous object while retaining exact identity and scalar equality.
Top-level MACROLET, SYMBOL-MACROLET and LOCALLY process their bodies
with the correct lexical scope and per-form compile/load phase, based
on SBCL PROCESS-TOPLEVEL-FORM. A compile-only marker must not leak into
the FASL; local macro bindings must not leak outside the lexical body.
Bounded fresh-process fixtures cover shared/cyclic graphs and DEFINE-RECORD
expansion followed by an inherited structure.
The object table is bounded (8192 objects, 4096 edges per object, 16 MiB
payload). Integrity is checked on the canonical hex encoding; the checksum
is corruption detection, not authentication. Loading physical LPCF2 files
requires the explicit trusted root. This is **not SBCL FASL compatibility**.

`make test-cl-image` compiles data and native ARM64 functions, removes the
sources, and loads the files in a fresh process. It also checks rejection
of corrupted files and loads without a trusted root.
`make test-sbcl-fasl-object-table` checks shared and circular object identity
across processes. The full SBCL host build remains incomplete.

See the [test and execution results](../bench/sbcl/README.md) for scope.
The source notices are in [COPYING](../compiler/sbcl/COPYING),
[LICENSE-cityhash](../compiler/sbcl/LICENSE-cityhash) and
[LICENSE-unicode](../compiler/sbcl/LICENSE-unicode).

### Explicit UCD source port

`make port-sbcl-ucd-source` writes a separate, SHA-verified copy of the
pinned UCD source into `target/sbcl-port/ucd-port/tools-for-build`.
The byte loop in `WITH-INPUT-UTF8-FILE` is translated to
`lispect:ucd-normalize-stream`, and `SPLIT-STRING` to the single-scan
`lispect:ucd-split-string` (including empty fields and UTF-8 separators). The five replacement counters, malformed
continuations, and the original #xc2 behavior are retained. The source port
also adapts misc-record interning, ordered range lookup, missing-codepoint filling, canonical
decomposition fixup, age fixup (ascending codepoint order), and packed page
output. The existing hash and vector operations retain ownership of storage.
Other SBCL source forms remain verbatim. The upstream checkout is not modified.
The original and adapted source must each be tested against the reference
UCD output manifest; this is not evidence of a completed SBCL host build.

### Cold-host structural prerequisites

The pinned `src/code/cross-early.lisp` target numeric type definitions now
exercise inherited slots, named/suppressed constructors, required-argument
BOA constructors, inherited predicates/accessors, read-only slot protection
and the actual `CL:MAKE-LOAD-FORM` method with an optional environment.
The [constructor planner](../compiler/sbcl/structure-ctor.lisp) handles
optional parameters, keyword aliases, supplied-p variables and auxiliary
bindings in isolated function tests. The tests use the original definitions with a separate package name for
comparison against stock SBCL. This is a subset of DEFSTRUCT and CLOS, not
a claim of full ANSI or cross-compiler support. The method call is tested;
serializing arbitrary instances through MAKE-LOAD-FORM is still open.
For large trusted source forms, `--step-limit=N` sets the per-form evaluation
limit from 1 to 1,000,000,000 steps. The default is 100,000,000.

`WITH-SIMPLE-RESTART` uses the native `RESTART-CASE` implementation.
It preserves normal multiple values and returns NIL and T when the restart
is invoked. The tests cover nested activation, `UNWIND-PROTECT` and
control errors for inactive names.

### Additional cold-host source ports (cloud diagnostic)

The pinned cold-list reader can be regenerated by
`make port-sbcl-cold-reader-source`. Its only upstream textual change is
the explicit left-parenthesis macro registration. It preserves the
consing-dot token's scope and uses the reader's structural nesting limit
rather than the evaluator's callback depth. The existing custom numeric
and feature callbacks remain in use.

Package-valued literals now use the private object-table package record,
following SBCL's DUMP-PACKAGE name/identity contract. Existing numeric
and text FOP assignments are unchanged. Unknown packages are rejected
and package references do not create undeclared packages. Canonical
private reader and macro special tokens are restored with validation.
Global symbol macros participate in read, expansion, assignment and
lexical shadowing; the corresponding definition and special-proclamation
conflict is checked.

The optional UCD source port also rewrites OUTPUT-UCD-DATA's page loop:
a page is uniform only when the two UCD slots are equal at every
codepoint. The direct output matches the reference high/low byte layout
in a three-page differential. No full current ARM64 bootstrap result is
asserted by these checks.
The `THE` generalized-place case follows the pinned SBCL
`src/code/defsetfs.lisp` expander: the type is syntax, not an evaluated place
operand, and the underlying place supplies the captured operands and store
operation. Lispect's native compiler already erases type assertions in
`THE`; this port does not introduce a new type-checking policy. The
cross-host `TRULY-THE` macro in `src/code/cross-misc.lisp` relies on this
behavior. Single and multiple-value places, macro expansion and
read-modify-write evaluation order are tested in `tests/cl-image/the-place.cl`.

The cross-host single and double floating-point structures from
`src/code/cross-early.lisp` use explicit interning constructors in their
`MAKE-LOAD-FORM` methods. The private FASL format appends an `xc-float`
record without renumbering existing opcodes. It preserves the signed bit
payload and reuses the installed constructor, rather than allocating a
new structure shell on load. Type/slot layout, bit width, constructor and
the actual method recipe are checked. This bounded port does not support
arbitrary constructor-shaped MAKE-LOAD-FORM forms, complex target numbers,
or SBCL's binary FASL ABI. Fresh-process tests assert exact values and
canonical EQ identity, including negative zero and a NaN bit payload.

The pinned `src/code/seq.lisp` REDUCE implementation applies its key to
each selected element exactly once, preserves the initial value and
accumulator, and reverses argument order for right reduction. The
unmodified `OUTPUTS-UP-TO-DATE` from `make-host-1.lisp` is exercised with
newer, older and absent output files, rather than rewriting the upstream
timestamp expression. The cross-float constructor symbols are owned by
SB-KERNEL (imported by SB-IMPL); the actual host's MAKE-LOAD-FORM recipe
was inspected after loading its first physical FASL.

The native host build explicitly supplies a bounded evaluation budget via
`SBCL_HOST_STEP_LIMIT` (default 1,000,000,000, configurable downwards).
This keeps the ordinary image default unchanged and does not remove the
budget. The actual upstream source build must still pass without cached
Unicode outputs; the cloud source diagnostic passed the reported
SLURP-PROPLIST point at 400,000,000 but is not native ARM64 validation.

The nested compiled unit graph stores instruction bytes, the operand pool
and lowering metadata; runtime-only fragment caches and compiler lexical
environments are excluded. On loading, the native image links the saved
instructions, and a runtime closure template binds actual lexical cells.
The source-absent FASL fixture includes the pinned UCD PARSE-CODEPOINTS,
independent captured values, FLET and recursive LABELS. The actual
translated UCD file can now be compiled to a physical LPC file in the
cloud diagnostic; the fresh full load still requires separate verification.

### ARM64 SBCL 2.6.11 bootstrap status (2026-12-26)

The tested Lispect host on macOS/ARM64 completed stages 1–3 of the
six-stage bootstrap, including all 208 host FASLs, three before-XC
files, Genesis C headers, and the native C runtime build. Stage 4
reloaded all 208 host FASLs and produced the first cross-compiler
artifact (1/307), `obj/from-xc/src/assembly/master.assem-obj` (4,742
bytes, SHA-256
`e886583a2ca21c2b92147bd5641618831ed551c766709227533aa52f337b6490`).
The previous fixed-point `FORMAT ~F` progress-report failure was
cleared; the actual run reached `src/code/show.lisp` (2/307) and
exited with `node index out of range`. This file did not complete.
The exact tested source snapshot passed the native `test-cl-image`
and generic `test` targets plus the fixed-format differential
fixture. No SBCL Lisp core has been produced. Stage 4 through stage 6
and the current full ANSI suite remain incomplete; this is a
checkpoint, not a completed SBCL port.

### Source changes after the ARM64 checkpoint

The structure port preserves the physical SBCL word indices on Darwin
ARM64. The first data word is 1. A complex double takes two consecutive
words. Lispect stores the raw words in a separate pointer-free numeric
vector referenced by the instance header. Logical fields retain their
original order for accessors and LPCF graphs. The signed layout bitmap
describes the SBCL view of the instance. Lispect GC follows the header
and boxed fields using its existing representation.

The focused units checked field offsets, signed bitmaps, the six raw
codecs, independent copies, inherited defaults and the shapes of the
iteration forms. The raw slot unit substitutes a vector of words for
the heap primitives. It also checks the constructor selection and
argument handling for #S and the flat printer. Numeric tests cover
open bounds, run masks and NaN. Reader tests cover length prefixes,
radices, feature expression evaluation and character aliases. The
character port supports U and U+ hexadecimal names and the base table.
Full Unicode name dictionaries remain outstanding.

The native image, GC, FASL reload, complete reader dispatch and macro
registration have not been exercised with these changes. The bootstrap
counts above describe the earlier checkpoint.
