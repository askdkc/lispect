# Emacs runtime comparison on Apple silicon

The primary comparison is an already running Cocoa Emacs. The [compiler](../../../compiler/emacs-native.lisp) generates native Emacs compilation units. Measurements use Apple M6, macOS 27.2.1, the locally built Emacs 31.1.90 with GCC/libgccjit 16.2.0, and Apple Clang 21. The installation and user startup files were left unchanged.

## Editing in a Cocoa window

[The extraction tool](../editor.lisp) copies nine original definitions from simple.el, subr.el and replace.el. The strict artifact must supply all nine, including interactive command metadata. [The benchmark](../editor-driver.el) runs in a new Emacs -Q process. It compares the preloaded native functions with the Lispect functions in the same window. It verifies the source unit of each function, alternates bindings each round, restores the original definitions on exit, and checks the return value, buffer contents, boundaries and point after each run. Trials use a new copy of the same Japanese and English text in Fundamental mode with undo enabled. Preparation and a forced GC precede timing. Two warm-ups are followed by nine paired samples.

| Operation | Preloaded (ms) | Lispect (ms) |
|---|---:|---:|
| Visit beginning, indentation and end of 5,000 lines | 30.198 | 30.401 |
| Remove leading space on 5,000 lines | 2.958 | 2.972 |
| Count regex matches on 5,000 lines | 0.589 | 0.451 |
| Replace 5,000 occurrences | 1.397 | 1.411 |
| Count words on 5,000 lines | 2.427 | 1.295 |
| Count regex matches on 100,000 lines | 11.681 | 8.986 |
| Count words on 100,000 lines | 47.928 | 25.871 |
| 100 cursor movements, inserts and redisplays | 40.988 | 40.755 |

Search time fell by 23% and word counting by 46% on 100,000 lines. These specific counting loops can use counted Emacs primitives to reduce repeated calls. Navigation, editing, replacement and redisplay changed by about 1% or less. [Cocoa samples](gui.tsv) and [batch samples](batch.tsv) are in milliseconds.

During the last test, each step calls two interactive motion commands, inserts one character, adds an undo boundary and calls `redisplay` with force enabled. [The 900 measured steps per engine](latency.tsv) took 0.385 ms at the median in both cases. At the 95th percentile they took 0.659 and 0.657 ms respectively. This measures synchronous work up to return from redisplay. Hardware input, OS event queuing, display scanout and time spent in user packages are outside this interval.

## Same eight functions as the module experiment

The same [runner](../compare.lisp) uses identical inputs, repetition counts, one warm-up and nine batches per implementation. It checks both native function objects against the actual loaded file and also checks answers against uncompiled source. The timer is a native loop using `apply`. The figures include that loop and garbage collection during timing. Each column gives median nanoseconds per call.

| Function | Emacs native-comp | Lispect ELN | Standard time / Lispect time |
|---|---:|---:|---:|
| calendar-french-leap-year-p | 24.120 | 16.932 | 1.42 |
| calendar-french-trim-feast | 173.360 | 52.907 | 3.28 |
| calendar-mayan-long-count-from-absolute | 97.580 | 87.330 | 1.12 |
| nxml-namespace-name | 74.350 | 68.720 | 1.08 |
| seq--count-successive | 169.417 | 108.533 | 1.56 |
| rot13-string | 4237.500 | 4210.600 | 1.01 |
| comp-tests-pure-fibn-entry-f | 245.067 | 69.267 | 3.54 |
| range-length | 40.970 | 25.890 | 1.58 |

The rot13-string measurements overlap substantially. The earlier [module comparison](../README.md) used a different ABI. [Per-call samples](times.tsv) include the results checked in each run. [Build samples](build.tsv) are secondary measurements of fresh-process wall time in milliseconds.

## Reproduce

Use a trusted source tree matching the local Emacs build. The ABI-specific output is experimental. Run the interactive benchmark in its own process because the driver exits after measurement.

```sh
export EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
make test-emacs-native test-emacs-editor
emacs -Q --no-splash --no-desktop -l "$PWD/bench/emacs/editor-driver.el"
make benchmark-emacs-native
make emacs-tree EMACS_FORMAT=eln EMACS_OUT=target/emacs/eln-current
```

The editor driver writes to `target/emacs/editor/`. See the [backend notes](../../../docs/emacs-native.md) for compatibility limits.

## Scope of native coverage

The [verification table](verified.tsv) records 85 of 85 direct definitions
in the eight selected libraries loaded from the expected Lispect ELN,
including all timed functions. The five upstream ERT suites passed 64
tests. This check verifies function provenance after a GC. It does not
imply that every callee or initializer was compiled by Lispect.

The bulk build scanned 2,329 paths, skipping the bytecode fixture
`test/src/lread-resources/lazydoc.el`. All 2,328 text inputs produced
an artifact using -O0. The [per-file inventory](coverage.tsv) describes
pre-load candidates, including units containing only load-time code.
Of 47,889 top-level defuns, 43,750 (91.4%) received native candidates,
and 4,139 retained their host definitions. A further 57,157 other
top-level forms used host evaluation. The Emacs lisp/ directory itself
accounted for 42,179 of 45,960 defuns. Some runtime guards can decline
native registration. No mass loading of initialization scripts, test
fixtures or platform-specific libraries was attempted.

The older dynamic-module pass counted 44,051 candidates. The new pass
declines some constructs at compile time, including macro uses it cannot
expand and generalized assignment places it cannot lower. Those could
previously be rejected during registration. The file inventory is a
coverage measurement, not proof of full source compatibility.

## Direct ARM64 application comparison

