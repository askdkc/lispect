# Emacs core on Apple silicon

This experiment compares two Cocoa applications built from the supplied
GNU Emacs 31.1.90 tree. The candidate rebuilds the preloaded Font Lock
library with a lazy marker alongside the C and Objective-C changes.
See [wrapped text and input latency](bidi.md), the [redisplay comparison](redraw.md), [PHP follow-up](php-tail.md)
and [daily workloads](daily.md). The [ELN experiment](../native/README.md)
measures a separate change and its speedups cannot simply be added to these.

## Scope of translation

[lispect-core](../../../compiler/emacs-core.lisp) is written in Lispect.
It parses a scalar subset of C and Objective-C and emits typed Lispect.
The Emacs integration also has specific transformations for this version
of the source, guarded by [source fingerprints](source.sha256). The remaining configured core units go through the
[native block compiler](../../../compiler/native-ir.lisp).
The [importer](../../../tools/native-unit.py) consumes optimized Clang IR
for each object selected by the configured Emacs source makefile.
It translates complete functions into typed blocks. Each edge passes
values to its destination's parameters. Lispect checks those tuples,
reconstructs joins and emits a complete LLVM module. Linkage forms retain
the ABI declarations, original globals, attributes and metadata. Every
instruction must agree with the input, allowing label formatting and
permutations of equivalent incoming phi edges. Unsupported operations
fail the build. The [standalone test](../../../tests/emacs-unit.py)
recompiles a loop after deleting its input IR.

For this Darwin build the link map contains 83 such objects. The compiler
processed 5,746 function definitions, including private compiler helpers.
The [audit](units.py) found exact object and symbol name matches for 5,026.
Inlining, symbol changes and elimination can prevent an exact match.
The five directly generated Lispect objects and the bundled gnulib archive
are outside this count. The native block language preserves foreign
pointer operations and calls. It does not establish their memory safety.
For this comparison build, Clang handles preprocessing and layout as well as final
LLVM code generation. See the [rebuild instructions](../../../docs/emacs-macos.ja.md).

The [allocator and GC scanner](../../../emacs/alloc.lisp),
[region cache](../../../emacs/region-cache.lisp),
[allocation registry](../../../emacs/registry.lisp) and
[mark stack](../../../emacs/mark-stack.lisp) implement 34 Emacs entry
points directly in Lispect. The build installs 26 ARM64 definitions
from `generated/emacs.o` as `src/lispect-port.o`. The eight mark-stack
entry points are compiled into `alloc.o` with the object visitor. The
candidate excludes `region-cache.o` from the link. The original C cache is still built for the reference application.
The [Darwin translator](../../../compiler/emacs-posix.lisp) emits eight
additional entry points in `generated/posix.lisp`. It parses the POSIX
loader calls and terminal parameters, supplies the checked output fields
for `dladdr`, and uses the Darwin ABI for the variadic `tparm` call.
The build links `lispect-posix.o` in place of `dynlib.o` and `terminfo.o`.
The [ABI check](posix-check.c) compares SDK constants and layout, exercises
the system loader and checks terminal argument order and error exits.
The OS loader, ncurses and the validity of incoming host pointers remain
external dependencies.

The candidate removes the corresponding allocator and scanner bodies from
its copy of `alloc.c`. Thin host accessors supply Emacs-specific macros,
SIMD scanning, error exits and the per-object visitor. The initial
source tree is unchanged.

The candidate removes upstream `sort.o` from the link. Its `tim_sort`
entry point comes from `lispect-sort.o`, compiled from the
[Lispect stable sort](../../../emacs/timsort.lisp) and its
[Darwin bindings](../../../emacs/sort-abi.lisp). The
[sort frontend](../../../compiler/emacs-sort.lisp) checks the closed
interface before emitting LLVM. The only values that can be written into
the input sequence and key array are Lisp objects. An index cannot serve
as an object or a sort frame.

For at least 256 elements and no key function, the sort checks for a
sequence of immediate integers when the order is the default or the
resolved predicate is the built-in `<` or `>`. It checks the subr tag
and function pointer, so replacing the symbol's definition with Lisp
code still selects the callback path. Ordered inputs can
stay in place or use a single reversal. The other integer cases use
stable seven-bit radix passes, with offsets from the smallest value.
The largest possible difference fits in 62 bits. The first non-fixnum
ends the scan before any writes and selects the general algorithm.

The general implementation detects natural runs, extends short runs by stable
binary insertion, and uses the power of adjacent runs to schedule merges.
Each merge copies the shorter run and gallops through long winning
streaks. It sorts indices, then applies the resulting permutation after
all callbacks have returned. A nonlocal exit during a key or comparison
call therefore leaves the original sequence intact unless the callback
itself mutates that sequence. The order and scratch buffers take
`n + floor(n/2)` words, even on sorted inputs. A custom key adds `n`
words. A small unkeyed sort fits in a 256-word stack buffer. The heap
path registers one unwind entry before calling Lisp. Emacs traces only
the prefix containing keys and frees the entire allocation on unwind.

[Word reversal, minimum run length and merge power](../../../emacs/sort.lisp)
use the native ARM64 backend. The checked reversal fold reads and writes
eight-byte words. For this exact fold the backend checks the span once,
reverses pairs of 32-byte blocks with NEON, then swaps any remaining word
pairs. Changing the guard or loop body disables the optimization.
The host still provides list and vector conversion, symbol constants,
the dynamic binding depth, Lisp calls and unwind machinery in this ABI.

The [DEFUN frontend](../../../compiler/emacs-defun.lisp) parses 252
selected subrs in sixteen translation units. It retains the declarations,
registration records and help text, and replaces their C bodies with
prototypes. The compiler writes the translated functions to
`generated/primitives.lisp`, combines them with the
[typed Lisp item operations](../../../emacs/primitives.lisp), checks the
closed set of operations and emits a separate LLVM module. The link
uses `lispect-primitives.o`. The [link check](primitives-link.py) verifies
that the host objects import those definitions and the app exports them.

Buffer, marker, editing, process, window, frame and bit-vector operations share a schema for 141 public entries. Each row
pins the arguments, receiver check, field and access width. The adapter
checks the source expression and emits layout assertions. The native
leaves check the window tag and traced and untraced lengths. Stores are
limited to five fields, with a separate compile-time check for the
receiver and value at each setter. Run the frontend harness with
`--windows` instead of `--ir` to execute the translated entries against
the in-memory object model. Frame reads distinguish a valid frame object
from a live frame with a terminal. Only a boolean liveness result leaves
the terminal check. The geometry and flag layout is pinned to NS on
Darwin ARM64. Frame ancestors and first windows use constant-stack walks
with cycle detection.

