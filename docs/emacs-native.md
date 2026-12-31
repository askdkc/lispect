# Direct Emacs compilation units

This experimental compiler supports an audited Apple silicon layout for
GNU Emacs 31.1.90 on Darwin 27.2.0 and 27.3.0. It runs the selected
executable with `-Q --batch` and
reads its native compilation ABI hash. It checks the Emacs version, target
triple, fixnum limit, native compilation availability, normalized build flags
and a SHA-256 digest of the ordered primitive names and arities.
The Emacs 31.1.90 D-Bus build registers six more primitives between
`thread-yield` and `kqueue-valid-p`. Lispect recognizes both complete tables
and adjusts only the slots following that insertion. Unknown tables still
fail the ABI check. Installation prefixes can differ. Local builds returned `329cd220`,
`3a589975` and `50322fb1`. Each needs its own compilation unit.

```sh
make emacs-module
target/arm64/lispect-emacs abi
target/arm64/lispect-emacs abi --emacs=emacs-lispect
target/arm64/lispect-emacs eln-strict tests/emacs-native.el target/sample.eln --emacs=emacs-lispect
```

Use a trusted executable. The default is `emacs` on PATH. The probe rejects
unknown profiles before code generation. A new layout still needs a review
of the helper slots, object representation and exported symbols. A matching
profile cannot detect every local patch. Keep the generated units outside
other builds' native caches. The [dynamic module](../bench/emacs/README.md)
target remains available. See the [compatibility checks](../bench/compat/README.md)
for loading and registration tests.

## Try the editor commands

```sh
export EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
emacs -Q --batch --eval '(progn (require (quote comp)) (princ comp-abi-hash))'
make test-emacs-editor
emacs -Q -l "$PWD/target/emacs/editor/commands.eln"
```

This last command starts a separate session with nine replacement
definitions. It leaves user startup files and the installed Emacs
unchanged. Exit that session to discard the changes. The command set
covers navigation, horizontal whitespace deletion, counting, and
replacement. See the [Cocoa measurements](../bench/emacs/native/README.md)
for which operations actually benefited.

## Compile a library

```sh
make emacs-module
target/arm64/lispect-emacs eln-strict "$EMACS_SOURCE/lisp/emacs-lisp/range.el" target/range.eln
emacs -Q --batch --eval '(progn (load (expand-file-name "target/range.eln") nil t t) (prin1 (range-length (quote ((2 . 5) 9 (11 . 13))))))'
```

The result is 8. Use only trusted sources. Loading a compilation unit runs
its initialization code and can replace existing commands. For a source
that uses simple template macros from a required library, pass
`--deps=DIR` after the output path. The compiler reads direct sibling
dependencies from that directory and does not execute their macros during
compilation. Keep the dependencies consistent with the loaded libraries.

* `eln` writes a mixed native unit. Unsupported top-level forms are
  evaluated by the host on load. Functions can retain their original
  definitions when a run-time guard fails.
* `eln-strict` rejects any form that would require that fallback and
  signals on failed load guards. Native code can still call Lisp
  functions, Emacs primitives and the host's exception machinery.
* `emit-eln` prints the C intermediate representation. `report-eln`
  prints rejected direct defuns and the same summary as `eln`.
  Use the manifest to distinguish a generated file from native coverage.
  An empty or host-only unit has no native functions.

## Short-lived cons cells

The Lispect ELN frontend can return the selected field of a fresh
`cons` directly. Both arguments still run once, left to right. A lexical
pair used only through `car` and `cdr` (including the safe variants)
in a supported expression can occupy two ordinary Lisp value slots.
A local list built by prepending in a `while` loop can become a count
when its only final use is `length`. The compiler checks each assignment,
keeps quit polling and evaluates discarded element expressions for
errors. The generated code keeps a separate branch for special bindings.