The [raw measurements](direct-arm64.json) compare three local Emacs 31.1.90 builds on the same Apple silicon Mac.
Each process used `-Q --batch` with a temporary home and checked both results on a 25,000-line buffer.
The [runner](compare-arm64.py) rotated the three applications over nine rounds after a warmup.
Each sample is the elapsed time per operation over four repetitions. The medians exclude process startup.

| Build | Executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Earlier LLVM build | 3,970,400 | 1.615 | 14.266 |
| Direct ARM64 before local optimizations | 12,914,736 | 16.008 | 269.660 |
| Direct ARM64 after local optimizations | 11,092,432 | 13.063 | 207.943 |

All 177 translated object files in the unoptimized direct build matched the output of the object emitter from `dbb265b`.
The optimized direct build reduced the two median times by 18.4% and 22.9% against that build.
It still took 8.1 and 14.6 times as long as the earlier LLVM application.
The LLVM comparison includes changes in the Emacs port and Lisp compilation pipeline as well as code generation.
These measurements cover the two batch operations only.

### Seven ARM64 instruction-selection changes

Each row is cumulative. [measure-ssa.py](measure-ssa.py) runs each saved
Lispect object emitter with an empty tool search path, supplying the same
177 port units, array bindings and closure patch. Darwin `size -m` reports
the bytes in each object's `(__TEXT, __text)` section. The sum includes
helper executables and archive members that may never reach the editor.
It excludes the five additional port objects, data, relocations and signatures.

| Pass | Change | Code bytes | Bytes removed |
| ---: | --- | ---: | ---: |
| 0 | Previous direct emitter | 9,298,040 | |
| 1 | MOVN for negative constants and zero-extended W values | 9,233,824 | 64,216 |
| 2 | Compare against a 12-bit immediate | 9,177,172 | 56,652 |
| 3 | Constant shifts with UBFM and SBFM | 9,141,928 | 35,244 |
| 4 | Logical immediates for contiguous masks | 9,061,240 | 80,688 |
| 5 | Keep adjacent single-use scalars in registers | 8,449,716 | 611,524 |
| 6 | Pass integer comparison flags directly to branches | 8,313,888 | 135,828 |
| 7 | Invert short conditions over empty true-edge tuples | 8,127,248 | 186,640 |

The register optimization counts mentions throughout the function, including
edge arguments. It requires a single use as the next operation's first
operand in the same block and checks the emitted PC and operand identity.
It preserves user memory writes and the frame and lifetime checks. The
short branch requires an exact two-word span. The arithmetic and branch
suite ran 1,105 checks on each emitter, including the baseline.

To measure one or more saved emitters from the project root, run
`python3 -B bench/emacs/native/measure-ssa.py path/to/before path/to/after`.

The [signed application comparison](seven-arm64.json) used the same
25,000-line workload above, with a warmup and 12 alternating rounds.
Only the two endpoint builds were timed. The editor's linked `__text`
shrank from 8,900,656 to 7,768,892 bytes.

| Direct ARM64 build | Executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Previous, measured again | 11,092,432 | 13.126 | 210.375 |
| After seven changes | 9,959,696 | 11.645 | 183.807 |

Run `python3 -B bench/emacs/native/compare-arm64.py target/Lispect-ARM64.app target/Lispect-Seven.app --rounds 12` to repeat.

### Function-wide allocation, leaf inlining and seven follow-up measurements

The Darwin editor emitter assigns frequently referenced integer and pointer
definitions to x20 through x28 for their whole lifetime. It treats their
live ranges as the entire function. This conservative policy keeps a unique
owner per physical register across branches, loops and calls. The allocator
leaves other values in their checked frame slots. Exceptional control flow,
setjmp and dynamic stack counts disable this allocation. Additional saved
pairs appear in the prologue, every return and the compact unwind encoding.

Inlining uses a module index of lowered bodies. Eligible local leaves have
one block, at most three scalar operations and eight SSA slots including
arguments. Each slot gets its own register in x0 through x7. Functions with
calls, added runtime guards, writes or additional control flow remain calls.
The original definition stays available for address-taking callers.

The same 177-unit measurement as above gave these cumulative results.
The two features landed in stages with the first operand-selection change
between them. The five separate port objects are outside this table.

| Emission change | Aggregate code bytes |
| --- | ---: |
| Previous direct build | 8,127,248 |
| Function-wide callee-saved registers | 8,211,940 |
| 1. Read allocated operands directly | 8,134,480 |
| Small local function inlining | 8,134,480 |
| 2. Fall through to adjacent blocks | 7,960,016 |
| 3. Select scalar values with CSEL | 7,898,288 |
| 4. Remove redundant width masks and use W arithmetic | 7,816,512 |
| 5. Fold scaled indexing and zero stores | 7,753,388 |
| 6. Address fixed slots directly, forward returns and charge for restores | 7,706,308 |

Inlining had its main effect in the separate primitives object. Its static
BL count fell from 2,845 to 2,589 with inlining enabled. Change 7 specialized
the ASCII path through the character table. A depth-three leaf spanning
an ASCII index must have base zero, so one packed comparison checks both
base and depth. The leaf length, bounds and nested-table rejection remain
checked. This change increased the primitives code by 256 bytes. The final
primitives object contains 196,348 code bytes versus 221,852 at baseline.
The [native execution tests](../../../tests/emacs-ssa-values.py) check a
nine-register caller across a block edge and a second nine-register
callee, and inspect the Mach-O code for the expected saves and calls.

[Application samples](register-arm64.json) from a single rotated run with
12 rounds after warmup. The older LLVM reference includes different port
and Lisp compilation changes. The two direct applications isolate the new
changes as a group. Per-pass byte counts above do not imply per-pass speedups.

| Application | Signed executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Earlier LLVM reference | 3,970,400 | 1.985 | 17.124 |
| Previous direct build | 9,959,696 | 13.496 | 217.781 |
| New direct build | 9,549,280 | 12.171 | 165.528 |