The `symbol-name` and `string-equal` translations honor the position
symbol setting. Equality requires matching character and byte counts,
then compares the full payload with `memcmp`, ignoring text properties.
The symbol layout check pins the name slot at offset 8. The host must
supply live Lisp objects, including offsets relative to `lispsym`.

The translated `string_cmp` supplies both `string-lessp` and value ordering.
It skips matching 16-byte chunks within the shorter payload. For two
multibyte strings it decodes the differing characters to preserve Emacs
raw-byte ordering. Mixed representations advance independently.

The seven-argument `compare-strings` advances separate byte cursors while
counting characters. It promotes high bytes to Emacs raw-byte characters
and uses Lispect's character casing path on mismatches when requested.
The same promotion rule serves `unibyte-char-to-multibyte`. Its inverse
`multibyte-char-to-unibyte` also accepts Latin-1 values unchanged.

The four casing entries share character, unibyte and multibyte conversion.
A unibyte loop writes only to a fresh copy. The multibyte loop measures
the output, allocates a string of that size, then repeats the traversal
to fill it. It validates short Unicode expansions, handles final sigma,
and checks the final character and byte counts. The compiler restricts
allocation and writes to the corresponding loop transitions. The host
still supplies word classification, string allocation and region operations.

All 13 subrs in `chartab.c` now translate. The Unicode property path
rechecks the registry after failed loads, bounds decoder indices and
validates numeric vector growth before publication. The host retains
symbol registration, registry access and the file loader.

The cons allocator validates the arena registration, alignment, used
range and mark bits before exposing cells. Fresh runs stop at the block
boundary or a quit checkpoint. Explicit release and GC reclamation use
the same free list, but only explicit release refunds the GC budget.
The host supplies the aligned arena and ASan access hooks. The list
constructors include the fixed arities and the Darwin variadic entry.

The packed boolean constructors and eight operations use 64-bit words.
The last word is masked on writes. In-place operations read both inputs
before storing and preserve the unchanged-destination return convention.
Population and run counts use LLVM bit-count intrinsics.

The vector adapter translates `make-vector`, `vector`, `make-record`,
`record`, `make_vector` and `allocate_pseudovector`. It checks the two
12-bit lengths independently, clears the requested prefix, and writes
the tagged header last. The variadic entries keep the caller's array
inside the native call. They check the count and destination capacity
before copying the elements. Lispect supplies `allocate_vector` and
`allocate_nil_vector`. Empty requests reuse the permanent vector. Requests
up to 254 slots use the block allocator. Larger requests reserve one
additional word through `lisp_malloc` for the large vector list. The GC
budget counts the payload and header, excluding the extra link.

Small allocations use 4,096-byte blocks with 4,088 bytes of registered
vector storage. Lispect selects exact or splittable bins, registers new
blocks, and publishes free spans for both allocation and sweeping. The
native operations check the owner, region, header, bucket, and adjacent
links before reuse. The host supplies the GC roots and ASan access hooks.
The source-only tests include an independent occupancy map for each block.

The buffer adapter validates the active thread and buffer headers. Text
reads must match the embedded storage of the ordinary or base buffer.
Point and narrowing positions remain local to each indirect buffer.
Marker lookup compares the weak pointer with rooted buffer objects
without dereferencing it. The marker constructor requests five zeroed,
untraced words from the pseudovector allocator. Lispect checks position
bounds, links the new marker, and validates the predecessor before
unlinking. Character-to-byte conversion still uses the buffer index
in the host. The adapter targets the NS build without text conversion.

The process adapter covers 21 entries in addition to `processp`. It checks
the process tag, traced and untraced lengths, and the allowed field offsets.
Writes are restricted to the plist and two flag bits. The registry scan
preserves process order and rejects cycles. The host resolves process
designators, refreshes raw status and looks up buffers.

The character table adapter checks the slot count before calling
`make_vector`, verifies the returned header and initializes the parent
and purpose before publishing the char-table tag. The 12-bit header has
room for 68 fixed slots and at most 4,027 extra slots. Larger requests
signal a range error before allocation. Parent changes check for cycles
in the existing chain as well as a new back edge before storing anything.

The case table adapter keeps the host's symbol registration and GC roots.
Lispect initializes the 128 ASCII entries, validates the three extra slots,
and builds missing inverse, canonical and equivalence tables. The current
buffer and standard table sets are published separately after linking
the canonical table to its cycle map.

The Lispect `map_char_table` implementation skips uniform blocks, clips
inherited ranges to the current child block and coalesces adjacent equal
values. It leaves parent links intact. A native visitor receives raw
values. The Lisp visitor receives decoded Unicode values through
`Ffuncall`. The callback address stays in the native entry for the
duration of that call. The iterator saves the next position before the
callback can change the reusable range pair. Charset-specific traversal considers only explicit non-nil
leaf entries. It returns inclusive character pairs, even for singletons.
The visitor retains a checked registry index across callbacks and resolves
the current record again for each encoded lookup. Charset method dispatch,
symbol lookup and code point encoding still use host routines.

The two substring subrs accept up to three arguments. They share the Lispect
implementation of `validate_subarray` with other host callers. They normalize
negative endpoints in character units, preserve the original arguments
for range errors, and validate byte offsets before allocation. The
string window operation also supplies the payload for `copy-sequence`.
Of these two subrs, only `substring` accepts ordinary vectors and copies
text properties. The internal `substring_both` entry used by search.c
checks supplied byte positions against character boundaries before
allocating the result. The copy uses the computed offsets.

The `copy-sequence` dispatcher covers lists, vectors, records, strings,
bool vectors and character tables. The ABI leaves validate counts before
accessing the payload. Vector and record copies use the translated constructors.
The Lispect copy of a character table checks each subtable's depth and
starting character, duplicates the tree and rebuilds the ASCII cache.
The parent and extra slot values retain their original identity.
The string leaf reloads storage addresses after allocation and attaches
a separate property tree to the result. `copy-alist` also copies
the entry pairs while sharing their keys and values. `delq` rewires
only retained predecessors and returns the first surviving cell.
Run `sbcl --no-sysinit --no-userinit --script tests/emacs-list-source.cl`
to exercise the algorithms against an in-memory tagged-cell model.

For a source-only check of the full primitive module, run from the repository root
with the pinned source directory. Enable pipeline failure reporting so a failed
adapter cannot pass as an empty LLVM module.

```sh
set -o pipefail
sbcl --no-sysinit --no-userinit --script tests/emacs-frontend.cl "$EMACS_SOURCE/src" --ir |
  opt -passes=verify -disable-output -
```