These checks apply to a small expression grammar. A pair returned from
the function, stored under an alias, captured or mutated still uses the
ordinary allocation path. The compiler never exposes a stack address as
a Lisp object. See the [allocation probes](../bench/emacs/core/README.md#automatic-and-forced-collection)
for the bounds of the measurement.

## Incremental tree builds

Run `make emacs-tree EMACS_FORMAT=eln EMACS_SOURCE=/path/to/emacs`.
Set `EMACS_TARGET=emacs-lispect` for the Lispect app. Use a separate
`EMACS_OUT` directory for each target. This build uses Python 3 for
scheduling and calls the Lispect frontend in batches of up to 16 files
per worker. Each batch probes the target once. Each file has its own
compiler state and an independent native image. Lower `EMACS_JOBS` to
reduce peak memory on smaller machines.

Keep the source tree and build environment stable during the run. Use
a trusted, private output directory with a single writer. The driver
checks the compiler, target ABI, Clang configuration and output digests.
Changing a sibling `.el` file invalidates the directory because local
`require` forms can import macro and structure definitions. Use
`EMACS_INCREMENTAL=0` to force a rebuild after external SDK or toolchain
changes.

After deletion, rename or conversion to bytecode, the next successful
build removes an obsolete ELN only if its previous `manifest.tsv` row
matches `.eln-build.json` and its digest still matches. A companion log
also needs its own matching digest. Older caches lack log digests, so
those logs stay in place. The driver stages batches before publication
and rolls back file replacements on publication errors. This does not
provide crash recovery. Only consume `manifest.tsv` after a successful
run. Run `make test-emacs-tree` to check isolation, invalidation, removal
and recovery.

## Implementation

[emacs-native.lisp](../compiler/emacs-native.lisp) and the shared
[frontend](../compiler/emacs-module.lisp) are written in Lispect. The
[ARM64 backend](../compiler/emacs-eln-arm64.lisp) and [Mach-O writer](../compiler/emacs-macho.lisp)
emit each ELN directly. The diagnostic `emit-eln` command retains a C
rendering. The standalone build uses the newly linked editor for the ABI probe.
Both benchmarking paths use Emacs as the host.

The generated entry points receive tagged Lisp objects. The Emacs ELN
loader checks the ABI, provides its primitive relocation table and roots
the constant vector and lambda references. Compiled calls use arity-specific
entries. Direct reads of cons cells, strings and plain vectors check the
tags first. Allocation, most mutation, errors, dynamic bindings, GC and
quit handling stay with Emacs. Large numbers, markers, and type errors
go through the original numeric primitives when fast-path guards fail.

The [dialect inference engine](../compiler/dialect-types.lisp) propagates
bounds through pure scalar expressions under explicit input guards. A
fast result must fit the signed Emacs fixnum range. Other optimizations
include guarded self-tail calls, comparison of ASCII prefixes without an
intermediate substring, and specialization of simple generic forwarding
methods when dispatch and method table identities still match.

Counter-only traversals can consume 32 matches at a time before finishing
in the original loop. Regex batching requires a nonempty first literal,
conservative syntax checks, ordinary lexical bindings and normal match
data. The strict word traversal checks field motion and the preloaded
implementation. After the first 32 words, the Darwin NS port can
count an ASCII suffix of 4,096 to 1,048,576 characters directly. The
compiler enables the buffer reader only for the port configuration, ABI
`d071bfd0` and its checked primitive table. It derives two bit masks from
the active syntax table on every invocation and checks that neither
scripts, categories nor boundary functions can split a run. Property
lookup and escape handling disable this path.

The [ARM64 loop](../compiler/emacs-eln-arm64.lisp) checks the current
buffer, embedded text, byte positions, gap and address arithmetic. It
counts transitions into word syntax across both sides of the gap. No
allocation or Emacs call occurs while the text pointer is live. Only a
completed scan can update the counter and point. Unsupported cases and
high unibyte values use the existing 256-word batches, smaller steps
and scalar tail. [Differential tests](../tests/emacs-word-count.el)
compare the result with one strict word motion per iteration.
[Editor tests](../tests/emacs-editor.el) compare boundaries, positions,
counts, match data and a redefined word primitive to the preloaded code.

## Limits

The ABI is private and version-specific. This is an experimental backend,
not a general Emacs distribution. The source reader, dynamic scope,
complex macro expansion, generalized places, pattern matching, full
Common Lisp loop syntax, nonlocal exits and declaration metadata remain
incomplete. Mixed units use Emacs evaluation for residual forms. Building
a file does not validate its complete behavior. The test suites cover a
small fraction of the source tree. The measurements do not establish
end-to-end keyboard latency, stability under arbitrary extensions, or
performance across other editor configurations.
