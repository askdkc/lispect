# Proving a Lispect program

For a `defkernel` module use [the Metal verification rules](metal.md#what-the-checker-establishes).

The [self-hosted compiler](self-hosting.md) implements verification in Lispect. After `make bootstrap`, use `target/selfhost/lispect verify FILE`. The compiler requires `z3` on PATH for proofs.

Save this example as `double.lisp`. It computes twice a nonnegative integer by repeated addition. Its contract says the result equals the machine integer sum, even when that sum wraps.

```lisp
(defun twice ((n i64)) i64
  (requires (>= n 0))
  (ensures (= result (+ n n)))
  (fold (i 0 n) (total 0)
    (invariant (= total (+ i i)))
    (+ total 2)))

(defthm twice-is-even ((n i64))
  (requires (>= n 0))
  (= (logand (twice n) 1) 0))

(print (twice 21))
```

Run these commands with `lispect` and `z3` on your PATH. The executable prints `42`.

```sh
lispect verify double.lisp
lispect build --verified double.lisp -o double
./double
```

`verify` checks the typed program without running the script. `run --verified` and `build --verified` require a successful proof before execution and native compilation respectively. A file containing a `defthm` triggers this check automatically on execution or compilation. The verifier examines functions even when the script never calls them. Use `lispect --json verify double.lisp` for a machine-readable result.

## Safe mode

For core Lispect programs, `check --safe`, `build --safe` and `run --safe`
require whole-file verification, including bounds checks for lists, nodes
and strings. Runtime checks stay enabled. A solver failure or unsupported
proof stops the build. Missing function types are inferred first.
For example, `(defun head (xs) (car xs))` needs a precondition
such as `(requires (not (endp xs)))` even if all current callers pass
nonempty lists.

Safe mode excludes `native-*` primitives, `run-process`, `console`,
`diagnostic-at`, `z3-query` and `probe-z3`. This applies to expanded macros,
unused functions and unreachable code. The compiler itself still uses
Z3. Files can still read data and write output, so run only trusted
programs. The mode provides no OS sandbox, resource isolation or proof
of the compiler, allocator, garbage collector or generated machine code.

The default frontend checks lexical moves, branch joins, loop back-edges
and the lifetime and permitted uses of each
[borrowed view](language.md#scoped-node-borrows). Verification additionally
requires proof that potentially conflicting accesses through other names
refer to distinct nodes, including across function calls. A `join` could
read an arbitrary child's label, so the verifier conservatively rejects
it during an exclusive borrow. Static errors can precede a solver query.
The ordinary runtime checks actual reads.

## Reading a failed proof

Consider this plausible claim.

```lisp
(defthm growth ((n i64)) (> (+ n 1) n))
```

The diagnostic gives `n=9223372036854775807`. Adding one wraps to the smallest signed integer. If the caller really excludes that boundary, add `(requires (< n 9223372036854775807))` before the claim. Otherwise change the operation or its specification.

A witness falsifies a proof obligation. In a loop step it may describe an unreachable accumulator allowed by a weak invariant. In a recursive proof it may depend on an unspecified recursive result. Check the witness against the intended domain before changing code or strengthening a contract.

| Diagnostic | Meaning |
| --- | --- |
| `E_CONTRADICTION` | No parameter values satisfy the declared `requires`. |
| `E_PROOF` | Z3 found a counterexample to an obligation. |
| `E_TERMINATION` | A self-call lacks a measure or the call graph contains mutual recursion. |
| `E_UNSUPPORTED` | The proof requires an unsupported operation or exceeds the expansion budget. |
| `E_SOLVER` | The solver is unavailable, failed or returned an inconclusive answer. |

## What gets proved

* Each explicit `requires` admits at least one input. This rules out proving arbitrary claims from contradictory domain restrictions. An `ensures` clause must hold for every admissible input. It can refer to the returned value as `result`.
* Each reachable call satisfies its callee's precondition. Every reachable `assert` holds and each divisor in `/` and `rem` is nonzero. The verifier follows `if` branches and short-circuit evaluation of `and` and `or`.
* Each `defthm` claim holds for all inputs satisfying its optional precondition. A claim can call pure functions. Theorems are independent checks and introduce no axioms.
* Contracts, measures and loop invariants use read-only expressions, including graph observations. Partial reads generate safety obligations. Postconditions may use `funcall`. Otherwise these expressions cannot call functions, divide, take remainders, use `cons`, `car` or `cdr`, fold or perform effects.
* Proof counts include precondition satisfiability checks and obligations generated while expanding calls. A program with no explicit claims or partial operations may have zero obligations. To specify what a function should compute, write a postcondition or theorem.

### Closures and higher-order functions

```lisp
(defun offset ((k i64)) (fn (i64) i64)
  (ensures (= (funcall result 0) k))
  (lambda ((x i64)) i64
    (ensures (= result (+ x k)))
    (+ x k)))

(defthm offset-law ((x i64) (k i64))
  (= (funcall (offset k) x) (+ x k)))
```

A concrete lambda carries its syntax and the lexical environment at creation. The verifier checks its body with fresh symbolic arguments, including when the lambda escapes or is never called. When a lambda declares a precondition, every reachable capture environment must admit some argument tuple. The verifier binds the lambda inputs existentially and asks whether a counterexample capture exists. A call must also meet the precondition for the actual arguments. When an `if` selects a closure, each alternative is checked under its own guard.

A parameter of type `(fn (i64) i64)` represents an arbitrary pure, total function. The solver can use the fact that equal inputs to the same callback have equal outputs. It cannot assume any particular arithmetic behavior. For example, [the identity claim](../examples/rejected/callback.lisp) fails with a callback mapping 1 to 0. The diagnostic names the callback application with solver-generated symbols. [The higher-order example](../examples/higher-order.lisp) proves properties for both unknown callbacks and concrete closures.

Curried applications accumulate the arguments of each stage. For a function passed into an unknown consumer, the verifier first checks the concrete argument for totality and then uses an opaque identity token. Reusing a named function or a captured closure can reuse its token. Partial applications and conditional choices may receive fresh tokens, which can make a true claim unprovable. The verifier never infers that two independent closures have the same behavior from their types.

A recursive call with a callback argument requires that callback to be total. For a fold with a function-valued accumulator, the seed and each update must be total and the final function is abstract on nonempty ranges. Abstract callbacks taking list arguments are unsupported because length alone cannot identify the argument. Other limits include recursive closure results, mutual recursion, graph-dependent callbacks and mixing recursive induction with heap effects in the same proof context. `gc` is modeled as preserving program values. Heap statistics are unsupported.

### Graphs, loops and I/O

**Mutable graphs.** Each proof has a versioned heap. A node reference is an integer identity. SMT arrays map each identity to a label, child count and row of child identities. Allocating a node advances the allocation frontier. The aliases of a reference all see the same guarded update. The verifier proves index bounds, excludes child-count overflow and tracks cycles without traversing them recursively. An unknown input heap can contain shared nodes or cycles. `same-node?` tests identity. See [the graph example](../examples/graphs.lisp).

**General loops.** The [fill example](../examples/while.lisp) grows a cyclic graph. The verifier checks the invariant at entry and then forgets the mutable contents, preserving identities and the allocation lower bound. From an arbitrary loop head satisfying the invariant and guard, it checks one step, proves preservation, and proves a nonnegative measure that decreases on every continuing iteration. After the loop only the invariant and false guard are known about that arbitrary head. No fixed iteration bound is used. Missing annotations or effectful guards fail verification. Invariants must express any facts about untouched objects that the continuation needs. Effectful folds likewise use arbitrary heap states for induction and forget changes on nonempty ranges.

**Compiler I/O.** The verifier never executes the program's `read-file`, `z3-query`, `native-build` or `native-run` requests. It invokes its own solver separately. `read-file` and `z3-query` require nonempty inputs and return arbitrary strings on success. `arg` requires an in-range index and refers to a stable argument vector. `native-build` requires nonempty code and paths and distinct source and destination spellings. The runtime also checks device and inode equality. `native-run` requires nonempty code and a valid argument offset. Its stdout is opaque.

The verifier models successful `write` and `print` requests in order. `(emits text)` proves that the function appends exactly that text. Printing a string appends a newline. Printing a list, graph or closure has an abstract representation. The transcript can be lost across a loop or external execution. File existence, permissions, path aliases, external command behavior, contents of the resulting binary, host failures and physical output delivery are outside this model. See [the I/O example](../examples/compiler-io.lisp).

**Strings.** A byte occupies one SMT string character. Literals are escaped before entering a query. Concatenation, slices, byte lengths and index safety have explicit rules. A byte from an unknown string is an uninterpreted function of string and index, constrained to 0–255. Literal bytes get ground equations. The model assumes the signed decimal formatter and parser round trip and supplies ground facts for literals. The contents of `join` are unknown, and ASCII lowercasing uses an uninterpreted function. These abstractions can lose true properties. Satisfiability of a domain involving opaque operations establishes consistency only within the model.

### Fold induction

An invariant describes the state **before** iteration `i`. In the example it says that `total` equals twice the number of completed steps.

1. Prove the invariant at the starting index and initial accumulator, including on empty ranges.
2. For an arbitrary index in the half-open range and any accumulator satisfying the invariant, check body safety. Prove that the body result satisfies the invariant at the next index. The strict upper bound prevents the increment from wrapping.
3. On a nonempty range, the final accumulator satisfies the invariant at the end index. On an empty range, the result is the initial accumulator.

Without an invariant, step safety must hold for every accumulator and the final value on a nonempty range is unconstrained. An invariant adds no executable loop code.

### Induction on recursive calls

```lisp
(defun size ((xs list)) i64
  (ensures (= result (length xs)))
  (decreases (length xs))
  (if (endp xs)
      0
      (+ 1 (size (cdr xs)))))

(assert (= (size '(2 3 5)) 3))
```

Ordinary calls expand the callee's body. For a self-call the verifier first proves that the precondition still holds and the new signed measure is nonnegative and strictly smaller. It can then use the postcondition for that smaller call on that path. The base case must establish the postcondition independently. Without a postcondition the recursive result is unconstrained.

### List safety

A list is represented in proofs by its nonnegative `i64` length. Each `car` or `cdr` requires proof that its argument is nonempty. A `cdr` shortens the length by one. A `cons` requires room to add one without overflowing the length. For example, a function which prepends one item to arbitrary input `xs` needs a precondition such as `(requires (< (length xs) 9223372036854775807))`.

The verifier treats each `car` result as an arbitrary integer. Consequently, even `(assert (= (car '(42)) 42))` needs a stronger model of list contents than this version provides. A diagnostic like `length(xs)=0` describes the input's shape.

## Scope and trust

The verifier translates typed expressions into bit-vector, integer, string and array formulas with uninterpreted functions and existential closure-domain checks for Z3. Integer operations use 64 bits, signed comparisons, truncating signed division, signed remainder, arithmetic right shift and shift counts masked to six bits. String equality compares byte sequences. `argc` is a fixed nonnegative integer. The argument to `print` is checked, while the state of the output device is outside the model.

`arg-int` and mutual recursion are rejected even in dead code. For verified programs use `(arg-int-or index fallback)`. This returns the fallback when the index is out of range or parsing fails. The proof treats an in-range read as an arbitrary integer and separate reads as independent. Bind once with `let` to reuse the same symbolic value.

The verifier stops at 100,000 expanded expression visits per function, theorem or combined script. The compiler also has its own runtime frame and root-stack limits. Each satisfiability query has a five-second solver timeout. Unsupported cases, timeouts and unknown results fail verification.

A successful check depends on the front end, formula translation and Z3. Lispect produces no independently checkable proof certificate. Correct execution also depends on the native compiler, runtime and host. Mathematical termination assumes sufficient resources. A terminating recursive program can still exceed the runtime's 1,024 active call frames. [Direct tail recursion](language.md#direct-tail-recursion) reuses a frame when there is no postcondition. Recursive proof obligations still apply. A proof covers the stated properties and leaves any unstated intent to the programmer.
