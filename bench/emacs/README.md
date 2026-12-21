# Hosted Emacs Lisp experiment on Apple silicon

For the newer direct ELN backend, see [runtime and editor measurements](native/README.md).
The results below describe the earlier dynamic module target.

The [compiler](../../compiler/emacs-module.lisp) runs as a Lispect program.
It emits C for the Emacs dynamic module ABI, then uses Apple Clang to
produce a Mach-O ARM64 dylib. The resulting module runs inside Emacs.
It is separate from the standalone `lispect build --lang elisp` target.
This backend is experimental. It does not implement the whole language.

## Reproduce

Use a trusted source tree, a matching native-comp Emacs and its
`emacs-module.h`. Set `EMACS_INCLUDE` to the directory containing that
header if the default location differs. Run from the Lispect root.

```sh
export EMACS_SOURCE="$HOME/temp/emacs/emacs-emacs-31.1.90"
export EMACS_INCLUDE="$HOME/Applications/Emacs.app/Contents/Resources/include"
make emacs-module
make test-emacs-module
target/arm64/lispect-emacs report "$EMACS_SOURCE/lisp/emacs-lisp/range.el"
target/arm64/lispect-emacs build "$EMACS_SOURCE/lisp/emacs-lisp/range.el" target/range.dylib "$EMACS_INCLUDE"
emacs -Q --batch --eval '(progn (module-load (expand-file-name "target/range.dylib")) (prin1 (range-length (list (cons 2 5) 9 (cons 11 13)))))'
make emacs-tree EMACS_OUT=target/emacs/final
make benchmark-emacs
target/arm64/lispect run bench/emacs/build.lisp "$PWD/target/emacs/timing" "$PWD/target/arm64/lispect-emacs" "$EMACS_INCLUDE"
cp "$EMACS_SOURCE/lisp/obarray.el" target/emacs/timing/
target/arm64/lispect-emacs mixed target/emacs/timing/obarray.el target/emacs/timing/obarray.dylib "$EMACS_INCLUDE"
target/arm64/lispect run bench/emacs/verify.lisp "$EMACS_SOURCE" "$PWD/target/emacs/timing"
```

* `report` lists direct defuns, code generation candidates, and the first
  rejection reason per unsupported body. `emit` prints the mixed C unit.
* `build` rejects a module if any top-level form requires host evaluation.
  It can still fail on load if a call resolves to a macro or special form,
  or a lexical binding names a special variable.
* `mixed` permits Emacs to evaluate residual forms and guarded definitions.
  It can produce a host-only module. Its output alone proves no coverage.
  Both build modes use Clang -O2 by default. The bulk target uses -O0
  and six jobs. It builds files individually without loading them.
* Loading any module runs its initializers and can redefine commands.
  Use a fresh batch process. Do not load the entire tree into an editor.
  The module may contain source text from the input. Observe the input
  project's license when distributing artifacts.

The generated functions have native branches, loops, lexical slots,
optional/rest argument handling, closures with shared binding cells,
interactive specs, and support for several non-local exits and buffer
operations. Emacs provides objects, garbage collection, literal reading,
symbol lookup, and calls to other functions through the module API.
The frontend supports a subset of backquote, macros and pcase. General
macro expansion, cl-loop, generalized places, dynamic scope, declarations,
reader syntax, file-local settings and load history have gaps. Special
variables and unsupported constructs can prevent a native definition from
being installed. File compilation alone does not establish equivalence.

## Source coverage

[Per-file manifest](coverage.tsv) for the provided GNU Emacs 31.1.90
tree. Its counts refer only to direct top-level forms recognized by this
reader. In particular, macros may define additional functions. The
standalone dialect checker originally accepted 18 of 2,329 paths.

| Source paths | Text inputs | Direct defuns | Native candidates | Host defuns | Other forms left to Emacs |
|---|---:|---:|---:|---:|---:|
| lisp | 1,591 | 45,960 | 42,473 | 3,487 | 46,837 |
| test | 693 | 1,696 | 1,378 | 318 | 9,898 |
| Other | 44 | 233 | 200 | 33 | 383 |
| Total | 2,328 | 47,889 | 44,051 | 3,838 | 57,118 |

The other path, `test/src/lread-resources/lazydoc.el`, starts with the
Emacs bytecode signature and contains NUL bytes. It was excluded from
the source compiler. All 2,328 text inputs produced a mixed module.
83 had no generated candidate at all. The 115 files with no statically
identified residual forms also passed a separate strict build. Three
of those had no forms. These are build counts, not successful load counts.

[Load checks](verified.tsv) covered eight selected modules. 80 of 85 direct
defuns were module functions after loading. The five remaining names are
recorded there. All 64 upstream ERT cases from the corresponding rot13,
cal-french, range, seq and obarray test suites passed with module assertions
enabled. Those suites include calls to Emacs code. The other modules have
not been validated as a drop-in Emacs distribution.

## Comparison with the standard native compiler

Apple M6, macOS 27.2.1, GNU Emacs 31.1.90, GCC/libgccjit 16.2.0,
Apple Clang 21.0.0. The [Lispect runner](compare.lisp) copies seven
unmodified source files and builds both formats. It checks the loaded
function via `native-comp-function-p` or `module-function-p`, then checks
the return value against the source. Each fresh Emacs process runs the
same native timing loop using `apply` with fixed arguments. One warm-up,
GC, then nine measured batches. The median per call includes the driver
loop and GC during the batch. Startup and compilation are excluded.
See [execution samples and values](results.tsv) for inputs and counts.

| Function | Standard .eln (ns) | Lispect module (ns) | Module / standard |
|---|---:|---:|---:|
| calendar-french-leap-year-p | 24.566 | 171.998 | 7.00 |
| calendar-french-trim-feast | 171.460 | 249.853 | 1.46 |
| calendar-mayan-long-count-from-absolute | 97.290 | 234.650 | 2.41 |
| nxml-namespace-name | 76.547 | 112.660 | 1.47 |
| seq--count-successive | 172.567 | 1,495.283 | 8.66 |
| rot13-string | 4,636.100 | 4,444.100 | 0.96 |
| comp-tests-pure-fibn-entry-f | 254.833 | 1,521.533 | 5.97 |
| range-length | 41.290 | 318.490 | 7.71 |

The standard native compiler was faster on seven of eight cases. The
rot13-string sample ranges overlap. These measurements do not isolate
the cost of crossing the Emacs API or predict whole-editor performance.

[Build timing](build.lisp) uses a fresh child process and a separate
artifact name per trial, rotating which tool runs first. One warm-up,
five measured trials per source. The standard build uses native-comp-speed
2. The Lispect build uses mixed mode with -O2. They perform different
amounts of compilation. [Raw build samples](build.tsv) include startup.

| File | Standard .eln (ms) | Lispect module (ms) |
|---|---:|---:|
| cal-french.el | 461.740 | 83.271 |
| cal-mayan.el | 986.284 | 100.343 |
| nxml-util.el | 293.776 | 55.503 |
| seq.el | 557.803 | 88.998 |
| rot13.el | 282.891 | 57.614 |
| comp-test-pure.el | 273.542 | 46.315 |
| range.el | 1,193.028 | 213.272 |