The SBCL harness evaluates the Lispect frontend and native block checker
against the current sources. It checks registration names, typed bindings
and ABI signatures. Omit `--ir` and the pipe to run without LLVM.
This does not execute the emitted code or test the native host linker.

The `take` and `ntake` rules distinguish copying a prefix from truncating
the existing list. The copy retains element identity and allocates each
new cell through the Lispect `Fcons` entry point. The destructive traversal
only writes the final cdr after checking the path to that cell.

The `nthcdr` and `nth` implementations handle negative and arbitrary-width
indices, dotted tails and cycles. The last lap uses the index modulo the
period, calling GMP only for bignums. `elt` dispatches to list or array
access. `aref` checks the index, distinguishes records and closures from
ordinary vectors, and decodes one to five bytes per Emacs character.
The native leaves check bounds before reading payloads. The Lispect
`char_table_ref` checks the depth, range and capacity at each level and
follows parent tables with cycle detection. Simple and run-length Unicode
property blocks expand into a fresh 128-entry leaf before publication.
The generated header routes ASCII reads and writes through the same
Lispect entries. Range writes replace aligned blocks of 65,536, 4,096 or
128 characters and split only partial blocks. A cached ASCII leaf can be
updated directly after checking its depth and lower bound. Both string index conversions use
typed Lispect. The one-entry cache retains the original GC root and two
integer offsets. Each direction scans from the closer known boundary,
preferring the higher boundary on a tie. No string payload pointer is cached.

The compiler also translates the internal `list_length` entry point.
It checks the helper bodies in `fns.c` and preserves the signed 32-bit
limit used by `length_internal` on Darwin. The three comparisons stop
at the requested bound, skipping cycle detection below 65,535.
`length` counts characters in strings and bits in bool vectors.
`string-bytes` uses the byte count, falling back to the character count
for unibyte strings. The host signals sequence, fixnum and string errors.

Six list subrs share a typed traversal. The frontend matches the
iteration, comparison and return expressions in `fns.c`. It rejects
changes to those patterns. Lispect lowers tail calls to parallel
parameter updates and a loop. The traversal preserves the checkpoint
schedule of the host's cycle detector, including the reported cycle
cell. `safe-length` never polls for quit. `proper-list-p` polls every
65,536 elements. `memq`, `assq` and `rassq` use the normal iterator's
poll schedule and pass the original list to the dotted-tail error.

Run `Emacs -Q --batch -l bench/emacs/core/list-walk.el` to time these
subrs. Each row reports the median milliseconds for 21 samples, each
with 20 traversals of 100,000 cells. The three searches use a missing
key. The [differential test](primitives.el) separately checks dotted
tails, cycles, positions and identity of successful results.

The [layout operations](../../../emacs/defun-abi.lisp) check tags
before field accesses. Pseudovector codes are extracted from the pinned
`lisp.h`. Static assertions in the generated `data.c` check the expected
ABI. The host remains responsible for object validity, the current
`symbols-with-pos-enabled` flag and signaling type errors. The translation
is limited to the listed routines and their supported statement forms.

The translator also generates scalar definitions from source and
Lispect helpers for the optimized paths. It emits a Darwin ARM64 object
through the [bootstrap compiler](../../../bootstrap/native.lisp) and the
system assembler. The Cocoa key lookup and fullscreen predicate call
that object. For small kernels in hot loops, it emits inline expressions
from the same typed Lispect definitions for Clang to optimize with their
callers. For the heap the compiler emits a control graph over typed host
operations and joins it to the visitor at the LLVM level.

| Input | Changes |
|---|---|
| lisp.h, keyboard.c | Translate the ASCII predicate and control modifier calculation, including octal masks and character constants. |
| nsterm.m | Resolve key constants from the AppKit SDK. Replace the linear search with indexed ARM64 lookup pages. Reuse the characters string within a key event. Translate scroller, marked text and fullscreen decisions. Coalesce surface geometry reads and skip unnecessary FD scans on polling calls. |
| insdel.c | Compute the growth request, bounds, step, source and destination offsets in Lispect. Use one overlapping copy per step and keep multibyte characters intact on interruption. |
| character.c | Count high bytes and skip complete ASCII blocks with NEON. Keep Emacs decoding and overflow checks. |
| search.c, xdisp.c | Count newlines in 64-byte contiguous blocks. Leave the block containing the requested newline to Emacs. |
| xdisp.c | Extract the per-glyph hash expression, preserving unsigned 32-bit truncation after each update. |
| xdisp.c, bidi.c, dispnew.c | Check plain truncated lines, reuse resolved direction classes and assign equal suffix rows at matching positions. |
| frame.c | Read the Cocoa client parameter directly from the frame alist on mode-line updates. |
| font-lock.el | Create the position marker on the first anchored keyword. |
| macfont.m | Use stack storage for up to 64 glyphs and positions, with the original allocation path for larger draws. |
| syntax.c | Translate eleven comment, delimiter and prefix functions, including calls between predicates. |
| floatfns.c | Translate all four fixnum rounding routines with signed division, remainder and ties to even. The host checks for a zero divisor and handles floats and bignums. |
| image.c | Translate the RGB hash with a 32-bit result. |
| data.c | Translate equality, list inspection and mutation, symbol handling and the selected type predicates. |
| fns.c, buffer.c, window.c, character.c, process.c, lread.c, treesit.c | Translate identity and predicates for hash tables, overlays, windows, window configurations, characters, processes, obarrays and the three tree-sitter types. |
| sort.c, fns.c | Replace the sort translation unit, with a small header-dependent ABI helper in fns.c. |
| dynlib.c, terminfo.c | Replace the seven Darwin loader functions and tparam. Keep the operating system and terminal library calls at the ABI boundary. |
| region-cache.c | Replace all six public operations, including deferred invalidation and forward/backward boundary search. |
| alloc.c | Replace the seven x-allocator functions, four string/environment routines, `lisp_malloc`, `lisp_free`, the heap registry, table storage, mark stack, `mark_object`, `mark_objects` and `mark_memory` with native Lispect. Specialize the [heap programs](../../../compiler/emacs-heap.lisp) for allocation, marking, weak tables, sweeping and string compaction. Retain the 16-tag scan and GC debug history. |
| process.c | Translate the non-keyboard read predicate. Enumerate active descriptors when checking buffered TLS input, preserving descriptor order. No changes to the execution thread of filters or callbacks. |

## Use the translator

Run these commands from the Lispect root on macOS ARM64.