The linked editor has 476,531 LDR and 388,080 STR instructions, down from
532,634 and 407,524 respectively. The LLVM reference has 70,244 and
23,260. These are static mnemonic counts from `otool -tv`. They include
non-stack accesses and exclude other loads and stores such as LDP/STP.
The direct build still emits 211,963 MOV instructions, up from 178,462.

```sh
python3 -B bench/emacs/native/compare-arm64.py target/Lispect-Emacs.app target/Lispect-Seven.app target/Lispect-Reg.app --rounds 12
```

### Live intervals and SSA optimizations

The [editor emitter](../../../compiler/emacs-ssa-arm64.lisp) runs promotion,
value numbering and dead-code elimination after the common checks and before
final interval assignment. A separate interval check rejects overlapping
register owners. Hot whole-function values retain dedicated registers.
Local values can reuse up to four of the remaining callee-saved registers
after their inclusive last-use position. This leaves cross-block and
exceptional values on the conservative path.

Promotion accepts entry-block i8, i16, i32 and i64 slots with only direct
matching nonvolatile reads and writes. Each read needs a known reaching
store in the same block or a single writer block at entry. Escapes, joins
with multiple writer blocks, setjmp and exception paths preclude promotion.
Local value numbering includes the type, opcode, predicate, flags and
operands. The reverse sweep removes unused pure integer definitions.
Calls, external loads, guard checks and user-visible stores stay in place.

Each emitter generated the same 177 port objects. The first two snapshots
were rebuilt with the metadata-operand fix before this comparison. The
separate primitives and other port objects are outside these totals.

| Cumulative change | Aggregate __text bytes | Removed bytes |
| --- | ---: | ---: |
| Previous direct build | 7,706,308 | |
| Live intervals, mem2reg, CSE and DCE | 7,686,656 | 19,652 |
| 1. Load into the result register | 7,450,652 | 236,004 |
| 2. Select register operands for arithmetic | 7,373,404 | 77,248 |
| 3. Compare W/X operands directly | 7,317,008 | 56,396 |
| 4. Forward single-use call results | 7,273,832 | 43,176 |
| 5. Fold literal displacements into scalar accesses | 7,122,908 | 150,924 |
| 6. Fall through after edge copies | 7,025,744 | 97,164 |
| 7. Encode direct conditional branches | 6,895,396 | 130,348 |

The [tests](../../../tests/emacs-ssa-values.py) executed 1,110 checks at
each stage, including both sides of a conditional store. The final emitter
also passed instruction checks for reuse across 12 disjoint intervals,
elimination of a local stack address, and a single surviving multiply
after eliminating a duplicate and a dead chain. The conditional branch
checker decodes the signed displacement and verifies the condition or
source register and target. Out-of-range short branches fail compilation.

[Signed application samples](ssa-arm64.json) from 12 alternating rounds
using the same 25,000-line input. Only the endpoints were timed. The
earlier LLVM application also differs in port and Lisp compiler versions.

| Application | Signed executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Earlier LLVM reference | 3,970,400 | 1.769 | 15.671 |
| Previous direct build | 9,549,280 | 10.849 | 141.625 |
| New direct build | 8,761,200 | 10.045 | 127.425 |

The linked editor's machine code shrank from 7,355,352 to 6,569,960 bytes.
It still contains 441,964 LDR and 362,183 STR instructions, compared with
70,244 and 23,260 in the reference. These are static counts of the exact
mnemonics. They do not measure dynamic memory traffic.

```sh
python3 -B bench/emacs/native/compare-arm64.py target/Lispect-Emacs.app target/Lispect-Reg.app target/Lispect-SSA.app --rounds 12
```

### Dominance, loop motion and safety checks

The editor emitter now computes immediate dominators in reverse postorder,
then builds dominance frontiers. For nonescaping scalar entry allocations,
backward live-in propagation prunes the iterated frontier. Renaming follows
the dominator tree, adds typed block parameters at joins and passes the
reaching value on each incoming edge, including backedges. It commits
only after checking initialization on every required path. Unsupported
accesses, unreachable blocks, exceptional control flow and setjmp keep
the original memory operations. Scalar tuples of up to eight elements
can use callee-saved registers across blocks. Cyclic edges snapshot
sources before changing their destinations.

Loop motion accepts unflagged, nontrapping scalar integer arithmetic and
bitwise operations whose inputs dominate a unique unconditional preheader.
It leaves shifts, loads, calls and checks in place. Proof reuse requires
identical typed operands for a compiler-inserted span, tag or indirect
callee check. Facts pass to single-predecessor children in the dominator
tree. Calls, stores, stack allocations and volatile reads invalidate them.
Relative symbol validation remains on the original failure path.

| Cumulative change | 177 units, code bytes | Bytes saved since prior row |
| --- | ---: | ---: |
| Previous SSA build | 6,895,396 | |
| Dominance, promotion, register assignment, loop motion and guard proofs | 6,911,496 | −16,100 |
| 1. Avoid unnecessary snapshots of parallel edge sources | 6,867,168 | 44,328 |
| 2. Distinguish edge destinations from SSA operands, skip unused incoming homes | 6,508,080 | 359,088 |
| 3. Ignore removed stores in liveness and limit register bonuses for single uses | 6,508,384 | −304 |
| 4. Fuse zero comparisons into CBZ and CBNZ | 6,443,844 | 64,540 |
| 5. Use UMULH, MUL and conditional compares for span checks | 6,423,800 | 20,044 |
| 6. Forward eligible first call arguments | 6,398,720 | 25,080 |
| 7. Forward through removed statements and width-preserving conversions | 6,388,024 | 10,696 |

