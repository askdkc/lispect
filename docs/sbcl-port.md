# SBCL components in lispect-cl

This is a partial source port from SBCL 2.6.11, revision
[deb779f4](https://github.com/sbcl/sbcl/tree/deb779f4c2a8997a4d7aae4882e95cb90a718215).
The [generated Lispect](../compiler/sbcl/generated.lisp) ships with the
source tree. Building or running the image requires no installed SBCL.
The reference comparisons do require SBCL.

See the [source migration checkpoint](sbcl-port-checkpoint.md) for current decisions and validation boundaries.

## Darwin ARM64 direct-source workflow

Use the [ARM64 order](sbcl-arm64-order.tsv) for this port. The configured
Lispect CL host loads the pinned `loader.lisp` and `src/cold/shared.lisp`.
[The order probe](../compiler/sbcl/arm64-order.cl) calls SB-COLD's own
`GET-STEMS-AND-FLAGS`, `STEM-SOURCE-PATH` and `STEM-OBJECT-PATH` with the
target feature reader. It applies `:NOT-HOST` and `:NOT-TARGET` just as
the serial build does. Flags and architecture remapping come from that
execution. No build phase runs to enumerate the files.

```sh
make sbcl-arm64-order SBCL_ARM64_TREE="$tree" SBCL_ARM64_IMAGE="$image"
```

Use the physical path of a configured ARM64 tree and an existing absolute
image path. The output is `target/sbcl-port/arm64-order.tsv`. The
[Lispect cross-reference](../compiler/sbcl/arm64-plan.lisp) records
the prior module, compiler functions statically reachable from CP-MAIN,
and the exact SC-UNITS function-to-dispatch mapping. The checkpoint
column describes the e760595 host inputs. Set `SBCL_ARM64_HOST_INPUTS` to
a whitespace-separated file list for a different host. These columns
record inclusion and references only. The ordered roles are 208 host
loads and 307 target compilations. Their union is 322 source paths.
Group-start names are scheduling boundaries within the upstream order.

For a group probe use a separate writable copy of the configured tree
and the saved host files. The upstream math journal can be updated.
PREFIX is the number of host entries to replay from the saved FASLs.
END is the last host ordinal to process. The following case processes
entries 19 through 43.

```sh
make sbcl-arm64-group SBCL_ARM64_TREE="$copy" SBCL_ARM64_IMAGE="$image" \
  SBCL_ARM64_PREFIX=18 SBCL_ARM64_END=43
```

The order command tracks the configured input paths, file identities
and timestamps, and both output files. On macOS the two input records
live alongside the generated files under SBCL_WORK. Changing only the
Lispect modules or the host input list reuses the upstream stem order.
Replacing the configured host image, the cold reader or its feature
files recomputes both steps. A hit does not execute the compiler or
add a receipt. Select a new SBCL_WORK directory for a cold comparison.

On a full workspace image that supports `--sbcl-source-host`, set
`SBCL_ARM64_SOURCE_HOST=1` for this group command. This leaves the
compiler packages to the upstream package definitions. It avoids
pre-installing a second set of compiler metadata, VM descriptors and
VOPs before SB-COLD sets the import relationships. The default image
without this switch keeps the built-in target facilities. The older
59-module host does not accept the switch.

The default runs LOAD inside IN-HOST-COMPILATION-MODE. To test a
compile-time dependency use `SBCL_ARM64_MODE=compile`. This uses
HOST-CLOAD-STEM and writes only to `obj/lispect/host/`. A single ordinal
in the prefix can be checked from source with `SBCL_ARM64_RECHECK=N`.
[The adapter list](../compiler/sbcl/arm64-compat.lisp-expr) contains
the earlier definitions used by older images. The extractor takes
exact source spans. The original cold readtable uses the standard
dispatch handler when it is present. See [retrying a source read](sbcl-retry.md)
for process state and disk writes. Count a direct adoption only after
DIRECT-OK or successful native target output. A replay of a cached FASL
is separate evidence.

For early printer, stream and logical pathname dependencies, `make sbcl-arm64-printer` extracts the
[listed forms](../compiler/sbcl/arm64-print.lisp-expr) into
`compiler/sbcl/direct-printer.lisp`. The selected SB-XC:DEFMACRO forms use
the host DEFMACRO operator. WITH-OPEN-STREAM uses the existing PARSE-BODY
implementation and expands into LET and UNWIND-PROTECT. LOGICAL-NAMESTRING-P
and its DEFTYPE are extracted unchanged, as are APROPOS and
BRIEFLY-DESCRIBE-SYMBOL. Symbol searches use the image's package tables. The image keeps logical host rules
and their parsed patterns together, with physical file access still subject
to the build root checks. During an existing retry the same functions can be
loaded from `obj/lispect/print.cl`, followed by `print-users.cl` for
the two previously compiled PRINT-OBJECT methods. Identity output is a
host-local diagnostic identifier, never an address for target code.

### Calendar and deadline source group

`make sbcl-arm64-calendar` extracts the [calendar and sleep definitions](../compiler/sbcl/arm64-time.lisp-expr)
from the pinned tree. The ordinary CL image loads the result after the
printer library so TRULY-THE and PARSE-BODY are available. The encoder
must precede the read-time March constants. The XC host establishes its own
packages and skips this group. [Host bindings](../compiler/sbcl/direct-time-prefix.cl)
connect the SBCL symbols and synchronous deadline restarts to Lispect.
Darwin ARM64 localtime_r supplies seconds west and the daylight flag in
one call. Nanosleep resumes with the remaining interval after EINTR.
The native driver and the CL runtime must agree on both service entries.
A running older image cannot load this group by itself.

For the focused comparison, run `tests/cl-image/calendar.cl` under both
implementations with the same TZ. UTC, Asia/Tokyo, America/New_York and
Asia/Kathmandu cover DST, non-hour offsets and historical zone changes.
Use `tests/cl-image/sleep.cl` for duration and type checks and
`tests/cl-image/deadline.cl` for Lispect's deadline bindings.
Thread interrupt masks and the SBCL timing profiler are still incomplete.

### Number dispatch and Darwin libm

`make sbcl-arm64-numeric` extracts the [numeric definitions](../compiler/sbcl/arm64-number.lisp-expr)
from SBCL. The CL image loads these after the calendar group, which supplies
COLLECT, NAMED-LET and DEFCONSTANT-EQX. The SB-XC-HOST feature is dynamically
scoped to loading these forms so NUMBER-DISPATCH emits CL type errors.
The CL image uses its private package because SB-KERNEL already has bindings
that conflict with USE-PACKAGE of COMMON-LISP. XC loading keeps the original
SB-KERNEL package and source file.

The `:libm` rule redirects the float self-call normally replaced by SBCL
compiler transforms. The `:target-arithmetic` rule binds SB-XC division and
square root to their CL equivalents within the selected definitions.
The driver emits the ARM64 service and image function table from a single
list. The Darwin configuration follows SBCL's #-LIBMF path, widening single
arguments and rounding once on return. The numeric driver and image must
use the same service list.

Run `tests/cl-image/number-dispatch.cl` in Lispect. Compare stdout from
`tests/cl-image/irrat.cl` and `tests/cl-image/irrat-complex.cl` against SBCL
for IEEE payloads. These checks cover representative inputs. Exceptional
values, branch cuts and the complete type matrix remain open.

### Query and module source group

`make sbcl-arm64-environment` extracts the [environment definitions](../compiler/sbcl/arm64-environment.lisp-expr)
from SBCL. The ordinary CL image loads them after the numeric definitions
with the same dynamic host feature. The XC host retains its own packages.
The module loader accepts explicit pathnames or user-supplied providers.
When `sb-sys::*sbcl-homedir-pathname*` is bound to a local directory,
the upstream contrib provider looks for Lispect compiled files, unadorned
files and Lisp source under its contrib directory. Home discovery remains
unimplemented. Use `tests/cl-image/environment.cl` to check provider order,
circular requests and query prompts with two-way streams.

The group also extracts WITH-SLOTS and WITH-ACCESSORS in their shared
lexical scope from PCL boot, plus %STREAM-OPCODE and STREAM-MISC-CASE.
Use `tests/cl-image/slot-macros.cl` for single evaluation and assignment
checks. `make test-sbcl-unit-synonym-stream` exercises dynamic stream routing
with the image's shared handle rules. `tests/cl-image/standard-bindings.cl`
checks callable bindings, restart transfers and stream aliases in an image
that includes these changes.

### Class constants in private FASLs

The environment group also loads the upstream MAKE-LOAD-FORM generic,
named class method and rejection methods from `src/pcl/env.lisp`.
A named class record preserves the home package, spelling and symbol key
when the method returns a canonical FIND-CLASS form. The loader resolves
the name before its first use so an earlier component can define the class.
It never evaluates a creation form from the record. Anonymous classes and
arbitrary initialization code remain unsupported by this record type.

`tests/cl-image/class-load-form.cl` covers generic dispatch and class identity.
`make test-sbcl-unit-fop-class test-sbcl-unit-fop-roundtrip` checks the private
record codec under the CL image's shared handle rules. Fresh-process loading
of a compiled class constant remains an integration check.

### Using the full upstream Genesis source

For the full compiler definitions, use an isolated source host with the saved
host objects. The following probe follows the direct ARM64 order through
host 133 (generic VM utilities). It loads the full code/load.lisp from source at 99 and the
remaining dependencies from the cached host objects. Use absolute paths
and run the shell command from the repository root.

```sh
SBCL_ARM64_SESSION=1 SBCL_ARM64_SOURCE_HOST=1 \
  sh tools/sbcl-direct.sh "$tree" "$image" "$lispect" 98 99 load
```

Enter each Lisp line once at SESSION-READY. Replace REPO with the absolute
repository directory and OBJECT with the path of a completed target
early-constantp.lisp-obj. Run each prefix advance once. Wait for SESSION-COMMIT
before issuing the next line.

```lisp
(let ((entries (remove-if (lambda (row) (member :not-host (cdr row))) (get-stems-and-flags 1))) (start (get-internal-real-time))) (assert (string= (stem-source-path (car (nth 98 entries))) "src/code/load.lisp")) (with-math-journal (dolist (entry (subseq entries 99 127)) (host-load-stem (car entry) (cdr entry)))) (list :host-through-127 (- (get-internal-real-time) start)))
(let ((entries (remove-if (lambda (row) (member :not-host (cdr row))) (get-stems-and-flags 1))) (start (get-internal-real-time))) (assert (string= (stem-source-path (car (nth 126 entries))) "src/compiler/dfo.lisp")) (with-math-journal (dolist (entry (subseq entries 127 133)) (host-load-stem (car entry) (cdr entry)))) (list :host-through-133 (- (get-internal-real-time) start)))
(load "REPO/compiler/sbcl/arm64-genesis-direct.cl")
(lispect-load-genesis :source)
(lispect-load-genesis :compile)
(lispect-load-genesis :reload)
(load "REPO/tests/sbcl-cold-literal.cl")
(lispect-check-target-source "src/compiler/early-constantp" "OBJECT")
```

For the ARM64 assembler object, advance to host entry 135 to load
SB-VM:FIXUP-CODE-OBJECT from arm64/insts. Replace MASTER with the absolute
path of the completed src/assembly/master.assem-obj. This test calls
GENESIS with that object and checks the routine addresses after fixups.

```lisp
(let ((entries (remove-if (lambda (row) (member :not-host (cdr row))) (get-stems-and-flags 1))) (start (get-internal-real-time))) (assert (string= (stem-source-path (car (nth 132 entries))) "src/compiler/generic/utils.lisp")) (with-math-journal (dolist (entry (subseq entries 133 135)) (host-load-stem (car entry) (cdr entry)))) (list :host-through-135 (- (get-internal-real-time) start)))
(load "REPO/tests/sbcl-cold-master.cl")
(sb-fasl::lispect-check-master "MASTER")
```

Load the native host FORMAT bridge for the structure writer, then
compare each slot and its inheritance metadata with the host definitions.
ROOT is the isolated tree containing completed target objects.

```lisp
(load "obj/lispect/arm64-host-functions.cl")
(load "REPO/compiler/sbcl/arm64-host-format.cl")
(load "REPO/tests/sbcl-cold-dd.cl")
(sb-kernel::lispect-check-dd-roundtrip)
(load "REPO/compiler/sbcl/arm64-genesis-bvref.cl")
(load "REPO/tests/sbcl-genesis-bvref.cl")
(cl-user::lispect-check-bvrefs "SB-FASL")
(cl-user::lispect-install-bvrefs "SB-FASL")
(load "REPO/compiler/sbcl/arm64-genesis-session.cl")
(load "REPO/compiler/sbcl/arm64-genesis-tls.cl")
(load "REPO/tests/sbcl-cold-tls.cl")
(load "REPO/tests/sbcl-cold-entries.cl")
(lispect-start-cold-group "ROOT/obj/from-xc/" "obj/lispect/probe-dd.lisp-expr" (lispect-check-tls-source))
(lispect-check-cold-tls)
(lispect-advance-cold-group 3)
(lispect-check-early-entries)
(lispect-check-loaded-code)
```

The probe uses core-mode initialization because header-only Genesis
leaves FDEFN-FUN uninitialized. The first request saves the memory
spaces and dynamic bindings after MASTER and SHOW. Each advance runs
the DOLIST from the loaded SB-COLD:GENESIS on the additional objects
in order. Submit each advance as a separate work-session request. An
uncaught error rolls back the entire request. Resume with the same
count after correcting the cause. A changed object in the saved prefix,
changed TLS or layout data, or a new host requires a new cold group.
Use the original stage-4 structure and TLS files for the full build.
This private diagnostic uses only GLOBALS declarations for TLS and
returns before core finalization. It cannot write a bootable core.

For a private session spanning later declarations, extract TLS forms in
the order of the existing ARM64 stem manifest. Run from the repository
root with the private host tree in `$tree` and the manifest in `$stems`.

```sh
sh tools/sbcl-direct.sh "$tree" "$image" "$lispect" tls-plan "$stems" > "$tree/obj/lispect/tls-ordered.cl"
```

The generated file is reader input. It preserves source locations,
package forms and target feature tests. Do not LOAD it into the host.
Before starting the cold group, run
`(lispect-check-tls-plan "obj/lispect/tls-ordered.cl")` and pass
`(lispect-check-tls-source "obj/lispect/tls-ordered.cl")` as the TLS
argument. Check the same file with `lispect-check-cold-tls` afterward.
The final build still uses the data emitted by late-globaldb.

After loading the group, check the ARM64 GENCGC runtime page decoder
against the live Genesis page table in that same session.

```lisp
(load "REPO/compiler/sbcl/arm64-core-pages.cl")
(load "REPO/tests/sbcl-cold-pages.cl")
(sb-fasl::lispect-check-pte-boundary)
(lispect-check-cold-pages)
```

The result lists data pages, dynamic pages, file bytes and allocated
dynamic bytes. The test compiles the original WRITE-INITIAL-CORE-FILE
forms through OUTPUT-PAGE-TABLE and checks the build ID, directory and
packed records in `obj/lispect/genesis-pages.bin`. It stops before
the initial-function record. The port of gc_load_corefile_ptes covers
decoding and generation accounting.

To test relocation, load a separate copy of the file-backed spaces.
The direct host extracts READ-CORE-HEADER, DO-CORE-HEADER-ENTRY and
DO-DIRECTORY-ENTRY from tools-for-build/editcore.lisp. The reader uses
the pinned Darwin ARM64 configuration and uncompressed Genesis spaces.

```lisp
(load "REPO/compiler/sbcl/arm64-core-reader.cl")
(load "REPO/compiler/sbcl/arm64-core-relocate.cl")
(load "REPO/tests/sbcl-core-relocate.cl")
(lispect-core::check-core-sections "obj/lispect/genesis-pages.bin" #x1000000)
(lispect-core::check-core-conses "obj/lispect/genesis-pages.bin" (- #x1000000))
(load "REPO/compiler/sbcl/arm64-core-mixed.cl")
(load "REPO/tests/sbcl-core-mixed.cl")
(lispect-core::check-hash-relocation)
(lispect-core::check-mixed-sections "obj/lispect/genesis-pages.bin" #x1000000)
(lispect-core::check-restored-spaces "obj/lispect/genesis-pages.bin" #x1000000)
```

The test moves references by 16 MiB in the copy, then compares entry
addresses and FDEFN slots with the live Genesis state. Results count
code components, functions, symbols and FDEFNs. The second test moves
list-page pointers downward and returns the number of conses and
the number of changed words. CHECK-MIXED-SECTIONS uses the layout
bitmaps recorded by Genesis as an independent reference for the tags
in the first 23 objects. CHECK-RESTORED-SPACES verifies the relocated
addresses in the combined copy. This is still a model of target memory.
Executable mapping, live GC and independent startup remain outstanding.

For the startup checks, use the same private host with its source metadata
and the original disk sections. Load these after the relocation helpers.

```lisp
(load "REPO/compiler/sbcl/arm64-core-start.cl")
(load "REPO/compiler/sbcl/arm64-core-linkage.cl")
(load "REPO/tests/sbcl-core-start.cl")
(lispect-core::check-start-sections "obj/lispect/genesis-pages.bin")
```

The test compares the runtime TLS map with the matching subset of Genesis
assignments starting at the `*PACKAGE*` offset. It checks the linkage
vector, data slots and branch instructions in private storage and verifies
that the loader rejects this incomplete file. READ-INITIAL-CORE expects
real INITIAL-FUN and END records from the completed build. Resolving and
publishing native runtime addresses and entering Lisp are still pending.

The target allocation checks use separate copies of the disk spaces.
The arena field offsets come from the loaded SB-VM structure descriptions.

```lisp
(load "REPO/compiler/sbcl/arm64-core-alloc.cl")
(load "REPO/compiler/sbcl/arm64-core-arena.cl")
(load "REPO/tests/sbcl-core-alloc.cl")
(lispect-core::check-rest-paths "obj/lispect/genesis-pages.bin")
(lispect-core::check-region-reuse "obj/lispect/genesis-pages.bin")
(lispect-core::check-arena-switch "obj/lispect/genesis-pages.bin")
(lispect-core::check-arena-growth)
(lispect-core::check-arena-rewind "obj/lispect/genesis-pages.bin")
```

These cover system and user allocation regions, a rest list split across
nonadjacent pages, region reuse, large-object accounting, arena switches,
extension blocks and size limits. The target allocator uses NEW-ARENA’s
threshold and size-limit expressions from src/code/arena.lisp. The
same source provides ARENA-BYTES-USED and REWIND-ARENA. The adapter
maps their foreign calls and slot access to private storage. The model
operates on one thread.

For target GC, load the allocator first. Run each check with the disk
sections corresponding to the active Genesis state.

```lisp
(load "REPO/compiler/sbcl/arm64-core-gc.cl")
(load "REPO/tests/sbcl-core-gc.cl")
(lispect-core::check-trigger-paths "obj/lispect/genesis-pages.bin")
(lispect-core::check-cons-transport "obj/lispect/genesis-pages.bin")
(lispect-core::check-vector-transport "obj/lispect/genesis-pages.bin")
(lispect-core::check-tls-transport "obj/lispect/genesis-pages.bin")
```

The allocation slow path records a pending GC on the target thread.
FINISH-TARGET-ALLOCATION dispatches it after the pseudo-atomic sequence.
The nursery collector follows explicit roots and TLS, updates references
in promoted objects, and handles cycles and shared tails. The tests
use fresh allocation states with an immutable loaded core. They cover
conses, ordinary simple vectors and unboxed vectors. Active arenas,
weak tables, pinned objects and native stack scanning require more work.
Discard a test allocation state if transport signals an error.

To diagnose a separately published suffix without committing a mixed
heap, use a dedicated work-session request after loading the source
record and entry tests. For example, with a committed prefix of 24 and
a verified archive containing the next four targets, run these lines
separately.

```lisp
(load "REPO/tests/sbcl-cold-trial.cl")
(lispect-trial-suffix "ARCHIVE/obj/from-xc/" 25 28)
(length (second *lispect-cold-continuation*))
```

Check for four TRIAL-COLD-LOAD lines and the TRIAL-ENTRIES result.
The probe then signals `Discard trial heap after checks` to trigger
SESSION-ROLLBACK. The next request must still return 24. Any earlier
failure invalidates the trial. Never add trial inputs to serial receipts.

The host cache for this probe is under obj/lispect/host. The original
make-genesis-2.lisp requires the full cross compiler, complete target
object list and generated layout and TLS descriptions before it can emit
a bootable core. This probe checks the real source name, table reference
and creation date at the start of the object. It also runs LOAD-FASL-GROUP
up to the original FOP-NOTE-PARTIAL-SOURCE-INFO handler and verifies
the resulting DEBUG-SOURCE against the source path and modification date.
The observer temporarily replaces a dispatch table entry in the private
single-threaded host and restores it on exit. Assembler objects have
a different prefix and are rejected before dispatch. This check does
not execute target code or count a complete FASL load.

### Native Genesis groups

Use an absolute path to a private configured tree and a current CL
image with the packed stream services. This probe reads the upstream
files and writes to a temporary directory. No image build is involved.

```sh
sh tests/sbcl-host-walks.sh "$tree" "$image" "$lispect"
sh tests/sbcl-genesis-bigvec.sh "$tree" "$image" "$lispect"
```

Set `SBCL_ARM64_TARGET_OBJECT` to a completed target object to exercise
the original FASL header checks against the configured version and
target features. Set `SBCL_ARM64_SESSION=1` for interactive edits.
The session loads the group once. At SESSION-READY run, for example,
`(assert (load "intern-check.cl"))`. The default command tests
COMPILE-FILE and persistent loading across processes.

The selectors in `compiler/sbcl/arm64-genesis-*.lisp-expr` are read by
the Lispect extractor. Each selected form retains the original text.
The host package setup is private to this probe. The cross reader gets
the target features from the upstream loader and shared.lisp.

| Selector | Sources and scope |
|---|---|
| reader, vm | shebang.lisp, ARM64 and generic parms, early-vm, disassem and cross-float. Host and target features, page sizes, sign extension |
| host, packages, package-ids | Early macros, declarations and package IDs. The EVAL-WHEN around shared reader labels stays intact |
| bigvec, space | generic/genesis.lisp, early-objdef and utils. Word access, page allocation, descriptors, vectors, number and symbol data, page tables |
| hash | Package IDs and symbol hashes using the full upstream string-hash.lisp |
| dsd, slots, wired | Slot metadata, tagged and raw fields, keyword interning, TLS assignment and function cells. Slot names come from the actual package structure for an isolated fixture |
| header | load.lisp, cross-io, cross-misc and misc. FASL metadata only |

These tests also load the complete tools-for-build/corefile.lisp.
They do not qualify as a full Genesis pass. Use the real structure
descriptions, target FASLs and runtime symbols for the complete build.

### Measuring ARM64 host object reads

Run `make benchmark-sbcl-arm64-read SBCL_ARM64_TREE="$copy"` against
the configured tree with its original host objects. The benchmark reads
`main.lpc`, `debug.lpc` and `arm64/arith.lpc`. It reports the record count
and nanoseconds spent reading bytes, checking the seal and package header,
and decoding the graph. It stops before package installation, native linking
or execution. Use the group's `PREFIX-TIME` to measure actual host replay.

Rebuild the driver and CL image together when changing private services.
The Darwin ARM64 host reads blocks directly, uses the system file timestamp
and calls CommonCrypto on the original lowercase hex representation of
the LPCF2 payload. The package and graph readers share one verified buffer.
Existing saved objects keep the same wire format. The standalone inspector
still runs outside this image and checks the same seals independently.

### Refreshing cached definitions

Older host objects also have ordinary CALLs for PPRINT-LOGICAL-BLOCK.
After generating the order, inspect the saved compiler pools with
`make sbcl-arm64-refresh SBCL_ARM64_TREE="$tree"`. This validates the
checksums of candidate objects and reads their graphs without linking.
Only calls owned by named functions produce an entry. The check stops
on an unresolved site. The [saved selection](../compiler/sbcl/arm64-checkpoint-refresh.lisp-expr)
lists the original package and function, with object record IDs in comments.

Repeated `sbcl-arm64-refresh` runs reuse the selection in `SBCL_WORK`.
The Lispect reader lists every host object in stem order, including those
without matches. The `.objects` and `.inputs` files beside the selection
record the paths and local filesystem metadata. A change to the order,
scanner, executable, objects or selection triggers a new scan. This cache
assumes a local filesystem with nanosecond change times. For an unconditional
scan, run `sh tools/sbcl-call-sites.sh "$tree" "$work/arm64-stems.lisp-expr" "$PWD/target/arm64/lispect" pprint-logical-block`
with `work` set to the same build directory. Run `sh tests/sbcl-refresh.sh`
to check reuse, output repair and invalidation after object replacement.
The current 208-object checkpoint requires eight definitions in three files.

For a different checkpoint, use the generated selection when preparing
the private retry adapter. The source spans are extracted at preparation
time. This writes only under `obj/lispect/` and leaves cached FASLs intact.

```sh
SBCL_ARM64_REFRESH=target/sbcl-port/arm64-checkpoint-refresh.lisp-expr \
  sh tools/sbcl-direct.sh "$tree" "$image" "$PWD/target/arm64/lispect" prepare 0
```

The saved SB-C definitions can still expand a SETF place at run time.
The [host macro adapter](../compiler/sbcl/arm64-host-macros.cl) resolves
the four DEFATTR macros in their original package and compiles both
operations from upstream GET-SETF-EXPANSION. Newly compiled functions
use SX-SETF directly. For the older host only, defining
`cl-user::*lispect-legacy-host*` as true in the adapter also restores
the inherited NODE readers and prepares the original compound types in
the SBCL cross-compiler cache. Neither operation changes the target input.

The [IR1 call groups](../compiler/sbcl/arm64-ir1-inline.cl) are
compiled from the function bodies retained by the host image. The
adapter accepts fixed arity and the selected literal keyword shape.
It keeps recursive entries as calls. The [LOOP adapter](../compiler/sbcl/arm64-host-loop.cl)
uses the LOOP-STANDARD-EXPANSION already loaded at host entry 205.
The six selected host functions use closed conditional LOOP clauses.
Helper expanders come from the cross-compiler's function information.
The MIT and Symbolics notices and permissions are in
[COPYING](../compiler/sbcl/COPYING). The [early dependencies](../compiler/sbcl/arm64-prereqs.lisp-expr)
include two functions that the LOOP expansion emits before seq.lisp's
target turn. Only those source spans are included in the host refresh.

[Direct source receipts](sbcl-arm64-receipts.tsv) list the entry used
and the exact host image digest. Host LOAD and target compilation are
separate roles. Count distinct paths in column two for source coverage.
Target receipts require the serial ordinal, the final object output path
and the elapsed-time line after TARGET-COMPILE-STEM returned. An OPEN
of a temporary file alone is insufficient. To regenerate them after the order
target, supply one image SHA-256 and log path per run in chronological
order. A successful recheck supersedes any previous route for the same
file. Retries and prefix cache hits do not add to this count.

```sh
make sbcl-arm64-receipts SBCL_ARM64_LOGS="$digest1 $log1 $digest2 $log2"
```

## Historical repository-wide inventory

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
| 移植済み | 30 |
| 部分移植 | 191 |
| Lispect固有実装 | 6 |
| 未移植 | 1,015 |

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
| Body parsing and target type forms | `make test-sbcl-unit-parse-body` or `make test-sbcl-unit-defbangtype` |
| Compiler information storage | `make test-sbcl-unit-packed-info`, `make test-sbcl-unit-globaldb`, `make test-sbcl-unit-info-store` or `make test-sbcl-unit-globaldb-forms` |
| Backquote template expansion | `make test-sbcl-unit-backq` |
| Constant form queries and macro expansion hooks | `make test-sbcl-unit-constantp` or `make test-sbcl-unit-macroexpand` |
| Early list checks, symbols and package mapping | `make test-sbcl-unit-primordial` or `make test-sbcl-unit-uncross` |
| Cold forms, diagnostics and saved slots | `make test-sbcl-unit-cold-init`, `make test-sbcl-unit-show` or `make test-sbcl-unit-load-form` |
| Cross-host conditions and helper functions | `make test-sbcl-unit-cross-condition` or `make test-sbcl-unit-cross-misc` |
| ARM64 register masks, primitive types and instruction constants | `make test-sbcl-unit-arm64-vm`, `make test-sbcl-unit-primitive-type` or `make test-sbcl-unit-arm64-immediate` |
| Compiler policies and VOP operand declarations | `make test-sbcl-unit-policy` or `make test-sbcl-unit-vop-operands` |
| VOP lifetimes, options and register plans | `make test-sbcl-unit-ref-ordering`, `make test-sbcl-unit-operand-parse`, `make test-sbcl-unit-meta-vmdef`, `make test-sbcl-unit-vop-records` or `make test-sbcl-unit-arm64-vop` |
| Sparse sets, templates and load restrictions | `make test-sbcl-unit-sset`, `make test-sbcl-unit-fun-info` or `make test-sbcl-unit-load-costs` |
| IR1 value and control edges, block splitting, deletion, constant branches | `make test-sbcl-unit-ir1-flow` or `make test-sbcl-unit-ir1-node` |
| IR2 split blocks, loop priority, label resolution and delayed constants | `make test-sbcl-unit-ir2-flow` |
| Static symbols, IR1 namespace cleanup, constant TN pool | `make test-sbcl-unit-static-syms`, `make test-sbcl-unit-ir1-namespace` or `make test-sbcl-unit-constant-tn` |
| ARM64 call locations, overflow and SC+OFFSET debug fields | `make test-sbcl-unit-arg-location` |
| Packed debug metadata and executable toplevel FASL encoding | `make test-sbcl-unit-debug-dump`, `make test-sbcl-unit-dump-code` and `make test-sbcl-unit-component` |
| SBCL FASL compatibility header and data-only object groups | `make test-sbcl-unit-fasl-header`, `make test-sbcl-unit-fop-stack` and `make test-sbcl-unit-literal-group` |
| FOP 17, cold entries, boxed header, serial and trailer resizing | `make test-sbcl-unit-code-fop`, `make test-sbcl-unit-code-stack` or `make test-sbcl-unit-component` |
| Jump table prefix, label relocation, fixup payloads and card table positions | `make test-sbcl-unit-code-fixups` and `make test-sbcl-unit-entry-segment` |
| Character representation, instruction selection, MOVE insertion | `make test-sbcl-unit-char-vop`, `make test-sbcl-unit-backend` or `make test-sbcl-unit-coerce-operands` |
| Literal pool loads and multiple return words | `make test-sbcl-unit-arm64-constant` and `make test-sbcl-unit-arm64-return` |
| Unknown values across edges, stack cleanup and ARM64 stack instructions | `make test-sbcl-unit-stack` and `make test-sbcl-unit-arm64-values` |
| Global variable kinds, inline policy bits and function lookup | `make test-sbcl-unit-global-var` and `make test-sbcl-unit-ir1-convert` |
| Toplevel form, lexical binding graph, QUOTE, PROGN, IF and joins | `make test-sbcl-unit-ir1-lambda` and `make test-sbcl-unit-ir1-convert` |
| One fixnum literal from IR1 conversion to ARM64 assembly using isolated host dependencies | `make test-sbcl-unit-component` |
| Copy propagation across writes, dead blocks, no-op moves, branch chains | `make test-sbcl-unit-copyprop` and `make test-sbcl-unit-ir2-opt` |
| Greedy register placement, stack overflow locations and SUB code generation | `make test-sbcl-unit-pack` and `make test-sbcl-unit-pack-vop` |
| Lifetime propagation, live-through conflicts, splitting and alias merging | `make test-sbcl-unit-life` |
| TN costs, alias liveness and constant ordering | `make test-sbcl-unit-represent` and `make test-sbcl-unit-constant-tn` |
| Inherited IR1 accessors, specialized vector printing and #A input | `make test-sbcl-unit-ir1-accessors` or `make test-sbcl-unit-print-vector` |
| Entry metadata, frame, header patching and final assembly trailer | `make test-sbcl-unit-entry`, `make test-sbcl-unit-arm64-entry` or `make test-sbcl-unit-entry-segment` |
| ARM64 IF targets, compare instructions and return words | `make test-sbcl-unit-ir2-branch` |
| LTN first pass, receiver list, block labels and IR2 numbering | `make test-sbcl-unit-block-walk` |
| Fixed, standard and unboxed return conventions | `make test-sbcl-unit-return-info` |
| Tagged VOP selection, residual graph and GTN captures | `make test-sbcl-unit-select-tagging`, `make test-sbcl-unit-tag-net` or `make test-sbcl-unit-gtn` |
| Lexical environments, entry reachability, DFO, dominators and loops | `make test-sbcl-unit-ir1-functional` and `make test-sbcl-unit-dfo` |
| LTN policies, optional results and tagged alternatives | `make test-sbcl-unit-ltn-select` |
| Allocated NEG template from IR1 combination to ARM64 bytes | `make test-sbcl-unit-ir2-call` |
| IR2 result movement, template arguments, ARM64 MOVE instructions | `make test-sbcl-unit-ir2tran`, `make test-sbcl-unit-ir2-template` or `make test-sbcl-unit-arm64-move` |
| Label use, section splicing and IR2 block emission | `make test-sbcl-unit-section`, `make test-sbcl-unit-label-branch` or `make test-sbcl-unit-codegen` |
| Chooser shrinking, delayed patches and segment compaction | `make test-sbcl-unit-segment` or `make test-sbcl-unit-assembly-trailer` |
| ARM64 register formats and segment emission | `make test-sbcl-unit-arm64-register`, `make test-sbcl-unit-assem` or `make test-sbcl-unit-arm64-format` |
| TN references, temporary encoding, targeting and VOP list updates | `make test-sbcl-unit-tn` or `make test-sbcl-unit-ir2-block` |
| VOP queries and backend table construction | `make test-sbcl-unit-vop-existsp` or `make test-sbcl-unit-backend` |
| ARM64 widths and modular arithmetic | `make test-sbcl-unit-early-vm` or `make test-sbcl-unit-cross-modular` |
| Signed limb shifts, cross-byte specifiers and bit vector operations | `make test-sbcl-unit-bignum-bits`, `make test-sbcl-unit-cross-byte` or `make test-sbcl-unit-bit-bash` |
| Cross-host byte I/O | `make test-sbcl-unit-cross-io` |
| MT19937 state initialization and structure layout | `make test-sbcl-unit-random-state` or `make test-sbcl-unit-random-layout` |
| Random samples and chunk ordering | `make test-sbcl-unit-random-integer` or `make test-sbcl-unit-random-float` |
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
| `generic/late-objdef.lisp`, `generic/pinned-objects.lisp`, `gencgc.c` | [GC dispatch tables](../compiler/sbcl/gc-tables.lisp) from `--gc-tables SRC`. [Explicit pins](../runtime/sbcl/pinning.lisp) keep a backing allocation while scanning only the pinned objects. A retained allocation can exceed the size of the pinned payload. The word-model test does not exercise a live collector. |
| `type-class.lisp`, `generic/vm-type.lisp` | [Numeric aspects and union membership](../compiler/sbcl/type-class.lisp), [integer representation and array type grouping](../compiler/sbcl/vm-type.lisp). The cold type parser and type interning are still partial. |
| `generic/{objdef,vm-macs,vm-ir2tran}.lisp` | [Primitive objects](../compiler/sbcl/primitive-object-port.lisp) from `--primitive-objects SRC` feed [IR2 slot access](../compiler/sbcl/vm-ir2tran.lisp) and [allocation](../compiler/sbcl/vm-allocation-api.lisp). [Vector operations](../compiler/sbcl/arm64-vector-api.lisp) use `--arm64-array SRC`. |
| `generic/{interr,type-error,layout-ids}.lisp` | [Internal errors](../compiler/sbcl/arm64-error-port.lisp) from `--arm64-errors SRC` supply BRK operands. [Layout numbering](../compiler/sbcl/layout-ids.lisp) from `--layout-ids SRC` keeps signed popular IDs separate from the general and condition counters. |
| `generic/type-vops.lisp`, `type-vop-macros.lisp`, `arm64/type-vops.lisp` | [Lispect converter](../compiler/sbcl/arm64-type-port.lisp) with `--arm64-types SRC` resolves 67 target predicates and the [SAETP table](../compiler/sbcl/vm-array.lisp). [ARM64 tests](../compiler/sbcl/arm64-types.lisp) distinguish immediate values, pointer families and guarded header loads. The [bit-branch chooser](../compiler/sbcl/arm64-test-branch.lisp) uses a short form when the label fits. |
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

The [ARM64 entry adapter](../compiler/sbcl/arm64-entry-abi.lisp) currently
accepts closed functions with no parameters and one immediate fixnum
result. The component probe starts with a literal, runs the ported
compiler passes, writes a FASL group, verifies its complete executable leaf, calls it with a
two-word control frame, then converts X10 to a Lispect value. Its type
table and host callbacks are isolated test dependencies. The live image
still needs a direct COMPILE and FUNCALL check after a future rebuild.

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

## Source host reductions

The source host leaves compiler packages, policies and definitions to
SB-COLD. Commit 18a0da5 excluded this mode when installing integer
reductions. Its commit message gives no specific failing example. The
host already shared generated code and dispatched simple operand calls
directly. The restriction applied to the optional reduction plan.

A host reduction bypasses the compiled function body. During bootstrap
the target can introduce macros, functions, symbol macros and special
variables. Matching operator spellings alone would be insufficient.
[ur-host-tally](../compiler/sbcl/reduction.lisp) accepts a single
lexical counter in a closed one-argument function. Its only update is
`(when (< residue literal) (incf counter))`. The residue uses the index
or its product with a nonnegative literal, and a constant MOD divisor
or low-bit mask with period at most 128. Existing interval and operand
checks still apply. Invocation rechecks dependencies, local names,
tracing, depth, step budget and the argument range 0 through 1000000.
A rejected call takes the original compiled body. Source hosts retain
the original outer iteration for mapped calls, without prefix sharing.
Product, vector, recursion and floating-point plans remain disabled.

The source host now handles up to four levels of ordinary calls in
[dynamic operand fragments](../compiler/sbcl/native.lisp). Conversion
must produce only call, constant and variable nodes. Each invocation
resolves operands left to right, projects primary argument values and
calls through the ordinary dispatcher with a fresh argument packet.
Exceptions and nonlocal exits suppress later operands.

Two host and target conflicts surfaced in real builds. Host OPTIMIZE
declarations need a private policy before the upstream SB-C policy
exists. Reader backquotes must also keep using the host expander after
the target defines SB-INT:QUASIQUOTE. Otherwise ACOND can emit a LET
binding whose variable is still a private comma form. Explicit target
macro calls continue to resolve normally. Both compatibility changes
are shared by the control and enabled runs.

From the repository root, use a pinned SBCL checkout under
`target/sbcl-port/sbcl` and a current ARM64 Lispect executable.

```sh
make cl-image
make bootstrap-sbcl SBCL_ARM64_SOURCE_HOST=1
```

For a paired stage 2 comparison, run
`python3 bench/sbcl/source-host.py --pairs 3`. The runner first uses
installed SBCL for a reference build and supplies its 36 Unicode files
to both hosts. Each trial uses a fresh clone, the same cold-reader
adapter and an unchanged upstream make-host-1.sh. The control adds
`--no-host-reductions` to the same binary. It retains policy handling,
the host reader and the existing flat call dispatcher. The runner
alternates order, compares relative host FASL paths and content hashes,
and reports failure even if both builds stop at the same checkpoint.
Only the host stage is timed. See each trial log for native components,
dynamic sites, code emission requests and executed tally calls.

The [host speed comparison](../bench/sbcl/README.md#source-host-dispatch-and-fasl-replay)
covers the subsequent lookup, frame allocation and dispatch changes.
The checkpoint below used the earlier two-level dispatcher.

### Measured source host checkpoint (2026-12-28)

The [six stage 2 samples](../bench/sbcl/source-host.tsv) used macOS
27.3.1 ARM64, SBCL 2.6.11 at deb779f4c2a8997a4d7aae4882e95cb90a718215,
and one patched 0f1cc6e image (SHA-256
`091770ddcfe9105ec324932cf9ad241cd1ff7b18da6be6fc5de896e0943415b9`).
All six compiled and loaded 83 files with identical relative paths and
SHA-256 hashes. The same 202 warnings occurred in the same order.
Compilation of `src/code/force-delayed-defbangstructs.lisp` reported
uncertain CROSS-TYPEP results for PACKAGE, then COMPILE-FILE returned
a true failure flag. All six runs exited 1. No Genesis headers or
runnable core were demonstrated by these runs.

| Through the stopping point | Control | Enabled |
|---|---:|---:|
| Median wall seconds | 185.116 | 204.863 |
| Dynamic operand sites compiled | 2,293 | 1,413 |
| Code emission requests | 2,690 | 2,648 |
| Native components | 47,848 | 46,968 |
| Nested sites dispatched directly | 0 | 880 |
| Periodic tally invocations | 0 | 0 |

The enabled median was 10.7% longer. The last pair went in the
opposite direction. Other verification jobs ran concurrently, and
GC time varied from 49 to 63 seconds. The reduction in separately
compiled sites is repeatable. There is no demonstrated wall-time
speedup. The [focused fixture](../tests/cl-image/arm64-source-host.cl)
exercises the tally separately and checks fallbacks for observable
updates, overflow, special variables and an unsupported period.

A separate upstream `make.sh` run with the enabled image generated all
36 Unicode files locally using the repository UCD adapter. Against the
SBCL reference, 34 matched byte for byte. SBCL read the same data
(EQUALP) from block-ranges.lisp-expr and misc-properties.lisp-expr.
This run reached the same 83-file checkpoint with 887 nested sites
and zero tally calls. Its FASLs differ from the precomputed-UCD pilot
in generated symbol numbering (29 files). The six paired comparisons
above used raw hashes without normalizing symbols. A rebuild at 48de80e
with the same patches and reference Unicode data reproduced all 83
paired hashes and the failure. The broader test-cl-image run stopped
at the pre-existing FORMAT noninteger padding mismatch. Separate checks
also reproduced the EXPT underflow and signed-zero SXHASH mismatches
on the unmodified 0f1cc6e image.

### Resolving PACKAGE during delayed DEFSTRUCT processing

At the pinned SBCL revision, `src/cold/build-order.lisp-expr` puts
`force-delayed-defbangstructs` before `fixup-type` and `package`.
`src/code/type-init.lisp` deliberately excludes PACKAGE from
`!precompute-types`. A target UNKNOWN-TYPE is therefore expected here.
For forward references, `src/code/cross-type.lisp` checks CL:FIND-CLASS
and CL:SUBTYPEP against the host INSTANCE type before using CL:TYPEP.
`src/code/cross-misc.lisp` defines INSTANCE as
`(or (and structure-object (not target-num)) package)`.

With the same first 83 host FASLs, CL:FIND-CLASS succeeded and
`(typep *package* 'instance)` was true, but SUBTYPEP returned NIL, NIL.
Lispect's compound structure reasoning only accepted structure types as
the left operand. [SUBTYPEP](../compiler/cl-functions.lisp) now also
recognizes a named type appearing directly in an OR after DEFTYPE
expansion. Symbol identity matters. A failed membership test leaves
the remaining subtype rules in control.

The [regression fixture](../tests/cl-image/structure-class-instance.cl)
exercises the host alias, a class designator, an unrelated union, a
same-name symbol from another package and a negated occurrence. It runs
under SBCL and both Lispect modes. Replaying the 83 FASLs now gives
SUBTYPEP values T, T. CROSS-TYPEP gives NIL, T for NIL and T, and
T, T for an actual package, while the target specifier is still unknown.
An intentionally undefined type still produced CROSS-TYPEP uncertainty
and CROSS-TYPE-GIVING-UP in a separate diagnostic.

On 2026-12-28 the patched ARM64 image (SHA-256
`c2799b9abf72b197cb5046364567761b2d91bdbec64d5e2367180a299ba4b666`)
ran both `make bootstrap-sbcl SBCL_ARM64_SOURCE_HOST=1` with locally
generated Unicode data and a fresh `make-host-1.sh` with reference
Unicode data. In each run the first 83 FASLs matched the corresponding
pre-fix run byte for byte. Both runs compiled and loaded
`force-delayed-defbangstructs`, `fixup-type` and `package` without
warnings. No warning or COMPILE-FILE failure handling changed.

Both runs loaded 102 host FASLs through `disassem`, then stopped with
`node index out of range` compiling `src/compiler/assem.lisp`.
Replaying those 102 FASLs reproduced the error with both host binaries.
The last top-level reader position logged in a separate diagnostic was
byte 77562 (line 1631, `#-x86-64`). The cause of that error remains
unresolved. Stage 2 remains incomplete.

### Selecting host code for assembler functions

The form at byte 77562 defines the ARM64 identity function
`perform-operand-lowering`. A diagnostic image traced the invalid
access to `po-present?` reading field 1 of a missing policy. The
upstream definition of `SB-C::*BACKEND-SC-NUMBERS*` had made
`sx-function-unit` select a leaf calling convention that requires
Lispect's own installed SBCL backend. The source host leaves that
backend uninstalled, and the target owns the variable.

[The compiler](../compiler/sbcl/compiler.lisp) now keeps identity and
literal functions on the ordinary native path in source-host mode.
The choice precedes code emission. Backend errors still propagate.
The [fixture](../tests/cl-image/arm64-source-host.cl) installs a target
storage class table before defining both shapes. Run it with
`target/arm64/lispect-cl --sbcl-source-host --require-true tests/cl-image/arm64-source-host.cl`.
The policy and ARM64 entry unit probes use the image handle rules
and select only their required helpers.

The clean build with image SHA-256
`9a2a6827f82c51085445f52cd9d803948b88be66eaf95c618b3ef06a3b84be8c`
matched all 36 Unicode outputs and the first 102 host FASLs from
the preceding clean build byte for byte, then compiled and loaded
`src/compiler/assem.lisp`.

### Source-host cross compilation

The clean source-host build completed stages 1–3. It compiled all
208 host entries, ran the three upstream before-XC tests, generated
the Genesis headers and built the ARM64 runtime. Six undefined-function
style warnings remained visible. The first stage 4 attempt, before
adding the host setup below, emitted the assembly master and failed on
an unknown block attribute while compiling `show.lisp`.

With `SBCL_ARM64_SOURCE_HOST=1`, [the setup script](../tools/sbcl-xc-setup.sh)
checks the pinned host script digest and inserts one LOAD in the private
clone's `make-host-2.lisp`. It runs inside the upstream compilation unit
before `compile-cold-sbcl.lisp`. SBCL still owns the target sources,
failure checks and publication of each object.

* The block attribute macros use SYMBOLICATE. Expanding a deferred place
  in CL-USER could intern an attribute such as REOPTIMIZE in the wrong
  package. The host place adapter obtains the original SETF expansion
  in the defining package.
* Selected IR1 helper and translator calls are expanded in their host
  callers. This keeps the conversion of `show.lisp` and `defsetfs.lisp`
  within the image's existing stack limits. The saved-image type cache
  and LOOP repairs are excluded from this fresh build.
* During `early-extensions.lisp`, recursive graph traversal exhausted
  the depth bound in FIND-INITIAL-DFO-AUX. The host walk adapter moves
  pending successors and epilogues to explicit stacks. It validates the
  original function shapes before compiling the replacements.

The separate verification tree reloaded the clean host outputs and
used the new host setup. Both test trees emitted the same first 23
object payloads after excluding the version headers and source file
timestamps. The walk adaptation was applied at a saved read checkpoint
in the verification tree and then added to the setup for future runs.
See [retrying the source host](sbcl-retry.md) for checkpoint semantics.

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

### Integer, random and cross-host functions

The Darwin ARM64 target has 63 signed fixnum bits and 62 positive
fixnum bits. The converter and the checked-in %LDB definition use the
latter for the fast extraction limit. The bignum routines read across
Lispect's 29-bit limbs with sign extension. The bit-vector routines
operate on bounded 64-bit words and handle overlapping REPLACE ranges.

RANDOM-STATE has one read-only slot containing a mutable 627-element
UB32 vector. MAKE-RANDOM-STATE copies the vector, while COPY-STRUCTURE
shares it. The MT19937 port uses the first three words for the twist
constants and cursor. The remaining 624 words hold the generator state.
The focused references use SBCL 2.6.11, including the two samples across
the first state update, integer bounds through 162 bits, and single and
double float result bits. The tests use isolated vector operations.
Fresh seeds use eight OS words via the existing Darwin entropy input.
If that input fails, the current port signals an error. SBCL's time and
process ID fallback remains unported.

The cross-byte port includes the two compiler macros and both five-value
SETF expansions. The modular operations use the ARM64 versions declared in
arith.lisp. The cross-host stream unit checks lexical byte-reader expansion
and little-endian byte output. Live package registration, compiler hooks,
the image heap, FASL persistence and bootstrap stages have not been tested
with this source revision. The module totals count source coverage only.

### Cold forms and macro expansion

The backquote port distinguishes ordinary, destructive and non-destructive
commas. It preserves dotted tails, folds a literal suffix and translates
the remaining template into forms for the native compiler. The image
registers the two-slot COMMA layout. Its loader checks the saved field
names and the comma kind. The existing FASL graph still carries references
to the expression, including references shared with other constants.

The constant probe uses a subset of SBCL's FOLDABLE attributes. For
example, SBCL 2.6.11 recognizes `(+ 1 2)` as constant, rejects a call that
signals division by zero and preserves both values of `(floor 7 3)`.
The image fixture now checks both positive and negative cases.
The macro hook and constant units use small test dispatchers. They do
not exercise the whole compiler. The isolated /SHOW, saved-slot and
cold-form checks do not reconfirm the stage 4 checkpoint.