```sh
make emacs-core
printf '%s\n' 'long span(long a,long b){if(a>b)return a-b;return b-a;}' \
  '- (NSInteger)sum:(NSInteger)x with:(NSInteger)y {return x+y;}' > target/sample.m
target/arm64/lispect-core convert target/sample.m > target/sample.lisp
target/arm64/lispect-core build target/sample.m -o target/sample.o
nm -gU target/sample.o
```

The object exports `_rt_lp_span` and `_rt_lp_sum_with`. The ABI uses
64-bit integer arguments and results, at most eight parameters, and no
implicit receiver. Use 64-bit prototypes at the call site. Method
selectors are flattened and lowercased. In the dedicated fullscreen
translation, the adapter supplies the result of a guarded nested message
send. General Objective-C messaging, ownership and class construction
are outside the standalone scalar grammar.

Standalone input consists of simple function or method definitions.
Arithmetic and bit operations use Lispect i64 semantics. Use values where
C widths, promotions and overflow cannot change the result. Supported
constructs include integer literals, simple initialized locals, assignment,
comparisons, bit operations, conditional expressions, if/else and return.
A function can call earlier functions in its translation unit. Name lookup
uses the original C spelling and checks arity before lowering. The signed
division and remainder operations require a nonzero divisor and a
representable quotient. Use the audited RGB adapter for unsigned shifts.
This frontend is intended for reviewed kernels, not unrestricted input.
It does not implement a preprocessor, type layout, general loops, floating
point or the complete C scope and conversion rules. The specialized source
recipes for Emacs handle only their pinned shapes.

## Build and test

Use an unmodified, trusted Emacs source directory and a fresh work path.
The machine needs Apple Command Line Tools and the installed Homebrew build
dependencies (autoconf, texinfo, gcc, libgccjit, gnutls and tree-sitter).
The build copies its inputs, configures the copy, builds standard Emacs
and then relinks it with the generated units and objects. The build changes
the copied `src/Makefile.in` and reruns `config.status` so regenerating
the candidate makefile retains the Lispect objects. The two local
app bundles use ad hoc signatures. This does not install or publish either
app. Both depend on the Homebrew libraries used during configuration.

```sh
export EMACS_SOURCE="/path/to/emacs-emacs-31.1.90"
export CORE_WORK="$PWD/target/emacs-core-fresh"
make verify-emacs-gap verify-emacs-heap sanitize-emacs-core
make build-emacs-core
make check-emacs-apps
make check-emacs-font-startup
make benchmark-emacs-scans benchmark-emacs-heap
make benchmark-emacs-core
```

The font startup check opens and closes one graphical frame per app.
It loads Org Agenda and compares displayability, font families and glyph
codes before and after clearing the face cache. For character-only queries
such as `char-displayable-p`, the Lispect build looks up the font directly
so it can skip creating a display face during startup. Buffer positions
still use the face at the specified position.

The benchmark opens and automatically closes four separate Emacs windows.
The two applications use the same configure prefix. Artifacts for another
native ABI, including the separate ELN experiment, should stay out of
these sessions. To run just the translation and differential checks use
`make test-emacs-core` with the same variables. [The checker](check.lisp)
generates an Objective-C comparison harness from the original inputs.
It checks 131,072 Cocoa codes, 65,536 control inputs, bitmap cases,
4,096 synthetic glyph rows and every descriptor limit through FD_SETSIZE.
[Scalar tests](scalar-check.c) compare the original C functions with both
the inline output and the linked ARM64 implementations. They exercise
every combination of two eight-bit syntax flag sets, 65,536 RGB inputs,
signed fractions and fixnum boundaries. [Sort tests](sort-check.c)
compare merge decisions against the upstream routines and check every
slice length from zero through 1,025 with guard words on both sides.
The [full sort harness](timsort-check.c) runs 14,400 cases against an
independent ordering oracle, checking identity, key counts, workspace
release and boundary sentinels. Another 372 cases cover all 62 fixnum
bits, both directions and monotone inputs. The sanitizer build instruments the
generated sort IR with AddressSanitizer. The linked ARM64 routines
remain outside this instrumentation. [Emacs tests](timsort.el) trigger
collections, recursive sorts and throws during key and comparison calls.

The [integer sort benchmark](sort-bench.el) uses 65,536-element vectors,
one warm-up and three measured in-place sorts for each input pattern.
It checks the result after timing. To compare the apps, use five paired
launches with alternating order.

```sh
for i in 1 2 3 4 5; do
  if [ $((i % 2)) = 1 ]; then apps="Standard Lispect"; else apps="Lispect Standard"; fi
  for app in $apps; do
    "$CORE_WORK/$app.app/Contents/MacOS/Emacs" -Q --batch -l bench/emacs/core/sort-bench.el |
      sed "s/^/$app /"
  done
done
```

Local medians in milliseconds for each launch, summarized across five
launches as median [minimum, maximum], on the same Apple silicon host.
Other workloads and custom comparators can have different costs.

| Input | Standard | Lispect |
| --- | ---: | ---: |
| Sorted | 0.202 [0.192, 0.324] | 0.069 [0.053, 0.075] |
| Permuted | 3.889 [3.703, 6.217] | 0.651 [0.500, 0.658] |
| Reverse | 0.207 [0.194, 0.213] | 0.083 [0.079, 0.117] |
| Repeating 19 values | 2.123 [1.923, 3.041] | 0.153 [0.151, 0.197] |

The [primitive test](primitives.el) dispatches through the subrs and
compares arities, documentation, predicate results, position-bearing
symbols, cons mutations and error data between the two applications.
The [ABI harness](primitives-check.c) also exercises both mark states
for all 64 pseudovector tags and the character range. The sanitizer
target instruments the generated primitive IR.

## Buffer and GC checks

The C adapter borrows the text storage only for the duration of the move.
It performs no allocation or callback before returning the reached position.
The old gap is part of the logical span when enlarging a buffer. Emacs
retains the storage, object representation, markers and character decoder. The
Lispect ownership checker does not track C pointers. The [gap laws](gap-laws.lisp)
use Z3 to check arithmetic under the pinned layout, including the two
directions of overlap. They assume valid storage matching the metadata.
The [sanitizer harness](spans.c) exercises generated C with interrupted
moves, unaligned blocks and all 16 GC lanes. Sanitizers do not instrument
the standalone assembly object or the entire Cocoa app.

Line scans consult the existing cache and limit each borrow to a contiguous
region. They omit cache entries for skipped blocks and for a scalar tail
that could start inside a character. A block with no matches falls back
to ordinary cache population when caching is enabled. Search checks for
pending signals between 16 KiB spans when quitting is allowed. Selective
display retains the original path. [Buffer tests](buffer.el) compare
positions, narrowing, shared text, raw bytes and string conversions.