Pass 3 reduced MOVs in the five-object sample from 15,002 to 13,506 but
increased loads and stores and added 304 bytes across the 177 units.
Only the final applications were timed. All eight stages ran 1,114 execution
checks. Stages 5–7 also ran the emitted bounds predicate against 160
arbitrary-precision reference results, including zero lengths, null bases,
unsigned wraparound and products above 64 bits.

[Signed application samples](dominance-arm64.json) cover 12 rotated rounds
after warmup on 25,000 lines. Application sizes below measure the signed
editor executable only. The LLVM reference also differs in the Emacs port
and Lisp compilation pipeline. The two direct builds isolate the combined
effect of the changes above.

| Application | Signed executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Earlier LLVM reference | 3,970,400 | 1.752 | 15.115 |
| Previous SSA build | 8,761,200 | 9.778 | 124.448 |
| Dominance build | 8,268,640 | 8.847 | 100.314 |

The linked editor's code section shrank from 6,569,960 to 6,075,420 bytes.
The previous and new direct applications emitted 804,147 and 715,937
LDR/STR instructions in total, respectively. These static counts exclude
other memory operations and do not measure runtime instruction frequency.

```sh
python3 -B bench/emacs/native/compare-arm64.py target/Lispect-Emacs.app target/Lispect-SSA.app target/Lispect-Dom.app --rounds 12
```

### ARM64 instruction selection, leaves and NEON

The [editor emitter](../../../compiler/emacs-ssa-arm64.lisp) recognizes
single-block scalar leaves with at most eight SSA values, including
arguments. These use argument registers and a zero-size frameless compact
unwind record. Guarded bodies retain their checks. The interprocedural
pass summarizes local always-inline wrappers with exactly one direct call
and a matching return. It substitutes actuals into the checked inner call
while preserving its argument types and ABI.

The vectorizer packs full 16-byte copy chunks and handles the exact
remainder separately. It lowers supported integer vector operations to
NEON, with a lane fallback for unsupported shapes. The specialized
nonvolatile i32 pattern-fill loop writes four elements per iteration,
then handles zero to three words without writing past the end. This
covers a recognized fill intrinsic and compiler copy loops. General
scalar loops with unknown dependencies stay scalar.

The first code column sums __text in the 177 port objects as before.
The second tracks the separate Lisp primitives object, where the forwarding
and Boolean patterns are common. Neither column is an executable size.

| Cumulative endpoint | 177 modules | Primitives |
| --- | ---: | ---: |
| Previous dominance build | 6,388,024 | 149,212 |
| Frameless leaves, wrapper summaries, vector arithmetic and copy/fill loops | 6,343,616 | 149,596 |
| 1. Direct tail branches for matching GP signatures | 6,343,256 | 137,092 |
| 2. Frameless compiler-generated bounds predicate | 6,336,536 | 137,092 |
| 3. Reuse the original bit after zero extension and comparison | 6,336,536 | 133,308 |
| 4. Convert constant return diamonds to straight-line selection | 6,336,536 | 132,772 |
| 5. Horizontal add and unsigned maximum reductions | 6,334,700 | 132,772 |
| 6. Choose the cheapest MOVZ/MOVN halfword seed | 6,301,584 | 132,256 |
| 7. Broadcast a splat once across packed chunks | 6,285,036 | 132,256 |

The [execution tests](../../../tests/emacs-ssa-values.py) ran 1,899 cases on
each of the eight new stages. The final compiler also checks reads and
writes of 24-, 40-, 48- and 56-bit values against neighboring sentinel
bytes. Its 182 Emacs objects matched stage 7 byte for byte. The arithmetic
checks include every lane, modular overflow, partial vector fallback,
multi-register reductions, and a dynamic fill of zero through eleven
words. Structural checks inspect the emitted wrapper branch and NEON
instructions. Individual stages were compared for code size and correctness.

### In-place update and constant byte-range checks

For compiler-inserted span checks with a known nonempty width, unit stride
and a known count at least as large as the width, the emitter passes
`count - width` as an unsigned limit. The frameless entry still checks
the base, address ordering and offset. It shares the original failure
path, including the relative-symbol validator. Other cases use the full
predicate. The tests include 56 additional comparisons against unbounded
arithmetic for this specialization.

[In-place measurements](in-place-arm64.json) use the same signed application
path before and after replacement. Each series uses 12 rounds after warmup.
The two post-update runs are reported separately because their variation
exceeded the difference between the old and repeated measurements.

| Series | Signed executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Before | 8,268,640 | 8.576 | 100.714 |
| Immediately after update | 8,137,296 | 9.445 | 105.470 |
| Repeat after GUI checks | 8,137,296 | 8.636 | 98.148 |

Keep one output and one work directory. Capture each timing series as data
before replacing the executable. Use the same source checkout on each run.

```sh
python3 -B bench/emacs/native/compare-arm64.py target/Lispect-Dom.app --rounds 12 >target/emacs-dom/previous-times.json
target/arm64/lispect compile "$HOME/temp/emacs/emacs-emacs-31.1.90" --work "$PWD/target/emacs-dom" -o "$PWD/target/Lispect-Dom.app" --replace --jobs 8
python3 -B bench/emacs/native/compare-arm64.py target/Lispect-Dom.app --rounds 12 >target/emacs-dom/current-times.json
```

### Runtime profiling of the Darwin editor

[Measurements](profiled-arm64.json) use the same 25,000-line input as the
application benchmarks. [The probe](profile-runtime.el) checks every
result and runs each workload separately for at least 4.3 seconds.
The Darwin sampler attached 650 ms after launch and sampled at 1 ms for
three seconds. All stages reused the same cache, linked editor path and
startup image path. The installed app stayed in place until final publication.

