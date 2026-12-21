# Native Common Lisp and Emacs Lisp scripts

Build this checkout with `make bootstrap` on an Apple silicon Mac. The
[Common Lisp](../examples/squares.cl) and [Emacs Lisp](../examples/squares.el)
examples are ordinary source files. Top-level expressions run in source
order. Use an explicit output function to display results.

```sh
target/arm64/lispect run examples/squares.cl
target/arm64/lispect build examples/squares.el -o target/squares
target/squares
target/arm64/lispect translate examples/squares.el > target/translated.lisp
target/arm64/lispect run target/translated.lisp
printf '%s\n' '(defun square (x) (* x x)) (princ (square 6))' |
  target/arm64/lispect run --lang common-lisp -
```

The first three executions print `(36 9223372037000250000)`. The last
prints `36`. A file of definitions alone has no visible output.

| Input | Selection |
| --- | --- |
| Common Lisp | `.cl`, `--lang common-lisp` or `--lang cl` |
| Emacs Lisp | `.el`, `--lang elisp` or `--lang emacs-lisp` |
| Lispect | Other suffixes including `.lisp`, or `--lang lispect` |

An explicit language wins. Place the option before the filename for
`run`. Use `-` for standard input. The dialects support `check`, `translate`,
`build`, `run` and `emit-c`. The Apple silicon default emits ARM64 directly.
`translate` writes standalone Lispect source to stdout, including only the
helpers it uses. `check` validates the translation, names and call arities.
Dynamic operand types and format directives are checked during execution.
The verifier and shared-library interface are unavailable for these inputs.

## Supported subset

* Use ASCII identifiers, UTF-8 strings, semicolon comments, signed decimal
  integers, `t`, `nil`, quoted symbols and proper lists. Common Lisp folds
  unescaped ASCII symbol names and backslash quotes the next character in
  strings. Emacs Lisp preserves case and supports `\n`, `\r`, `\t`, `\"`, `\\`.
* Define fixed-arity functions with `defun`, optionally with a docstring.
  Direct calls can be recursive. `funcall` and single-list `mapcar` take a
  literal lambda or a named function such as `#'square`. The lambda can
  capture and update local bindings. Function names and variables are separate.
* Use `let`, `let*`, `setq`, `progn`, `if`, `cond`, `when`, `unless`, `dotimes`,
  `dolist`, `and`, `or`, `not` and `null`. Only nil is false. Ordinary locals
  are lexical. An initialized top-level `defvar` declares a dynamically
  bound variable. Each global and function may be defined once.
* `+`, `-`, `*`, `1+`, `1-`, `min`, `max`, `abs`, `zerop`, binary integer
  comparisons and `expt` with a nonnegative i64 exponent support large
  integers. Binary `/` and `mod` take signed 64-bit inputs. Common Lisp
  division requires an exact integer result. Emacs Lisp truncates toward zero.
* Data operations include `cons`, `car`, `cdr`, `list`, `nth` with a nonnegative
  i64 index, two-list `append`, list `reverse`, and `length` on lists or UTF-8
  strings. Use `equal` for structural equality. `eq` compares pairs and
  strings by identity and symbols and integers by value. There is also
  `string=` for strings, `atom`, `consp`, `listp`, `symbolp`, `stringp`,
  `integerp` and `numberp`.
* Use `princ`, `prin1`, `print`, `terpri` and `format` for text output.
  `print` includes a leading newline and a trailing space in Common Lisp,
  or a trailing newline in Emacs Lisp. `princ` adds neither.

Common Lisp additionally supports `defparameter`, `incf` and `decf` on
variables, `rem`, `plusp`, `minusp`, `endp`, `first` and `rest`. Use
`(format t ...)` for stdout or `(format nil ...)` for a string.
Directives include `~A`, `~S`, `~D`, `~%` and `~~`.

Emacs Lisp additionally supports `while`, `%`, string `concat`,
`number-to-string`, `format` and `message`. The last writes to stderr.
Directives include `%s`, `%S`, `%d` and `%%`.

## Static inference and native compilation

Both frontends use the same [specialization pass](../compiler/dialect-types.lisp).
For example, inspect two calls to the same unannotated function.

```sh
target/arm64/lispect translate --lang common-lisp - <<'EOF'
(defun square (x) (* x x))
(princ (square 6))
(terpri)
(princ (square 3037000500))
EOF
```

The first call uses an `i64` function. The second retains the dynamic
implementation because its result exceeds the signed 64-bit maximum.
The compiler checks intermediate operations as well as the final result.
Generated specializations are internal to the closed program. Their
inferred argument bounds are **not enforced at runtime**. Recompile from
the original source when changing call arguments.

* The pass propagates integer intervals, booleans, integer list lengths
  and element ranges from callers through lexical bindings. It reuses a
  specialization when the abstract argument types and bounds match.
* A single local carry updated with addition, subtraction or list
  construction in a counted loop can become a typed `fold`. The pass
  bounds all partial sums, including the empty prefix. For an integer
  list, a pure unary `mapcar` can feed a `dolist` sum directly. When a
  counted loop builds a temporary list from nil for just one such
  reduction, a single fold can replace both traversals. Addition and
  subtraction of independent terms admit this change of order because
  the range check covers every prefix in either order.
* For a guarded recursive function of one nonnegative integer, the pass
  establishes result ranges for increasing input prefixes up to 128.
  Recursive calls must stay inside previously checked prefixes. The
  emitted code preserves the recursive function and lets the ARM64
  backend optimize eligible recurrences.
* The pass is conservative. Dynamic globals, unsupported side effects,
  unknown types, potential overflow or an exhausted analysis budget
  retain dynamic code. A program can contain both typed calls and
  [dynamic value operations](../compiler/dialect-runtime.lisp).
  This inference is separate from Lispect's theorem verifier.

See the [native comparison](../bench/dialects/README.md) for inputs,
timing boundaries and measurements on Apple silicon.

## Boundaries and implementation

For a separate experimental backend targeting the Emacs module API, see
[hosted Emacs Lisp](../bench/emacs/README.md). The following limits apply
to the standalone compiler.

This is a standalone script compiler. It does not load Emacs packages,
implement editor primitives, produce .eln modules or provide a Common Lisp
image. Unsupported features include user macros, reader extensions,
packages, CLOS, optional/rest parameters, arbitrary function values,
floating point, ratios, conditions, and general dynamic scope for Emacs
Lisp locals. The generated program shares Lispect's resource limits.
Dynamic values allocate memory and large arithmetic uses decimal digits.
Benchmark a workload before drawing speed conclusions.

The [frontends](../compiler/dialects.lisp) lower source expressions into
Lispect functions, branches and loops. The [helpers](../compiler/dialect-runtime.lisp)
implement dynamic values and operations. All three files are Lispect. Run
`make sync-dialects` after editing them to embed the changes in
`compiler/lispect.lisp`. Run `make bootstrap`, `make test-arm64` and `make test`
to check the compiler and its standalone executables. The translation
fingerprint in `tests/translation.sha256` tracks the compiler's C emission.