## Heap implementation and safety boundary

[emacs-heap.lisp](../../../compiler/emacs-heap.lisp) contains ordinary
Lispect functions over typed callbacks. The compiler embeds the source,
checks the function bodies, and [specializes](../../../compiler/emacs-heap-bridge.lisp)
the calls at build time. Only direct nullary calls, sequences, branches
and loops are accepted. Each callback must match a named operation and
its result type. The generated code runs on the Emacs stack without
allocating Lispect closures or starting another collector. Search the
host fragments in `generated/alloc-host.c` for `Lispect: heap-`.
The production [flow compiler](../../../compiler/emacs-flow.lisp) assigns
successors for the remaining host control sites. It uses a temporary switch and
numbered edges so Clang can lower individual host operations with the
original headers and local variables. The [IR adapter](../../../tools/emacs-flow.py)
replaces these markers with direct control transfers. No dispatch functions are linked. The separate `generated/alloc.c`
is the C expansion used only for the small standalone test fixtures.

The [mark compiler](../../../compiler/emacs-llvm.lisp) emits LLVM IR from
the checked Lispect mark stack. [ABI primitives](../../../emacs/mark-abi.lisp)
expose the host operations and eight Emacs entry points. The build uses
Apple Clang 21 with named LLVM registers, disabled frontend optimization
and no lifetime markers before stitching. The subsequent optimization
runs the LLVM verifier after each pass. A changed IR spelling can require
an adapter update. The host still supplies the object-specific visitor,
SIMD scanner, resource callbacks and other C code in `alloc.c`.

* The allocator checks array products, growth limits, vector sizes and
  string extents. A zero-byte request gets a one-byte backing allocation.
  The profiler still sees the requested size. Small array growth respects
  the caller's explicit maximum even when the usual 128-byte seed is larger.
* Cons and float arenas have 16 aligned slots and a separate ownership mask.
  The availability list contains partially occupied arenas. Full arenas
  leave it and empty arenas are detached before releasing their storage.
  Fully dead blocks beyond the reserve are retired before building free lists.
* The collector drains the mark stack above each caller's watermark,
  traverses cons edges, propagates weak reachability to a fixed point,
  and orders finalizer marking and sweeping. It coalesces dead vectors,
  recycles strings, symbols and intervals, and moves small string data
  before updating owners and retiring unused storage.
* Lispect directs the red-black tree search, insertion, rotations, deletion
  and rebalancing. Regions use half-open address ranges. Searches leave
  the sentinel untouched. All `lisp_malloc` regions, including non-Lisp
  string and interval storage, enter the registry. They remain opaque to
  tracing when tagged non-Lisp. Release checks the base and allocator
  family before removing the record and freeing storage. A successor
  copied during deletion carries its allocator family with it.
* The conservative walk scans complete words in either direction on the
  pinned 64-bit LSB-tagged target. Lispect dispatches dump and heap
  candidates, checks initialized cell indices and steps through bounded
  vector extents. It also queues, marks and drains finalizers, unlinks
  dead markers and retires large string blocks.
* Vector traversal checks the header before reading the length, including
  the second word of a boolean vector. Lispect computes aligned end offsets
  within the block. Free-list reuse checks the registry family, free tag and
  span. Explicit cons recycling checks the exact live cell before publishing
  a free-list link.
* Lispect selects cleanup for 16 resource-bearing pseudovector kinds.
  Each branch checks the required layout size before accessing fields.
  The module function is opaque in alloc.c and relies on the pinned
  header plus eight-word payload layout. The native Lispect module
  calls the GMP, font driver, Tree-sitter, module finalizer and native
  compilation unit cleanup entry points through the Darwin ABI.
* Hash table and obarray allocations have a separate registry family.
  Before detaching a table, check its four distinct buffers, exact byte
  extents and available accounting balance. Look up each record again
  when freeing it because deleting a tree node can move a successor.
  Resizing a dumped table leaves borrowed dump storage untouched.
* Finalizer links distinguish list sentinels, dumped objects and registered
  vector blocks. Insertion and removal check reciprocal links. User pointer
  callbacks are detached before being called. Generated branches always
  have braces so nested conditions cannot capture an outer else.

### Native Emacs object

`lispect-core emacs-object -` emits a standalone ARM64 variant of all
34 symbols. Production uses `emacs-base -` with `mark-ir -` to allow the
mark-stack operations to be optimized with their callers. Both variants
need `core.o` and the Emacs host symbols at link time.
The same address checker runs before lowering both objects. The
`managed` owner type requires deregistration before the allocation is
returned to the system. A cache owns its boundary array. A borrow of
that array prevents another access to the cache header that could resize
or release the array.

The registry stores a black sentinel, the root, two conservative address
bounds and table storage usage in a private zero-initialized ARM64 data
section. Compile-time assertions in the adapted Emacs source pin each
record field to its ABI offset. A record reference expires on deletion
because the successor's payload can move. A table buffer cannot be
released through the ordinary managed allocation interface.

The mark stack holds tagged words and borrowed ranges. Its entry type is
valid only until the stack changes. The compiler rejects use of a popped
entry and holding a reference across growth or a visitor call. The C
visitor still interprets object layouts and the C SIMD helper still
coalesces runs of immediate values. The [stack test](registry-check.c)
forces multiple growth steps, preserves 20,000 entries across nested
visitors and checks both input order and underflow rejection.

### Automatic and forced collection

`make check-emacs-eln-gc` compiles [five functions](eln-gc.el) with
`eln-strict`. The [driver](eln-gc-check.el) verifies the loaded compilation
unit, warms the function, collects once before measurement, and reads
`gcs-done` immediately before and after the call. It also reports the cons
counter delta, including measurement overhead, and the batch GC settings.
All five launches per case on the clean build agreed. The empty control,
million-iteration fixnum loop, local pair loop and length-only list loop
each recorded 15 conses and zero GCs. The probe rejects linear consing
on these paths and checks that the returned list still allocates.
Building and returning a million-element list recorded 1,000,017 conses
and two automatic Emacs collections. The batch thresholds were 800,000
bytes and a heap fraction of 1.0. These counts depend on the heap and
GC policy. The native address checker covers the Lispect heap module.
An ELN can still call Emacs primitives that allocate traced Lisp objects.

For comparison, the compiler at `6473157` and the new compiler both
targeted the same Emacs app (ABI `979b3093`). Five alternating fresh
launches per compiler and case gave identical counts within each case.
Each call used one million iterations.