The table shows means **during sampling**. Scheduling and sampling overhead
vary, so the paired measurements below are better for comparing elapsed
time. In particular the first seven changes together left search slightly
slower in the first paired run.

| Stage | Change driven by the profile | Search ms | Count ms |
| --- | --- | ---: | ---: |
| 0 | Installed compiler baseline | 8.63 | 100.11 |
| 1 | Stop on an exact relocation match | 8.55 | 106.95 |
| 2 | Revalidate a bounded atomic index hint before searching | 9.88 | 87.53 |
| 3 | Keep small tag-checking leaves in registers, retain the abort edge | 9.18 | 65.66 |
| 4 | Validate the ASCII subtable and fetch its element in one helper | 8.43 | 63.34 |
| 5 | Reserve only dynamic allocation counts for stack verification | 9.42 | 62.13 |
| 6 | Use range-checked branch tables for dense integer switches | 10.21 | 62.39 |
| 7 | Drop dead pure computations feeding ignored LLVM assumptions | 15.06 | 76.19 |
| Follow-up | Reduce spills on wide regex edges and shorten conditional transfers | 8.25 | 56.54 |

The first change simplified the search but did little for repeated probes.
The next change reduced samples attributed to the dump lookup from 779
at baseline to 68. An index hint alone never authorizes a read. The
lookup checks alignment, applicable mark bits, table size, index bounds
and the full offset before using the type from the current relocation.
The direct-mapped table occupies 1,024 bytes. Tests exercise collisions,
a stale index, a changed object type and an unset mark bit.

The sampler groups local functions under neighboring exported symbols.
The raw totals in the JSON retain those labels. Estimates for local
functions use a public anchor per matching object, the image slide and
the first reported PC for each collapsed stack row. The estimates cannot
separate every PC in a collapsed row.

Before the in-place update, ten alternating rounds compared the installed
editor to the cache executable with the same Lisp workload. Each sample
covers four repetitions after a correctness check. The first seven passes
gave 9.13 vs 9.23 ms for search and 103.64 vs 56.91 ms for word count.
After the follow-up the corresponding medians were 8.59 vs 8.09 ms and
98.68 vs 54.48 ms. The candidate used the existing cached Lisp units.
The final application rebuild also regenerated and verified Lisp units.

The same application was then updated in place. The last row of the
[previous signed measurements](in-place-arm64.json) is included for
context. Each new row gives medians from 12 fresh processes. The old
and new signed runs were separate, so treat small differences cautiously.

| Signed editor | Executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Previous repeat | 8,137,296 | 8.636 | 98.148 |
| First run after publication | 7,907,440 | 9.069 | 59.312 |
| Repeat after GUI tests | 7,907,440 | 8.080 | 54.353 |

Word count improved in both series. The smaller search difference
changes direction between runs. The regular expression matcher remains
the largest sampled contributor to search time. The new executable
contains 381,904 LDR and 284,681 STR instructions. Those are static
counts and cannot establish how frequently any instruction executed.

### Shared native optimization pipeline

[Signed measurements](shared-optimizer.json) cover one application path and
one cache. Each series is the median of 12 fresh processes after a warmup.
The editor was replaced in place. These series were measured sequentially.
The historical LLVM row comes from [an earlier run](dominance-arm64.json)
with different port code and is included only for scale.

| Series | Executable bytes | Regex search (ms) | Count words (ms) |
| --- | ---: | ---: | ---: |
| Historical LLVM | 3,970,400 | 1.752 | 15.115 |
| Before unification | 7,907,440 | 7.976 | 54.501 |
| First signed run | 7,858,176 | 8.744 | 53.643 |
| Repeat after GUI checks | 7,858,176 | 8.176 | 49.523 |

The executable shrank by 49,264 bytes and the linked code section shrank
from 5,725,664 to 5,663,480 bytes. Search took longer in both runs.
Word count was faster in both, with a substantial spread between the
two measurements. The [shared selector tests](../../../tests/shared-arm64.py)
check generated code independently of the application timings.

### Preload batching and direct ARM64 register allocation

[Two signed runs](preload-arm64.json) used the same application and cache.
The previous row is the repeat from [the shared pipeline](shared-optimizer.json).
Each end-to-end series used the unchanged compare-arm64.py workload with
12 fresh processes. The [primitive diagnostic](primitive-cost.el) used
12 rounds in a single process, alternating the order of the two operations.
It checks the final point after one counted call over the same input. This
isolates traversal cost approximately. It does not implement the editor
commands or replace the end-to-end benchmark.

| Run | Executable bytes | Search (ms) | Words (ms) | One search call (ms) | One word motion (ms) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Previous repeat | 7,858,176 | 8.176 | 49.523 | — | — |
| First signed run | 7,776,080 | 4.7365 | 21.831 | 4.677 | 21.528 |
| After GUI checks | 7,776,080 | 4.657 | 20.992 | 4.580 | 20.789 |

The preload compiler now recognizes the expanded empty-match guard and
grouped preload filenames. The object emitter uses x4 through x7 within
call-free scalar runs. ASCII character lookup checks the table header
and size once before consulting the cache. A three-second sample per
workload of the corresponding cache executable still placed most search
samples in re_match_2_internal and rpl_re_search_2. Word motion spent
substantial time in dp_base, scan_words and char_table_ref.

The old build at 3656c77 used Clang -O3 to generate code for Lispect
primitives from IR. It already grouped preloads. The earlier nine-function
Cocoa test reused the same editor core for both sets of Lisp definitions.
Neither comparison isolates the effect of changing just the object emitter.

### Bounded bitmap matching and seven subsequent profiles

