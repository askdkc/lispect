# Lispect 0.10 language specification

Lispect is a statically typed Lisp. A file is one compilation unit. Sections 1–9 describe the first-order core and its optimized implementation. [Section 10](#10-managed-types-and-operations-in-02) adds typed closures, managed data and compiler I/O. The [verification rules](verification.md) are part of the specification.

The [Metal kernel language](metal.md) specifies `defkernel` modules, GPU types, effects, dispatch limits and proof obligations. These modules use a separate backend.

## 1. A complete program

```lisp
(defun clamp ((x i64) (lo i64) (hi i64)) i64
  (requires (<= lo hi))
  (ensures (and (<= lo result) (<= result hi)))
  (cond ((< x lo) lo)
        ((> x hi) hi)
        (else x)))

(defthm already-in-range ((x i64))
  (requires (and (>= x 0) (<= x 100)))
  (= (clamp x 0 100) x))

(print (clamp (arg-int-or 0 42) 0 100))
```

The program prints `100` for the argument `140`, `0` for `-20` and `42` for a missing or malformed argument. The compiler checks the bounds for every admissible triple of signed 64-bit integers. The theorem separately states that an in-range input is unchanged.

## 2. Reading and names

Source is UTF-8. A leading `#!` line is ignored for executable scripts. A semicolon outside a string starts a comment through the end of the line. Whitespace separates forms. Parentheses, semicolons, double quotes, single quotes, backquotes and commas delimit tokens. ASCII letters in atoms are folded to lowercase. String contents retain their case.

```text
file       ::= form*
form       ::= atom | string | '(' form* ')' | prefix form
prefix     ::= "'" | backquote | ","
atom       ::= decimal | identifier | operator | generated-name-template
decimal    ::= [+-]? [0-9]+
identifier ::= [A-Za-z_] [A-Za-z0-9_+*/!?<>=-]*
type       ::= i64 | bool | str | list | unit | node | data-name | (fn (type*) type)
parameter  ::= '(' identifier type ')'
signature  ::= '(' parameter* ')'
```

Operators include the punctuation tokens in section 6. `#:name` denotes a fresh name inside a macro template. The reader reserves `@` in atoms for expansion. `true`, `false`, `nil` and `result` cannot be bound by the programmer. `result` exists only in postconditions. Built-in operations and special forms are reserved. The standalone compiler permits a user function named `size` for compatibility with older list programs. It takes precedence over the node primitive.

A file first declares every named definition, then checks bodies. Functions can call later functions. Functions, macros and theorems must have distinct names. In expression position, an atom refers to a value binding and a list head selects a form, function or macro. This distinction allows `(let ((length 4)) (+ length (length xs)))`. Scope is lexical, with immutable bindings and nearest-binding lookup.

## 3. Types and data

| Type | Values | Example |
| --- | --- | --- |
| `i64` | Signed two's-complement integer in [−2⁶³, 2⁶³ − 1] | `-17` |
| `bool` | Exactly `true` and `false` | `(< x 4)` |
| `str` | Immutable UTF-8 text excluding NUL | `"検証"` |
| `list` | Immutable, finite, singly linked sequence of `i64` values | `'(2 3 5)` |
| `unit` | Single value returned by effects and empty sequencing | `(progn)` |

There is no implicit truthiness, numeric promotion or implicit conversion. `nil` and `()` denote the empty list. `false` is distinct from `nil`. String escapes are `\"`, `\\`, `\n`, `\r` and `\t`. Literal newlines inside a string are permitted. Decimal literals outside the signed range are syntax errors.

### Closed algebraic data types

Declare a type with one or more constructors. Each constructor has a
fixed number of fields. A field can be an `i64`, `bool`, `str` or another
declared data type. Type names are nominal. Forward and recursive references
are allowed. Constructors are unique across the compilation unit.

```lisp
(defdata expression (literal i64) (sum expression expression))
(defun evaluate ((e expression)) i64
  (match e
    ((literal n) n)
    ((sum a b) (+ (evaluate a) (evaluate b)))))
(print (evaluate (sum (literal 40) (literal 2))))
```

`match` evaluates its input once. Write one flat pattern per constructor,
including parentheses for nullary constructors. Use `_` for an unused field.
Pattern bindings are local to their arm. Each arm must have the same result
type. The checker rejects unknown, missing and duplicate cases before code
generation. Adding a constructor therefore requires updating every match.
Use another match inside a branch to inspect a nested value.

When all constructors are nullary the compiler uses integer tags, with
no managed allocation for the value. Payload types lower to managed nodes
after type checking. Integer fields use decimal leaves. The representation
is internal. A raw integer or node cannot satisfy a nominal parameter.
The existing core checker still checks the expansion. Verification of
general recursive data invariants is outside this feature.

Run `tools/lispect --json describe examples/data.lisp` for the declarations,
field types, source lines and function signatures. Use `translate --infer`
to inspect the lowered core program. The [example](../examples/data.lisp)
uses both an instruction enum and a recursive tree.

## 4. Definitions and execution

The following grammar uses brackets for optional syntax and `+` for one or more occurrences. A body evaluates its forms in order and returns the last value.

```text
data     ::= (defdata data-name (constructor field-type*)+)
function ::= (defun name '(' (identifier | parameter)* ')' [type] clause* expression+)
clause   ::= (requires boolean) | (ensures boolean) | (decreases integer) | (emits string)
theorem  ::= (defthm name signature [(requires boolean)] boolean)
macro    ::= (defmacro name (parameter-name* [&rest name]) backquoted-template)
rewrite  ::= (defrewrite name operation term)
```

In source files and `eval`, a `defun` may mix bare parameters with typed pairs and omit its return type. The compiler uses the body, contracts and calls to infer one concrete signature per definition across the file. Conflicting calls and unresolved signatures, including unused generic functions, fail the build. Use `translate --infer FILE` to inspect the annotated program. The [REPL](../GUIDE.md#interactive-work) can specialize generic functions separately for each use. Recursive calls share the signature of the enclosing function. Lambda parameters and results still need explicit types.

Parameters are unique within a signature. Locals infer their types from initializers. Calls have fixed arity and evaluate arguments once from left to right before entry. A function body must match its return type. Every clause is optional and may appear once, before the first body expression.

Top-level expressions run in file order after the entire file passes its front end and any required verification. There is no implicit call to `main`. A script discards top-level values. Use `print` for output. The REPL and `eval` also display each non-unit top-level result. A definition alone performs no user I/O.

### Contracts and theorems

* `requires` is checked on entry against the parameters. Omission means `true`.
* `ensures` is checked on return against the original parameters and `result`.
* `decreases` is a proof-only signed integer measure. Each reachable recursive call must have a nonnegative and strictly smaller measure. The original measure must also be nonnegative.
* `emits` specifies the exact suffix a successful function appends to the abstract stdout transcript. The verifier evaluates its expression at return, in the parameter and `result` environment. This proof-only clause adds no runtime I/O.
* `defthm` binds its parameters universally in the claim, under the optional domain restriction. Claims are checked independently. A theorem cannot serve as an unchecked assumption.
* `requires`, `ensures`, `emits`, `decreases` and `invariant` are read-only. Graph observations and string conversions are permitted, with proof obligations for any partial reads. They can use bindings, constants, conditionals, sequencing, total arithmetic, equality, predicates, `length` and `endp`. Postconditions can apply callbacks with `funcall`. Otherwise they cannot use calls, folds, `cons`, `car`, `cdr`, division, remainder, argument reads other than `argc`, assertions or printing. A theorem claim may call pure functions or use partial operations when their safety can be proved. Verification of pure callbacks excludes printing and argument access. Assertions in a callback are checked as proof obligations.
* Both runtime modes check contracts and assertions even after successful verification. Execution stops at the first failure. Earlier output is observable. Proof-only terms perform no runtime work.

`check` typechecks all branches, including unreachable ones. `verify` additionally discharges proof obligations. `run --verified` and `build --verified` require this proof to succeed first. Any `defthm` also enables whole-file verification before evaluation or code generation. A plain file without theorems can run with runtime checks alone. Use `--verified` in automation to require verification even if someone removes the last theorem.

## 5. Control flow

| Form | Semantics |
| --- | --- |
| `(if test yes no)` | Evaluate one branch according to a `bool` test. Both branches have the same type. |
| `(cond (test body...) ... (else body...))` | Try tests in order, evaluating only the first selected body. Final `else` is mandatory. All branches have the same type. |
| `(let ((x e) ...) body...)` | Evaluate initializers in the outer scope in order, then bind distinct names together. |
| `(let* ((x e) ...) body...)` | Bind immediately after each initializer. Later bindings can shadow earlier ones. |
| `(progn e ...)` | Sequence expressions, returning the last value or `unit` when empty. |
| `(when test body...)`, `(unless test body...)` | Evaluate a nonempty body when the Boolean test is true or false respectively. Discard its value and return `unit`. |
| `(and b ...)`, `(or b ...)` | Short circuit at the first false or true value respectively. Empty identities are true and false. |
| `(implies p q)` | Equivalent to `(if p q true)`. Both operands must be Boolean. |

### Fold

```text
(fold (i start end) (acc init)
  [(invariant predicate)]
  body...)
```

Evaluate `start`, `end` and `init` exactly once, in order, in the outer scope. The bounds have type `i64`. Bind distinct names `i` and `acc` for the optional invariant and nonempty body. For each `i` from `start` inclusive to `end` exclusive, replace the accumulator with the value of the body. Its type must equal the seed type. When `start >= end`, return the seed. The invariant describes the state before each step and is proved at initialization and across a step. See [fold induction](verification.md#fold-induction).

## 6. Primitive operations

Unless specified otherwise, primitives evaluate operands from left to right exactly once.

| Operations | Types and rules |
| --- | --- |
| `+`, `*` | Zero or more `i64` operands. Empty results are 0 and 1. |
| `-` | One operand for negation or two for subtraction. |
| `/`, `rem` | Two `i64` operands. Division truncates toward zero. Remainder has the dividend's sign or is zero. A zero divisor fails. |
| `<`, `<=`, `>`, `>=` | Two signed `i64` operands yield `bool`. |
| `=`, `/=` | Two operands of the same type, chosen from `i64`, `bool` or `str`. String equality compares exact UTF-8 bytes. |
| `not` | One `bool` operand. |
| `logand`, `logior`, `logxor` | Two `i64` operands. Bitwise AND, OR and XOR. |
| `shl`, `shr` | Two `i64` operands. Left shift or sign-extending right shift by the low six bits of the second operand. |
| `(list e ...)` | Evaluate `i64` expressions into a list in source order. |
| `'(1 2 3)` | Reader shorthand for `(quote (1 2 3))`. Quoted data is limited to flat integer lists. |
| `(cons n xs)` | Prepend an `i64` to a list in constant time and share the tail. |
| `(car xs)`, `(cdr xs)` | Head integer or tail list. Empty input fails. |
| `(endp xs)`, `(length xs)` | Empty predicate or cached `i64` length, both constant time. |
| `(assert b)` | Require a true Boolean at runtime and at each reachable point in verified code. Returns `unit`. |
| `(print x)` | Write one value and a newline, returning `unit`. Strings are raw. Booleans use lowercase. Lists print as `(1 2 3)`. Both unit and the empty list display as `()`. |
| `(argc)` | Number of arguments following the input file or executable name, as `i64`. |
| `(arg-int i)` | Read argument at zero-based `i64` index as a signed decimal. Missing, malformed or out-of-range input fails. |
| `(arg-int-or i fallback)` | Evaluate both integer operands. Return the parsed integer or the fallback on any such error. |

Integer arithmetic wraps modulo 2⁶⁴, including negation and multiplication. Division of −2⁶³ by −1 returns −2⁶³ with remainder zero. Thus `(> (+ x 1) x)` is false at the upper boundary. The verifier uses the same machine arithmetic. Express a no-overflow requirement explicitly when needed.

## 7. Macros

```lisp
(defmacro twice (value)
  `(let ((#:tmp ,value)) (+ #:tmp #:tmp)))

(twice (progn (print "once") 21))
```

Backquote introduces a template. Comma substitutes one operand as syntax. Repeating a parameter repeats that syntax, including its effects. Bind once, as above, to avoid repeated evaluation. Each distinct `#:name` in a template gets a private identifier per expansion. Ordinary names in the template have use-site scope and can capture bindings. The example prints `once` and evaluates to `42`.

A final `&rest name` collects zero or more arguments as a syntax list. Inside
a list template, `,@name` inserts its elements in order. A fixed parameter
can also supply a list. A nested backquote increases the quotation depth.
Each comma removes one level. For example, a macro can generate a runtime
template with two backquotes and insert an argument expression with two
commas. Macro templates never evaluate host code.

### Constructing and matching S-expressions

Outside `defmacro`, backquote constructs a runtime `node` in the reader's
representation. A list has tag `(`, a symbol or number is a leaf bearing
its spelling, and a string has tag `"` and one leaf holding the bytes.
Ordinary quote still builds integer lists. A comma accepts a node expression.
A splice evaluates its source node once and inserts its children from left
to right. Both operations share the inserted nodes, so later mutations are
visible through either reference.

```lisp
(defmacro rules (input &rest clauses)
  `(let ((#:original (share ,input)))
     (match-node #:original ,@clauses (else #:original))))

(defun simplify ((expr node)) node
  (rules expr
    ((add i64 (? x node) 0) x)
    ((mul i64 (? x node) 8) `(shl i64 ,x ,(sexp i64 3)))))
```

`(sexp TYPE value)` checks the value's Lispect type and constructs a node.
`(match-node value (pattern body...) ... (else body...))` evaluates its node
once and selects the first matching clause. Lists require an exact length,
literals match their reader representation, and `_` accepts any subtree.
A capture `(? name TYPE)` introduces a local binding in that clause only.
Duplicate names in one pattern are errors. The final `else` is mandatory
and all branches must return the same type.

| TYPE | Constructor | Capture |
| --- | --- | --- |
| `i64` | Decimal leaf | Signed 64-bit integer leaf decoded to an integer |
| `bool` | `true` or `false` leaf | Boolean leaf decoded to a boolean |
| `str` | String node | Contents of a well-formed string node |
| `node` | Shared reference | Any subtree as a shared reference |

The generated guards check shape before indexing and type before decoding.
The tree itself remains a mutable node. The compiler checks the expanded
core program and the translation kernel compares generated code against
that expansion. This check does not certify the expansion or prove a
handwritten transformation preserves semantics.

### Verified rewrite rules

```lisp
(defrewrite add-zero (add i64 ?x 0) ?x)
(defrewrite mul-eight (mul i64 ?x 8) (shl i64 ?x 3))
(defrewrite cancel (sub i64 ?x ?x) 0)

(let ((tree `(add i64 (mul i64 input 8) 0)))
  (print (match-node (mul-eight (add-zero tree))
           ((shl i64 input 3) true)
           (else false))))
```

Each top-level declaration creates a function from `node` to `node`. A call
matches the root once. It returns the original node on a mismatch. Compose
calls explicitly to control order. Captures share subtrees. A repeated
capture matches the same node or two leaves with the same spelling.
Distinct compound nodes do not match a repeated capture by structure.

```text
rule      ::= (defrewrite name operation term)
term      ::= ?identifier | signed-i64-literal | operation
operation ::= (op i64 term term)
op        ::= add | sub | mul | and | or | xor | shl | lshr | ashr
```

Use pure i64 value trees. Operators wrap at 64 bits. Shift counts must be
literal integers from 0 to 63. Right-hand variables must occur on the left.
For each declaration, the compiler creates one fresh 64-bit value per
distinct variable and asks Z3 whether the two terms can differ. Only an
unsatisfiable result admits the rule. A counterexample reports the rule
name and variable values. An unavailable solver or inconclusive answer
stops compilation, including for unused declarations and ordinary `check`.
Have `z3` on PATH when compiling rules. Applying a compiled rule requires
no solver. `--json check` reports `verified_rewrites` for files with rules.
`verify` also checks the generated functions and surrounding program.

The proof covers equality of the two bit-vector terms. The caller supplies
pure, well-typed values for captures. The proof does not cover effects,
memory accesses, LLVM poison, the SSA adapter, or the compiler itself.
An ordinary `match-node` function has no automatic equality obligation.

### Rewriting native blocks

The [shared IR checker and direct ARM64 backend](native-ir.md) accept
versioned `.lir` files. Direct generation applies the same verified rule.

Run `tools/lispect run examples/ir-rewrite.lisp` for a standalone example.
[The native rule](../compiler/ir-rewrite.lisp) uses the actual slot table and
SSA statement format. On Apple silicon, try it with a trusted input module.

```sh
make test-ir-rewrite
unit=target/arm64/lispect-unit
"$unit" --import < input.ll > input.lisp
"$unit" --rewrite < input.lisp > rewritten.ll
```

The pass runs once. It rewrites an unflagged `mul i64 %x, 8` into
`shl i64 %x, 3`, retaining the destination slot, and runs the ordinary
unit checker on the resulting module. Building `lispect-unit` verifies the arithmetic
identity with Z3. The default checked import
keeps the original operations for comparison with the frontend's IR.

## 8. Execution limits

The reader limits nesting to 128 levels. Template substitution has a 100,000-node file budget. A call chain has at most 1,024 active frames including the script entry, subject to host stack and memory availability. The runtime uses a tracing collector. The proof model assumes sufficient resources. See [the trust boundary](verification.md#scope-and-trust).

### Direct tail recursion

A named function without `ensures` reuses its frame when it calls itself directly in tail position. This works in the REPL and with both native backends. For example, this program prints `2` without growing the call stack.

```lisp
(defun swap ((a i64) (b i64) (n i64)) i64
  (requires (>= n 0))
  (decreases n)
  (if (= n 0) a (swap b a (- n 1))))

(print (swap 1 2 100001))
```

The final expression of a function body is in tail position. If a form is in tail position, the following expressions inherit it.

- The selected arm of `if` and the final expression of a selected `cond` clause.
- The last expression of a `progn`, `let`, `let*`, `when` or `unless` body.
- The last operand of `and` or `or`, and the consequent of `implies`.

Macro expansion preserves the surrounding tail position. The compiler evaluates arguments once from left to right, saves all their values, then replaces all parameters and checks `requires` again. A pending `ensures` needs each caller's bindings during return, so those calls keep their frames. Mutual recursion, indirect calls through `funcall`, and recursive calls with more work to do still consume frames. See the [tail recursion tests](../tests/tail.lisp).

## 9. Native semantics

[Automatic interval projection](intervals.md) specializes eligible indicator folds. `root20` is a total i64 scalar operation returning the integer square root after clamping its input to the range 0 through 1,048,575. The optimizer proves the clamp is unnecessary on the specialized path. `probe-z3` is the compiler’s optional solver transport. A missing solver or failed process yields an inconclusive response. Neither primitive is a user proof axiom.

The default native build runs on one thread. `--jobs N` allows up to N threads, including the caller, for an eligible integer fold. The compiler recognizes an accumulator combined once with a total, independent term by `+`, `*`, `logand`, `logior` or `logxor`. Local bindings are allowed. Calls, I/O, partial operations, allocation and other dependencies force sequential execution.

Each worker processes a disjoint interval from the operation's identity. The original seed is combined once with the partial results. Associativity in the ring of 64-bit residues, or bitwise associativity, preserves the sequential result. The compiler caps the worker count at the requested limit and one worker per 262,144 iterations (16,384 for reductions containing `root20`), with at least one worker on nonempty ranges. An empty range returns the seed. A failed thread launch runs that partition synchronously. Eligible single-thread folds use the same private numeric frame as parallel workers. The [translation checker](preservation.md) checks the emitted worker and launch code. The formal model proves source-order reduction laws subject to its runtime assumptions.

## 10. Managed types and operations in 0.2

The [self-hosted compiler](self-hosting.md) implements the following extensions. It compiles each script or REPL submission to native code. The [proof system](verification.md#closures-and-higher-order-functions) supports pure closures. The [stateful verification rules](verification.md#graphs-loops-and-io) apply to graphs, annotated loops and compiler I/O.

### Closures

```lisp
(defun offset ((by i64)) (fn (i64) i64)
  (lambda ((x i64)) i64 (+ by x)))

(defun apply-twice ((f (fn (i64) i64)) (x i64)) i64
  (funcall f (funcall f x)))

(let ((f (offset 1)))
  (gc)
  (print (apply-twice f 40)))
```

* `(fn (T ...) R)` is the type of a function taking the listed parameter types and returning `R`. Signatures compare structurally and may contain further function types.
* `(lambda ((name T) ...) R body...)` creates a closure with explicit parameter and result types. The expression captures lexical values when evaluated. Input bindings can shadow captured names. A closure keeps referenced data alive after its creating function returns.
* `(function name)` gives an existing `defun` as a closure. `(funcall f arg ...)` evaluates the closure, then arguments in order, then invokes it. Arity and every argument type must match. Invocation of a zero-argument closure is `(funcall f)`.
* Closure bindings are immutable. Captured nodes retain their identity, so mutations through one reference are visible through another. See [the counter example](../examples/collector.lisp). Equality is undefined on closures and nodes and rejected by the type checker.

### Ownership

Core Lispect checks moves while lowering typed expressions, including
macro expansions. No flag or solver is required. Each node binding has
its own identity. Binding it to a new name transfers the handle, as do
inserting it with `push!` or `set-at!` and using it as a fold seed.
The receiver stays usable. Reading a moved binding fails with `E_MOVE`.
Immutable strings and lists remain freely reusable.

```lisp
(let* ((tree (node "root")) (child (node "item")))
  (push! tree (share child))
  (set-tag! child "updated")
  (let ((next tree))
    (print (tag (at next 0)))))  ; updated
```

`(share x)` creates another handle to the same node. Both names observe
mutations. `(move! x)` explicitly consumes a node handle, including when
passing it to a function. Both forms erase to the operand at runtime.
Named calls normally borrow their arguments. Binding a direct return of
a formal transfers the corresponding actual. Stored lambdas take their
captured owners. Use a separate shared binding for a capture you also
need outside the closure. A reusable closure cannot move out a captured
handle. Calling the closure repeatedly is fine.

The two arms of an `if` start with the same available bindings. A move
on either path makes the binding unavailable at the join. A loop cannot
consume an outer binding on a possible back-edge. Each fold step receives
a fresh accumulator binding. Shadowed names are tracked separately.

The model applies to lexical handles. Graph reads can yield other
handles, and the tracing collector retains shared data and cycles. The
checker does not infer arbitrary lifetime relationships through recursive
functions, higher-order callbacks or graph traversal. See
[the complete example](../examples/ownership.lisp).

The separate Common Lisp image has shared-reference semantics. Its
private build driver copies handles at implicit transfers to preserve
symbol tables, environments and cycles. Explicit moves and borrow
checks remain in effect. Core Lispect programs use the rules above.

### Nodes and iteration

A `node` is a mutable label of type `str` and a growable ordered sequence of references to nodes. Children can be shared and cycles are allowed. Indices use zero-based signed integers with checked bounds. Mutation returns `unit`.

| Form | Result |
| --- | --- |
| `(node label)` | Fresh node with no children |
| `(same-node? x y)` | Boolean identity comparison of two node references, independent of labels and children |
| `(tag x)`, `(set-tag! x label)` | Read or replace the label |
| `(size x)`, `(at x i)` | Number of children or the child at index `i` |
| `(push! x child)`, `(set-at! x i child)` | Append a reference or replace one in range |
| `(join x separator)` | Concatenate the direct children's labels with a string separator |
| `(while test body...)` | Repeat a nonempty body while the Boolean test holds. Reevaluate the test before each iteration. Return `unit`. |

To verify a `while`, put `(invariant predicate)` and `(decreases measure)` immediately after the guard, in that order. The predicate has type `bool`. The signed `i64` measure must be nonnegative at each enabled step and strictly decrease whenever the next guard is true. Both clauses are proof-only. Guard evaluation must be free of effects. Plain execution still accepts unannotated loops.

```lisp
(let ((xs (node "root")))
  (while (< (size xs) 5)
    (invariant (<= (size xs) 5))
    (decreases (- 5 (size xs)))
    (push! xs (share xs)))
  (assert (= (size xs) 5)))
```

### Scoped node borrows

`(with-borrow (view owner) body...)` permits concurrent reads of a node
within the single-threaded program. It prevents mutation through any
alias during the body. `with-borrow-mut` grants the view exclusive access.
The owner expression runs once. The last body value is returned and the
borrow ends before control returns to the caller.

```lisp
(let* ((n (node "before")) (alias (share n)))
  (with-borrow-mut (v n)
    (set-tag! v "after")
    (gc)
    (print (tag v)))
  (print (tag alias)))
```

The primitives `tag`, `size`, `at` and `join` can read a view directly. A mutable
view can also be the first argument of `set-tag!`, `push!` and `set-at!`.
Simple named helpers may accept a view if the compiler can establish
that the parameter is used only as a compatible receiver. For example,
`(defun rename (n label) (set-tag! n label))` accepts a mutable view.
The compiler rejects rebinding, storing, returning or capturing a view.
In modules with macros the compiler conservatively captures all visible
bindings in a lambda, so create closures outside the borrow.

The borrow covers that node's label and child slots. Children have their
own identities. Accessing the same node again through a cycle obeys the
original restriction. Conflicting accesses through aliases are rejected
with `E_BORROW`. The checker conservatively rejects an access when a
child, unknown argument or callback could conflict with a live borrow.
Move the access outside the scope or use the view directly. The runtime
also checks the actual node identity and exclusive generation.

### Strings, I/O and collection

| Form | Result |
| --- | --- |
| `(cat a b)`, `(lower s)` | String concatenation or ASCII lowercasing |
| `(bytes s)`, `(byte-at s i)` | Byte length or unsigned byte as `i64` |
| `(slice s start end)` | Checked half-open byte interval. Callers must choose character boundaries to preserve UTF-8. |
| `(decimal i)`, `(integer? s)`, `(integer s)` | Format an integer, test whether a string parses as a signed decimal `i64`, or parse it with failure on invalid input |
| `(arg i)` | Argument as a string. Invalid index fails. |
| `(read-file path)` | Read a NUL-free file as a string. `"-"` reads standard input. |
| `(write s)`, `(error s)` | Write text without a newline, or terminate with an error message. Both have type `unit`. |
| `(gc)` | Force tracing collection and return `unit` |
| `(gc-live)`, `(gc-count)` | Current allocated object count or number of completed collections. Both return `i64`. |
| `(z3-query text)` | Send an SMT-LIB request to Z3 and return its output as text. Intended for trusted compiler code. |
| `(run-process command input)` | Run the program named by the node's tag with its child tags as arguments and text input on stdin. An empty program name selects the current executable. The result node holds the decimal exit status and two children tagged with stdout and stderr. Streams must be NUL-free. |
| `(console operation data)` | Internal terminal operations for reading keys or lines, accessing history and writing diagnostics. Returns text. |
| `(diagnostic-at file line json)` | Set the compiler's diagnostic location and format. Returns `unit`. |
| `(unsafe (native-build code input output))` | Compile native code to an executable, protecting the named source file from replacement. Returns `unit`. |
| `(unsafe (native-run code skip))` | Compile native code, run it with arguments starting at index `skip`, and remove the temporary executable. Returns `unit` on success. |

The runtime flushes stdout before reading input, launching a process and returning normally. Process and terminal operations are intended for trusted code. The C backend invokes Clang. They confer the host process's filesystem and execution permissions. Managed contracts accept integers, Booleans, string equality, total arithmetic and bit operations, `if`, `implies`, `length` and `endp`. Postconditions also allow `funcall`. Other user calls, effects and partial primitives are excluded. See [runtime limits](self-hosting.md#runtime-and-limits).


## Internal ARM64 compiler primitives

Each call to `native-build`, `native-run`, `native-step` or `native-assemble`
must be the direct operand of `unsafe`. This marker covers only that call.
The compiler checks arguments independently, including after macro
expansion. `--safe` rejects these calls even when marked.

`native-arm64?` reports whether the running program uses the Apple silicon
runtime. The trusted compiler uses `native-assemble` with source text,
source and destination paths, primitive signatures and a unary integer
lowering visitor. The native Lispect runtime returns false to request general
translation. The optional C accelerator runs after frontend checks. `native-step` is valid only inside
that visitor. These operations are internal to the compiler ABI, and carry
the same trust requirements as `native-build`. Do not compile or execute
untrusted projects with host access. See [ARM64](arm64.md).