| Case | Prior conses | Prior automatic GCs | New conses | New automatic GCs |
| --- | ---: | ---: | ---: | ---: |
| Local pair | 1,000,025 | 10 | 15 | 0 |
| Length only | 1,000,017 | 2 | 15 | 0 |
| Returned list | 1,000,017 | 2 | 1,000,017 | 2 |

The following timings explicitly request full collections. They do not
measure how often an ELN causes collection. [Clean build samples](llvm-speed.tsv)
compare against stock Emacs from the same build and the earlier local
20-entry port. Five paired launches per comparison used alternating order
and nine timed iterations per process. Results matched. Against stock,
median GC for a live list of one million integers went from 6.703 to
4.401 ms. Idle GC went from 3.531 to 3.622 ms and string GC from 3.908
to 4.432 ms. Against the earlier port, idle GC went from 3.050 to 3.904 ms.
The two comparisons ran separately and have different sample distributions.

Before LLVM integration, the [heap samples](registry-speed.tsv) compared the local 20-entry-point
port to the 34-entry-point port, both on Darwin ARM64 with Emacs
31.1.90. Five interleaved launches per side each report the median of
nine measured iterations after two warmups. All observable results
matched. Idle forced GC increased from 3.011 ms (2.978–3.041) to 5.315 ms
(5.286–5.324). GC with a live list of one million integers increased from
3.765 to 6.089 ms. These results cover the combined registry and stack
changes. They do not isolate the cost of individual functions.

The region cache stores transitions between known and unknown intervals.
Lookup is logarithmic. Growth doubles the capacity. Editing can move
or rebase a linear suffix of transitions, unlike the original gap-based
representation. [The differential test](region-check.c) compiles a
renamed copy of the pinned C implementation into the test executable.
It compares both answers and next positions for both directions after
100,000 operations, including batched invalidations and empty edits.
The test also exercises calls with a null output pointer.

### Native memory boundary

[emacs-memory.lisp](../../../compiler/emacs-memory.lisp) is embedded in
the core tool. The scalar runtime compiler emits 17 private ARM64 routines
in `core.o`. The import table is local to the embedded module. These
routines call the Darwin allocator, initialize and release aligned arenas,
check word access, move overlapping string data, update finalizer links,
and transfer foreign handles to their destructors. Pair cleanup checks
both offsets and rejects aliased handles before clearing either field.
Both fields are cleared before the first callback. The arena owner word
must agree with the independent registry record before dereference.

The [native checker](../../../compiler/emacs-memory-check.lisp) runs
before header and ARM64 generation. It uses Lispect's move tokens, loan
origins, branch joins and loop checks. It handles this module's restricted
native language. It does not infer pointer types in arbitrary C or numeric
Lispect programs.

* `owned` permits transfer with `move!`. A moved binding cannot be read,
  borrowed or freed again. `arena` has its own release protocol. A failed
  resize leaves the original allocation with the C caller. Within the
  native function the old token is consumed on either path.
* `(borrow cap)` and `(borrow-mut cap)` tie the view to its capacity
  parameter. A word or byte range inherits the source view's permissions.
  A helper cannot substitute a different capacity. A size-less owner can
  be released, but a memory access needs a known capacity.
* `with-borrow` and `with-borrow-mut` end at lexical scope exit. An owner
  cannot move during a loan. Views cannot escape by return or storage.
  The private move and zero helpers now return success flags, keeping
  their destination addresses inside the call.
* `take-handle!` reads and clears a foreign handle under an exclusive
  borrow. Calling the destructor consumes the handle. A callback invalidates
  previously borrowed views because it may re-enter the host. The compiler
  checks link and callback capabilities separately from numeric data.

Run the checker directly on a complete memory module or run the positive
and negative [regressions](memory-check.py) as part of the tools suite.

```sh
make test-emacs-tools
target/arm64/lispect-core check-memory compiler/emacs-memory.lisp
```

After checking, the Darwin ABI still passes integer addresses. The caller
must supply live allocations, accurate capacities, legal aliases and valid
function pointers. The checker cannot detect a stale pointer reintroduced
through that boundary, or guarantee that every allocation is eventually
released. The scalar range predicates, fixed arena layout, foreign field
contracts and their lowering are trusted. The standalone ARM64 code is
outside the C sanitizers' instrumentation.
C still supplies layouts, stack capture, tag checks,
dump metadata, object-specific visitors, thread cleanup, buffer teardown
and error handling. Darwin and the external libraries still implement
their own allocation and destruction primitives. The ordinary `xmalloc`
family is outside the managed registry. The native stack walker relies on the caller supplying a
readable range and scans only whole words. Its ARM64 loads can cross
stack redzones during conservative tracing.
The signed size checks assume valid Emacs metadata and the pinned ABI.
A slot mask cannot distinguish a stale reference after the same address
has been issued again. The control program passes ordinary type checking.
Its callback-driven loops have no general termination proof. The Lispect
ownership checker does not verify the C operations.

### Reproduction and tests

`make verify-emacs-heap` runs `check --safe` on the selected scalar
functions and [heap laws](heap-laws.lisp). 29 obligations cover mask
transitions, unrelated slots, span bounds, zero-size backing, 16-byte
array arithmetic, complete bitmap words, bounded list batches, region
ordering, release permissions, stack word bounds, initialized cells,
weak-table probes, aligned cursor movement, bucket sizes, exact storage
release, native address overflow, word alignment and request sizes. The [allocator harness](heap-check.c) tests native entry points and generated C
with a test registry, all 65,536 masks and invalid slot indices. It compares
the inline and ARM64 size calculations against a 128-bit reference and
tests failed growth, double release and retirement of interleaved arenas.
The [registry harness](registry-check.c) links the native registry,
mark stack and stack walk. It checks ordering, parent links, black heights,
red children, family tags and counts after each of 16,384 mutations.
It also tests intersecting ranges, wrong-family frees, interior addresses,
partial stack words, both stack orientations, stale vector ranges, table
accounting, duplicate finalizer insertion and broken backlinks.
`make sanitize-emacs-core` instruments the C harnesses with ASan and
UBSan. The ARM64 instructions themselves are outside that coverage.
The harness also checks rejected moves, a mismatched arena owner, failed
reallocation, overlapping copies and repeated callback teardown.

For a separate test with real Tree-sitter resources on macOS ARM64,
use the same library as the Emacs build. The example uses Homebrew’s
Tree-sitter package. No grammar is required.

```sh
TREE_SITTER_PREFIX="$(brew --prefix tree-sitter)"
clang -std=gnu23 -arch arm64 -O1 -g -fsanitize=address,undefined \
  -fno-sanitize-recover=all -I"$CORE_WORK/generated" -I"$TREE_SITTER_PREFIX/include" \
  bench/emacs/core/foreign-check.c "$CORE_WORK/generated/core.o" \
  -L"$TREE_SITTER_PREFIX/lib" -ltree-sitter -o "$CORE_WORK/foreign-check"
"$CORE_WORK/foreign-check"
```