[Raw measurements](bitmap-arm64.json) use one work directory and one
application path. Stage 0 addresses the five sampled functions. After
syntax setup, rpl_re_search_2 can skip re_match_2_internal for a resolved
exact literal, bitmap, and greedy bitmap loop. The helper validates the
bytecode length, both jump targets, flags, register capacity, range and
stop position. It commits a successful result only after checking for
pending interrupts. Unsupported cases retry the ordinary matcher.
scan_words reuses the decoded width for ASCII. char_table_ref includes
the tag and presence checks from dp_base and the subtable extent and
origin checks from dp_ascii_get.

Each stage was sampled before changing the next one. The probe and
sampling intervals are the same as above. The table instead reports
**unsampled medians** from nine processes after a warmup of the cache
executable, using the unchanged compare-builds.py expression. The
estimated self samples use symbol addresses from the matching cache
objects and executable. They are approximate, particularly for local
symbols. Code bytes refer to the linked __text section alone.

| Stage | Change | Code bytes | Search ms | Count ms |
| --- | --- | ---: | ---: | ---: |
| 0 | Checked bitmap path, character lookup and width reuse | 5,597,528 | 1.216 | 19.397 |
| 1 | Resolve defaults locally unless a parent walk is needed | 5,597,624 | 1.220 | 17.698 |
| 2 | Check vector leaf type directly and reject nested subtables | 5,597,680 | 1.185 | 8.337 |
| 3 | Emit CSET and immediate logical results into their assigned registers | 5,577,184 | 1.185 | 8.249 |
| 4 | Combine scalar shifts with width selection and move zero data into BSS | 5,550,836 | 1.207 | 8.729 |
| 5 | Fold scalar address scaling and displacement into ADD or SUB | 5,465,892 | 1.194 | 8.668 |
| 6 | Feed comparison flags to CSEL and shorten branches with fallthrough copies | 5,400,256 | 1.385 | 10.319 |
| 7 | Emit truncation and sign extension directly into the destination | 5,348,248 | 1.245 | 9.262 |

Stage 3 had the lowest count time. The later changes reduced code size
with mixed timing results. BSS also removed about 1.18 MB of zero-filled
payload from the file while retaining the virtual allocation. The linker
checks that the entire input consists of zeros with no relocations.
[Search tests](../../../tests/emacs-ascii-search.el) compare the fast path
to patterns with an extra capture that force the general matcher.
[Character tests](../../../tests/emacs-char-lookup.el) exercise inheritance,
mutation, vector leaves, non-ASCII fallback and GC.

The signed application was replaced in place and measured with
compare-arm64.py over 12 fresh processes after warmup, twice.

| Signed application | Executable bytes | Search ms | Count ms |
| --- | ---: | ---: | ---: |
| [Historical LLVM](dominance-arm64.json) | 3,970,400 | 1.752 | 15.115 |
| [Previous direct repeat](preload-arm64.json) | 7,776,080 | 4.657 | 20.992 |
| New direct | 6,347,776 | 1.266 | 9.281 |
| New direct after GUI checks | 6,347,776 | 1.237 | 9.139 |

Both current series took less time on these two workloads than the historical
LLVM build. The executable remains 2,377,376 bytes larger. The measurements
span different port revisions and the regular expression here qualifies for
the new ASCII path. They cannot establish a general compiler speed advantage.

### Runtime comparison against an installed GNU Emacs

[Raw times and executable hashes](runtime-arm64.json) come from a
[three-way rotation](compare-runtime.py). All processes used Emacs
31.1.90, `-Q --batch`, a temporary home and the same 25,000 lines of
`TODO 123 alpha beta`. The runner checked the function implementations,
25,000 matches and 100,000 words. After a warmup it rotated the order
over 15 rounds. Each row shows the median elapsed milliseconds per call.
Setup, application startup and ELN loading are outside the timed regions.

| Implementation | Regex search | Word count | Word count, default GC |
| --- | ---: | ---: | ---: |
| Installed GNU Emacs, native compilation, Clang -O2 | 1.657 | 5.099 | 5.109 |
| Existing Lispect-Dom preload | 1.169 | 8.156 | 8.188 |
| Same Lispect-Dom with updated editor ELN | 1.171 | 0.149 | 0.147 |

The first two columns reuse the four-call expression from compare-builds.py
with the collection threshold raised. The final column times 32 calls
with the usual threshold. The updated word counter reads two bounded
spans directly, carrying the current word state across the buffer gap.
The search implementation was unchanged. These figures describe this
ASCII workload only.

The reference was the existing local GNU Emacs executable, configured for
Darwin 27.2.0. Strict bundle verification reported missing resources on
that installation. The signed Lispect app used the Darwin 27.3.0 NS port.
The app and updated ELN passed strict verification. Both executables were
left in place. These are different binaries from the earlier tarball
build measurements. The new ELN was loaded explicitly into the existing
app. The preload code was also tested separately against strict motion.

To refresh only the editing functions with a matching source tree and
the existing app, run the following from the repository root. Set
`EMACS_SOURCE` to the Emacs 31.1.90 source tree.

```sh
app="$PWD/target/Lispect-Dom.app"
make emacs-editor EMACS_SOURCE="$EMACS_SOURCE" EMACS_TARGET="$app/Contents/MacOS/Emacs"
python3 -B bench/emacs/native/compare-runtime.py \
  "$HOME/Applications/Emacs.app/Contents/MacOS/Emacs" "$app" \
  target/emacs/editor/commands.eln --rounds 15
```

### Shared ARM64 backend and editor runtime

[Raw measurements](whole-runtime.json) cover the existing installed GNU
Emacs 31.1.90 (Clang -O2), the pre-update Lispect cache and the updated
signed application. The cache matched the old app's executable text and
dump. Both Lispect versions used the existing preloaded Lisp files, with
no extra editor ELN. The installed reference used Darwin 27.2.0 and
reported a missing resource seal under strict bundle verification.
The Lispect build used Darwin 27.3.0 and passed strict verification.

