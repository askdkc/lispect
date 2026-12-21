# Stateful Common Lisp on Lispect

Build with `make cl-image` on Apple silicon. Run the local acceptance tests
with `make test-cl-image`. The implementation uses the Lispect compiler's
reader utilities and a private [generational heap](sbcl-port.md#heap-and-object-layout)
for the live image. The executable runs without an installed
Common Lisp. It uses system tools for byte input, path and file information.

```sh
target/arm64/lispect-cl tests/cl-image/start.cl
target/arm64/lispect-cl '--eval=(defvar *count* 2)' '--eval=(incf *count* 5)'
target/arm64/lispect-cl '--eval=(handler-case (/ 1 0) (division-by-zero () :caught))'
```

The file runs first. Each `--eval=FORM` then uses the same globals, packages,
macros and function cells. Example output for the second command is
`*COUNT*` then `7`. Exit status is nonzero on an uncaught error. Use
`--require-true` to also fail when the last form in the entry file returns
NIL. `--trace` reports file activity on stderr. `--continue-load` collects
top-level errors for diagnosis and still sets a failing exit status.

The [SBCL port](sbcl-port.md) supplies the external symbol table, native
definitions and an additional dynamic library. Its program converter can
compile selected closed programs ahead of time. See [the measurements](../bench/sbcl/README.md)
for differences between that path and this evaluator.

## Execution model

* [Image state](../compiler/cl-state.lisp) holds the symbol, function and
  macro environments, current dynamic bindings, classes, read labels and
  pending transfers of control. Lexical closures share variable cells.
* [Reader](../compiler/cl-reader.lisp) processes top-level forms in order.
  Package changes affect later reads. It supports feature expressions,
  quoted and escaped symbols, nested comments, dotted lists, vector and
  array literals, radices, characters, complex numbers and read-time
  evaluation. Read-time evaluation can run code. Use trusted source files.
* [Evaluation](../compiler/cl-eval.lisp) and [control flow](../compiler/cl-control.lisp)
  handle value packets, lexical and dynamic calls, macros, iteration,
  conditions, cleanups, blocks and jumps. The interpreter shares its
  [numeric operations](../compiler/cl-math.lisp) with the compiled helpers.
* [Files](../compiler/cl-files.lisp) bind the load and compile pathnames,
  save the active package, restore bindings and manage the image's code
  store. The [in-process compiler](sbcl-port.md#in-process-compiler)
  generates ARM64 code for supported lambda expressions. `compile-file`
  stores compiled definitions and resolved forms under an in-memory
  `.lpc` pathname. `load` installs those definitions and evaluates the
  remaining forms. For standalone ARM64 builds of the supported static
  subset, use [the dialect compiler](dialects.md).
* [Object definitions](../compiler/cl-objects.lisp), [symbols](../compiler/cl-symbols.lisp),
  [built-ins](../compiler/cl-functions.lisp), [array data](../compiler/cl-data.lisp),
  [sequences](../compiler/cl-sequences.lisp) and [formatted output](../compiler/cl-format.lisp)
  implement additional parts of the language. The formatter caches parsed
  control strings. Sequence operations include range-aware search,
  substitution, stable sorting, merging and array resizing. Hash tables grow as entries are added. Binary input
  passes through `od` with a modified UTF-8 encoding of the null character
  because native Lispect strings reserve NUL.

## Limits

The image has partial support for the ANSI language. It does not implement
all the compilation phases, reader customization, declaration checking,
package conflicts, CLOS dispatch and method combination, condition and
restart semantics, cyclic data, specialized arrays, floating-point behavior,
stream types or format directives. Some definitions are retained as
metadata. Specialized arrays may use ordinary vectors and displaced
storage may be copied. The image uses a process-local file overlay for writes.
`delete-file` is confined to overlay files and in-memory compiled artifacts.

Evaluation has resource limits. An explicit `eval` has a 50,000-step
budget, while each loaded top-level form has a separate 100,000,000-step budget. A step
can execute more than one primitive operation. A budget failure counts
as an error and may be caught by a handler. Other limits include nesting
depth and the size of materialized sequences. These limits do not form
a sandbox. The results of the [upstream regression suite](../bench/sbcl/README.md)
are the primary compatibility measurement.