`make test-emacs-tools` runs [callback order checks](heap-control.lisp)
without an Emacs tree. `make check-emacs-apps` uses the real registry and
runs [heap stress](heap.el), [graph stress](stress.el), buffer comparisons
and 67 selected ERT cases plus the 62 data tests per build. The heap stress includes weak chains created
in a separate thread, finalizers, cycles, float and cons reuse, fragmented
vectors, text properties and string owner updates.

The retirement workload also grows and copies tables, clears obarrays,
drops markers, overlays, locks and bignums, and checks 384 finalizer calls.
To exercise the two native callback paths after building Emacs with
modules, use the generated header from the same build.

```sh
clang -std=gnu23 -O2 -bundle -I"$CORE_WORK/src/src" \
  bench/emacs/core/retire-module.c -o "$CORE_WORK/probe.so"
for app in Standard Lispect; do
  "$CORE_WORK/$app.app/Contents/MacOS/Emacs" -Q --batch \
    -l bench/emacs/core/retire-module.el "$CORE_WORK/probe.so" || exit 1
done
```

For a separate instrumented run, use a disposable tree after
`make build-emacs-core`. Recompile the adapted units and run the executable
inside the build tree so its dump resolves the matching native libraries.
Keep this tree separate from release and timing builds.

```sh
touch "$CORE_WORK/src/src/lispect-core.h"
make -C "$CORE_WORK/src/src" -W alloc.c -W pdumper.c \
  CFLAGS="-O1 -g -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer" \
  LD_SWITCH_SYSTEM="$CORE_WORK/generated/core.o" emacs.pdmp
for suite in heap stress buffer ert; do
  "$CORE_WORK/src/src/emacs" -Q --batch -l "bench/emacs/core/$suite.el" || exit 1
done
```

This instruments the merged mark-stack IR, the twelve adapted translation units and the portable dumper. The remaining
Emacs objects and standalone ARM64 code are outside sanitizer coverage.

### Weak keys inside one table

When a normal sweep marks new objects in an `eq` weak-key table with
at least 64 entries, Lispect follows newly marked values that are also
keys. Each lookup uses the existing hash buckets. The loop checks the
index before reading each collision slot, limits probes to the entry
count and stops at an already live value. It allocates no extra index.
Other tests, including user-defined hash functions, bypass this shortcut.
Emacs still performs an unchanged full pass before removing entries.
The bounds apply to the added walk. The original sweep still trusts
Emacs table metadata.

Run `make benchmark-emacs-links CORE_WORK=... CORE_REFERENCE=Registry`
with `Registry.app` and `Lispect.app` in that directory. Registry is
the local registry and stack port before adding `heap-follow-links`.
The second reference is the installed build at 697469f.
[Samples](links-speed.tsv) use five fresh launches per side in alternating
pair order, Emacs 31.1.90 on macOS ARM64. The [links test](weak-links.el)
times one complete GC per size, excluding construction and the subsequent
check of every key, successor and final sentinel. All comparisons completed
with matching outputs. Times below are medians in milliseconds.

| Entries | Registry | With shortcut | Ratio |
|---:|---:|---:|---:|
| 16 | 3.288 | 3.253 | 1.01× |
| 1,024 | 5.021 | 3.247 | 1.55× |
| 4,096 | 39.390 | 3.304 | 11.92× |
| 16,384 | 622.192 | 3.570 | 174.28× |
| 32,768 | 2641.895 | 4.072 | 648.80× |

At 32,768 entries the observed ranges were 2586.078–2717.368 and
4.025–4.163 ms. Against 697469f the medians were 2673.265 and 4.073 ms.
These ratios depend on the long dependency chain. The separate nested
table test was nearly unchanged at 3.807 versus 3.828 ms. Ordinary
million-element list GC took 3.928 versus 3.894 ms. The `make-list`
median rose from 0.243 to 0.258 ms with overlapping sample ranges.
The links suite peak RSS medians were 50.16 and 50.17 MiB.

### Heap optimization after the initial port

The following timings predate the registry and conservative walker port.

The [weak-table loop](../../../compiler/emacs-heap.lisp) uses the fact
that marking a newly reachable table prepends it to Emacs's weak-table
list. It processes each new prefix down to the previous head. A changed
pass still forces a full rescan. Only an unchanged full pass permits
removal. This keeps back edges live and avoids repeated scans of the
whole growing list on nested weak tables. Dependencies between tables
already discovered can still require multiple full passes.

For `make-list`, fresh cons cells are initialized up to the next block
boundary or quit checkpoint. Reused slots still take the normal path.
Marking can handle a whole word of 64 integer conses when every link
is checked in order and the mark word is empty. Partial words, broken
chains, previously marked cells and dumped objects take the scalar path.
The debug ring keeps its original order. ThinLTO lets Clang inline
portable-dump mark operations across `alloc.c` and `pdumper.c`.

**Reproduction.** Keep the initial port in `Base.app` alongside the
updated `Lispect.app` in the work directory. Both use the same configured
Emacs 31.1.90 source tree and preload. Run the following pair twice for
ten launches per variant. The default reference is standard Emacs.

```sh
make benchmark-emacs-weak CORE_REFERENCE=Base
make benchmark-emacs-heap CORE_REFERENCE=Base
```

[Full samples](heap-speed.tsv) are in ms, except for peak RSS in MiB.
Each run alternates which process goes first over five pairs. Each
[chain trial](weak-chain.el) builds weak-key tables on a separate thread,
then measures one forced collection per size. The live key in every
table is `t`. Its value leads to the next table. Setup and validation
are outside the timer. Every table count and the terminal value are
checked. The [ordinary heap suite](heap-bench.el) uses the median of
nine samples after two warm-ups per process. The table gives medians
over ten launches.

| Workload | Initial port | Optimized | Speedup |
|---|---:|---:|---:|
| GC, 16 nested weak tables | 4.468 | 3.804 | 1.17× |
| GC, 1,024 nested weak tables | 8.652 | 3.733 | 2.32× |
| GC, 4,096 nested weak tables | 55.795 | 3.788 | 14.73× |
| GC, 16,384 nested weak tables | 762.844 | 4.186 | 182.24× |
| GC, 32,768 nested weak tables | 2985.807 | 4.541 | 657.52× |
| Construct one million identical entries with `make-list` | 1.043 | 0.301 | 3.47× |
| GC after dropping that list | 5.491 | 3.701 | 1.48× |
| GC with one million live integers in a list | 6.622 | 4.640 | 1.43× |
| GC with two million live integers in a vector | 4.361 | 3.819 | 1.14× |
| Allocate 250,000 integers with `number-sequence` | 2.297 | 2.299 | 1.00× |