[The runner](whole-runtime.py) rotates executable order after one warmup
per executable. Each of 12 rounds measures process startup through exit
and runs the [workloads](whole-runtime.el) in a separate batch process.
It checks results and buffer digests before accepting a trial. Results
below are median milliseconds with normal GC during the timed regions.

| Task | Installed | Previous Lispect | Updated Lispect |
| --- | ---: | ---: | ---: |
| Startup | 79.685 | 63.444 | 57.287 |
| Navigation | 1.394 | 7.521 | 5.974 |
| Edit and undo boundaries | 1.410 | 7.536 | 6.389 |
| Regular expression | 1.126 | 4.998 | 3.342 |
| Replace | 2.057 | 11.370 | 9.108 |
| Lisp mode and sexp motion | 1.145 | 17.889 | 13.684 |
| Lisp reader | 1.149 | 6.691 | 5.751 |
| UTF-8 round trip | 9.508 | 35.477 | 21.735 |
| Bytecode | 2.931 | 26.413 | 7.720 |
| Hash table | 1.107 | 12.850 | 7.196 |
| Sort and digest | 4.434 | 35.642 | 28.040 |
| JSON | 0.381 | 3.817 | 3.462 |
| Allocate and collect | 5.617 | 21.038 | 15.934 |
| Keyboard macro | 23.248 | 83.947 | 60.422 |

The geometric mean of updated / previous median times is 0.711.
Updated / installed is 3.89. All tasks carry equal weight. Only startup
beat the installed executable. The signed executable shrank from 6,347,776
to 5,769,488 bytes. Its machine code fell from 5,348,248 to 4,767,128 bytes.

Separately, [daily.el](../core/daily.el) replayed 600 events per condition
in two NS sessions per executable, with identical final buffer hashes.
The geometric mean across 14 conditions of the ratios of median p50s
was 1.92 (updated / installed). Frames measured 96 by 36 characters,
709 by 508 pixels on the reference and 707 by 508 on the candidate.
Neither comparison measures builds, package installation or a user's
personal mix of editing commands.

To run the batch comparison again, pass two existing executable paths.
An optional third path after --before adds the previous version when
it is already available. Choose a round count divisible by the number
of executables.

```sh
python3 -B bench/emacs/native/whole-runtime.py \
  "$HOME/Applications/Emacs.app/Contents/MacOS/Emacs" \
  target/Lispect-Dom.app/Contents/MacOS/Emacs --rounds 12
```

### Shared compiler profile and IR optimizations

[Measurements](compiler-runtime.json) reuse the installed Clang -O2 NS
editor, the cached executable from build 28 and the signed build 29.
The earlier cache's machine code and startup image were byte-identical
to the previous signed application. The current app's native executable
and dump were replaced in place, preserving the Lisp libraries and
preloads. Both applications are GNU Emacs 31.1.90. The local reference
uses Darwin 27.2.0 and has a pre-existing bundle resource verification
error. The candidate uses Darwin 27.3.0 and passed strict signature
verification. The comparison does not isolate differences in the ports.

Each cell is the median of 12 trials in milliseconds. Setup for each
in-process workload runs outside its timer. Startup includes process
exit. The last column divides the new median by the installed median.

| Task | Installed | Previous Lispect | Signed Lispect | Elapsed ratio |
| --- | ---: | ---: | ---: | ---: |
| startup | 79.722 | 56.062 | 54.424 | 0.68 |
| navigate | 1.433 | 6.044 | 3.553 | 2.48 |
| edit | 1.449 | 6.181 | 4.035 | 2.79 |
| regexp | 1.139 | 3.357 | 3.045 | 2.67 |
| replace | 2.066 | 8.680 | 6.484 | 3.14 |
| parse | 1.155 | 13.809 | 9.202 | 7.97 |
| read | 1.188 | 5.388 | 3.780 | 3.18 |
| utf8 | 9.575 | 22.047 | 20.450 | 2.14 |
| bytecode | 2.949 | 7.841 | 7.799 | 2.64 |
| hash | 1.123 | 7.063 | 4.221 | 3.76 |
| sort | 4.466 | 28.353 | 15.492 | 3.47 |
| json | 0.388 | 3.491 | 1.864 | 4.81 |
| gc | 5.694 | 15.070 | 14.046 | 2.47 |
| keyboard | 23.439 | 60.635 | 56.459 | 2.41 |

The geometric mean of the 14 time ratios was 0.746 relative to the
previous Lispect executable in this run, and 2.83 relative to the installed
reference. The earlier 3.89 measurement was taken in a different run.
The new signed executable occupies 5,736,576 bytes. In the GUI replay
the geometric mean of the ratios of median p50s was 1.73 across 14
conditions. Two conditions with truncated lines were faster than the
reference. Two sessions per version provide limited precision.
All batch results and GUI buffer digests match the previous run.

[Profiles and intermediate runs](compiler-profile.json) include samples
from the main thread of independent processes, taken at 1 ms intervals
for two seconds. The [sampler](profile-compiler.py) maps private text
symbols using the matching object cache. It attributes a collapsed
sample group to its first reported address. Counts include startup,
setup, GC and occasional system calls. They indicate where to investigate
and do not measure time saved by a single change.

* The JSON profile originally spent 737 of 1,523 samples in registry
  lookup and insertion-point traversal. Tail calls now jump to the
  argument updates and eligible scalar leaves keep their slots in
  caller-saved registers.
* The early sort profile attributed 635 of 1,530 samples to range
  validation in a single helper. The SSA backend now inlines bounded
  chains of local scalar helpers, including explicit abort edges, and
  specializes literal operands. The runtime checks remain in order.
