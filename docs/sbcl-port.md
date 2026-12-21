# SBCL components in lispect-cl

This is a partial source port from SBCL 2.6.11, revision
[deb779f4](https://github.com/sbcl/sbcl/tree/deb779f4c2a8997a4d7aae4882e95cb90a718215).
The [generated Lispect](../compiler/sbcl/generated.lisp) ships with the
source tree. Building or running the image requires no installed SBCL.
The reference comparisons do require SBCL.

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

The program converter supports a smaller language than the live evaluator.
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
The Lisp source for 15 additional functions and three macros is embedded
for evaluation at initialization, including tree substitutions, `tree-equal`,
`complement` and `constantly`. These use the dynamic evaluator.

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

The backend builds an intermediate representation for constants, variable
references, assignment, sequences, branches, local bindings, named blocks,
returns and selected calls. It retains constants and environments as
traced data and emits ARM64 code with Lispect's linker. Dynamic operations
call the image through a dispatcher. Other forms can call the evaluator.
`lispect:code-info` returns the architecture and count of explicit
interpreter calls in a component. A zero count still allows dispatch to
other functions, which may themselves be interpreted.

```sh
target/arm64/lispect-cl "--eval=(let ((f (compile nil '(lambda (n) (+ n 2))))) (list (lispect:code-info f) (funcall f 40)))"
```

The expected result is `((:ARM64 0) 42)`. The [code allocator](../runtime/sbcl/code.lisp)
writes each component into a private mapping, flushes the instruction
cache and switches to read and execute permissions. A full collection
unmaps unreachable code. No executable mapping is needed to store the
constant pool. The file compiler converts direct, symbol-named top-level
`defun` forms into components. Their bindings become visible on `load`.
Other top-level forms remain in the in-memory load sequence. This format
does not persist across processes.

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
bit vectors, 32-bit character strings, signed 64-bit bignum digits, ratios,
complex pairs, value cells and part of the symbol layout. Variable bindings
use movable cells. A symbol's name is a traced string. Package metadata,
global values and function bindings still use image tables. Numeric helpers
can use decimal temporaries. Some arrays and other objects still use
Lispect nodes. NIL and host references have private encodings.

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

The [host support](../compiler/sbcl/host.lisp) loads the initial cold
build scripts, packages and readtables. To reproduce a host trial, set
`tree` to a separate checkout of the pinned source and configure it on
Apple silicon. Run from the Lispect repository root.

```sh
image="$PWD/target/arm64/lispect-cl"
(cd "$tree" && sh make-config.sh && "$image" --trace make-host-1.lisp)
```

In a configured checkout the first host stage compiled and loaded
`tools-for-build/ucd.lisp` into the in-memory file store. It passed
`fixup-compositions` after the addition of `maphash`. The last file
opened in the trace was `Jamo.txt`. The image then reported
`unsupported evaluation step limit` while building the Unicode data.
This trial predates the last pathname and set-membership changes.
The host stage did not produce a cross-compiler or core.

The cross-compiler, Genesis, core loader, complete CLOS implementation,
C/assembly runtime, full IR1 and IR2 passes and SBCL machine backends
remain incomplete. There is no SBCL core or FASL compatibility. The
[stream layer](../compiler/sbcl/streams.lisp) uses a process-local overlay
for writes and imports read-only inputs from the host.

See the [test and execution results](../bench/sbcl/README.md) for scope.
The source notices are in [COPYING](../compiler/sbcl/COPYING),
[LICENSE-cityhash](../compiler/sbcl/LICENSE-cityhash) and
[LICENSE-unicode](../compiler/sbcl/LICENSE-unicode).