The largest chain is a deliberately adversarial scaling test. Its GC
times ranged from 2799.350 to 3108.529 ms before and 4.413 to 5.079 ms
after. The result applies only to this graph shape. Peak RSS for the
ordinary suite was 86.63 and 86.62 MiB, within measurement variation.
These trials do not measure interactive latency.

### Initial heap comparison against 342b870

[Recorded results](heap-results.tsv) use the same Emacs 31.1.90 tree,
flags and preload with the prior Lispect core in `Previous.app`.
Run `make benchmark-emacs-heap CORE_REFERENCE=Previous` with that build.
The [runner](heap-bench.py) alternates launch order over five pairs.
Two runs gave ten processes per build. Each process discarded two warmups
and retained nine samples per [workload](heap-bench.el). Entries are
medians of the ten process medians in ms. Peak RSS is the median of
per-process high-water marks over the full suite, measured in MiB.

| Workload | Previous | Candidate |
|---|---:|---:|
| Allocate list of 250,000 integers | 2.292 | 2.277 |
| Forced GC, idle | 4.285 | 4.089 |
| Forced GC, list of one million integers | 8.052 | 6.248 |
| Forced GC, two million integer vector | 4.439 | 4.266 |
| Forced GC, mixed vector | 5.876 | 5.707 |
| Forced GC, 100,000 strings | 4.750 | 4.603 |
| Peak RSS (MiB) | 83.08 | 83.10 |

The million-element list improved by 22.4%. The allocation and peak RSS
ranges overlapped. These are forced collections on specific live graphs.
They do not predict the worst pause in an interactive session.

## Earlier comparison against 48de80e

[Measurements](scan-results.tsv) use Emacs 31.1.90 with the same build
tree, compiler options and preload. Each variant ran five times, alternating
which ran first. Each launch discarded two warmups and recorded nine
samples. The table reports medians of the five launch medians in ms.
Use `make benchmark-emacs-scans CORE_REFERENCE=Previous` with the prior
build in `$CORE_WORK/Previous.app`. The default reference is Standard.
The [batch driver](scans.el) times the operations after creating the buffer.
[GUI measurements](gui.el) include synchronous redisplay and exclude
physical key delivery and display scanout. The p95 and p99 rows are
medians of five per-launch percentiles, each based on 900 operations.

| Workload | Previous | Candidate |
|---|---:|---:|
| Ten line-number queries on 100,000 lines | 4.673 | 0.569 |
| Move 99,999 lines and back, cache enabled | 12.545 | 0.097 |
| Same movement with cache disabled | 1.015 | 0.660 |
| Eight edit round trips after the cached scan | 2.293 | 1.209 |
| Eight edit round trips after clearing the cache | 1.212 | 1.212 |
| Parse two million ASCII bytes as multibyte | 0.785 | 0.131 |
| Forced GC, two million slots, one cons every 13 slots | 6.642 | 5.508 |
| Forced GC, two million fixnums | 4.119 | 4.171 |
| Single edit with redisplay, median | 0.444 | 0.440 |
| Single edit with redisplay, p99 | 0.877 | 0.894 |

The cached movement varied from 0.089 to 0.664 ms in the final run.
Earlier sets of five launches gave candidate medians of 0.765 and 0.112 ms.
Cache population and invalidation matter for these large jumps. The isolated
gap move, ordinary regex search and GUI input showed no clear speedup.
The mixed GC gain does not generalize to all heaps. The original experiments
below compare a different baseline.

## Earlier results against standard Emacs

Apple M6, macOS 27.2.1, Apple Clang 21, -O2, native-comp enabled.
Both processes used `-Q`. Each mode ran in standard, candidate, candidate,
standard order. Each launch discarded two warm-ups and kept nine samples
per task. [The reducer](results.lisp) checks matching results and reports
the pooled median of 18 samples per variant. [Raw samples](samples/) and
[summary in nanoseconds](results.tsv) are included. Times below are ms.

| Workload | Standard | Lispect core | Time change |
|---|---:|---:|---:|
| Forced GC, idle | 3.555 | 3.588 | +0.9% |
| Forced GC, 1 million integer list | 6.728 | 6.667 | −0.9% |
| Forced GC, 2 million integer vector | 6.676 | 3.755 | −43.8% |
| Forced GC, 200,000 mixed vector | 4.310 | 4.231 | −1.8% |
| Read 20,000 queued events | 2.528 | 2.447 | −3.2% |
| Insert 20,000 characters via keyboard macro | 596.193 | 583.132 | −2.2% |
| 1,024 local pipe request/response pairs | 10.040 | 9.379 | −6.6% |
| 100 edits with forced redisplay | 40.560 | 41.184 | +1.5% |
| 100 five-line scrolls | 38.297 | 38.545 | +0.6% |
| 30 full frame redraws | 25.376 | 24.955 | −1.7% |
| Remove indentation on 5,000 lines | 3.043 | 3.040 | −0.1% |
| Count 5,000 regex matches | 0.604 | 0.589 | −2.5% |
| Replace 5,000 occurrences | 1.434 | 1.448 | +0.9% |
| Count words on 5,000 lines | 2.421 | 2.440 | +0.8% |

[GUI trials](gui.el) used a 709 × 508 Cocoa frame and multilingual text.
The single-step medians were 0.388 and 0.378 ms in standard Emacs, 0.384
and 0.387 ms in the candidate. Each launch collected 900 individual
steps. Those intervals include cursor movement, a programmatic character
insertion, an undo boundary and a synchronous redisplay request. They
exclude external keyboard delivery, OS event queues and display scanout.
The input benchmarks use queued Emacs events and macros. They do not
time physical key delivery through the new Cocoa lookup routine.

[Runtime trials](runtime.el) force GC explicitly and keep the tested
objects reachable. The loopback trial includes process creation,
filtering, and waiting for one KiB at a time from a local cat process.
Adaptive read buffering is disabled there. This is not network throughput.
The large gain on a homogeneous vector did not extend to ordinary
collections. Small GUI differences varied by launch. There is no evidence
of a general improvement in perceived typing latency.

[GC stress](stress.el) checks mixed roots, cycles, short runs and boundary
sizes. [Selected upstream ERT tests](ert.el) passed 38/38 on each build.
These checks do not establish that every rendering configuration, input
method, or GC workload is correct.