* Forward scalar control flow can reuse registers after their last use.
  Small loops keep a separate register per value. Parallel edge transfers
  protect cycles. Nonlocal exits and unsupported layouts retain frames.
* The input pass reduces unflagged power-of-two operations. The backend
  combines consecutive shifts and low-bit masks using UBFM when the
  original 32- or 64-bit truncation permits it.
* The remaining gap was largest for Lisp mode setup and sexp motion.
  Character table lookup accounted for 563 of 1,542 parse samples in
  the final profile. GC still spent 841 of 1,553 samples in the host
  visitor. In the bytecode profile, dump object lookup and symbol checks
  remain significant alongside interpreter dispatch.

Reproduce the comparison with existing installations. Omit --gui on a
headless host. The optional --before argument accepts an existing cache
executable when available. The sampler requires macOS sampling permission
and the same object cache used to link the candidate.

```sh
candidate=target/Lispect-Dom.app/Contents/MacOS/Emacs
python3 -B bench/emacs/native/whole-runtime.py \
  "$HOME/Applications/Emacs.app/Contents/MacOS/Emacs" "$candidate" --rounds 12 --gui
python3 -B bench/emacs/native/profile-compiler.py "$candidate" --work target/emacs-dom
```

### Register lifetimes at branches, calls and loop entries

[Build 30 measurements](register-lifetime.json) use build 29 as the
in-session baseline. The previous cache and app had identical machine
code and startup images. Only the existing Lispect application was
updated. This run uses the maintained 177 translated modules and five
port objects. It does not measure a fresh translation by the new source
frontend.

An early experiment treated the last SSA cursor in a block as the end
of all uses. A successor can consume an argument at that same cursor.
The editor aborted while checking a buffer digest. That build was
discarded. The allocator now checks each incoming argument's use blocks
before reusing the ABI registers. The regression test passes the incoming
arguments in reversed order at the first call in a successor. Loop-carried
values and phi nodes have exclusive registers in eligible frameless loops.
The compiler can also place incoming arguments directly into a loop
header's parameter homes for a one-use forwarding entry.

| Metric | Previous | Updated | Installed reference |
| --- | ---: | ---: | ---: |
| Signed executable bytes | 5,736,576 | 5,670,880 | 3,589,536 |
| Machine code bytes | 4,731,428 | 4,676,624 | 2,414,012 |
| Median startup ms | 53.728 | 53.887 | 79.165 |
| Median parse ms | 9.084 | 9.157 | 1.151 |
| Median bytecode ms | 7.739 | 7.851 | 2.932 |
| Median sort ms | 15.416 | 14.952 | 4.443 |

Across the 14 batch workloads, the geometric mean of updated / previous
median times was 0.996. This small difference is within the observed
run-to-run variation. The ratio relative to the installed reference
was 2.817. GUI replay produced a ratio of 1.714 across 14 conditions.
All batch results and GUI buffer hashes matched the previous run.

### Forward sexp motion across repeated lists

[The syntax port](../../../ports/emacs-31.1.90/core/syntax.lisp) reuses the
syntax entry for the class and flags of the same character. After scanning
a complete forward list, it can also compare adjacent runs of bytes against
the verified prefix. This requires an ordinary closing delimiter, the same
math state and a single syntax interval. Comparisons stop before the gap,
narrowing limit, property update or quit poll. The scanner advances both
byte and character positions, the quit counter and the last good position.
It keeps no data between commands.

[Raw samples](sexp-runs.json) include three separate comparisons on Apple
silicon. The signed applications ran the unmodified [batch workload](whole-runtime.el)
with one warmup and 12 rotated trials. Median times in milliseconds follow.

| Task | Installed GNU Emacs | Signed build 30 | Signed candidate |
|---|---:|---:|---:|
| Startup through exit | 81.431 | 55.832 | 53.458 |
| Lisp mode setup and first forward-sexp | 1.1475 | 9.102 | 0.9045 |

The candidate includes other work since build 30. To isolate the syntax
change, the 24-round comparison used the same direct ARM64 toolchain,
bytecode and ELNs in two cache builds. The first scan fell from 3.322 to
0.918 ms (3.62×). Startup measured 52.745 and 52.740 ms. All batch results,
buffer digests and points matched. In the JSON, the signed run uses
`before` for build 30. The isolated run uses `standard` for build 30 and
`before` for the working tree immediately before the syntax change.

The separate [warm workload](sexp-runs.el) sets up Lisp mode and performs
one complete scan before timing 16 repetitions of goto-char and forward-sexp
per buffer. It checks point on every repetition and compares buffer digests
across executables. The table gives median milliseconds per operation over
12 rotated trials. The repeated case uses the original 4,000 identical
definitions. The distinct case varies the function names and constants.

| Warm input | Build 30 | Before syntax change | Signed candidate |
|---|---:|---:|---:|
| Repeated | 7.95956 | 2.43059 | 0.00525 |
| Distinct | 9.72663 | 2.82475 | 2.12563 |

The 1,516× speedup over build 30 applies only to warm motion over the
repeated input. With distinct definitions the speedup was 4.58×. The
original first scan improved by 10.06×. The [regression tests](../../../tests/emacs-sexp-runs.el)
compare grouped scans with single steps, including edits, changing syntax,
partial lists, long comments, gap positions and narrowing.

```sh
python3 -B bench/emacs/native/whole-runtime.py "$GNU_EMACS" "$CANDIDATE" --before "$BUILD30" --rounds 12
python3 -B bench/emacs/native/sexp-runs.py "$BUILD30" "$CANDIDATE" --before "$PRE_SYNTAX" --rounds 12
"$CANDIDATE" -Q --batch -l tests/emacs-sexp-runs.el -f ert-run-tests-batch-and-exit
```
