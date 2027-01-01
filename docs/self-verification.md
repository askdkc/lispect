# What the compiler checks about itself

From the project root, with Make, Clang and Z3 on PATH, run

```sh
make self-verify
target/selfhost/lispect --json verify target/selfhost/proof/helpers.lisp
```

The build checks the compiler translation, proves local theorems over symbolic inputs and runs the [semantic preservation proof obligations](preservation.md). Every standalone CPU C compilation includes translation validation. [Metal modules](metal.md) have a separate type and proof pass. MSL generation is not covered by the C translation checker. **A universal semantic preservation theorem for Lispect is still open.** The check does not establish that all source programs accepted by the compiler have the intended meaning after compilation.

The [ARM64 reference backend](arm64.md) validates a parallel C translation.
The optional C accelerator checks packed syntax and operands directly.
`make test-packed` compares images from both paths. The machine-code
encoders, packed workspace and Mach-O writer remain outside the formal proofs.

## Build gate

1. Use the [self-hosted compiler](self-hosting.md) to build the separate [Lispect translation checker](../proof/translation.lisp). The checker has its own restricted reader, type rules and primitive ABI table.
2. Emit the compiler's actual sequential C translation into `target/selfhost/proof/compiler.c`. Check it against [compiler/lispect.lisp](../compiler/lispect.lisp) before invoking Clang on that file.
3. Use the candidate executable to emit `replay.c`. Independently check this second translation and compare the two files byte for byte.
4. Have the checker extract selected definitions from the same compiler source, add the input conditions in [domains.sexp](../proof/domains.sexp) and append [laws.lisp](../proof/laws.lisp). Inspect the assembled proof unit at `target/selfhost/proof/helpers.lisp`. A third field on a domain row supplies an output obligation, never an assumed result.
5. Have the candidate verify the proof unit and the graph, loop and I/O examples. Run [the semantic checks](../proof/semantics.lisp) on the C runtime and validate a four-worker solid model. On Apple silicon the checked C candidate stays in the proof directory and the installed compiler retains the Lispect runtime.

The 0.10 checkout has 473 named definitions, 50 lambdas and 24,031 expression judgements in each checked self-translation. The separate solver pass on 29 extracted helpers and nine explicit theorems discharges 222 obligations, including safety and domain checks. Counts can change with source edits.

For an [interval specialization](intervals.md) the compiler validates the initial source, checks the algorithmic rewrite with Z3 and structural checks, then checks the C translation against the guarded replacement. Word-frame checks are enabled only for the proved worker. The fallback is generated with full-width slots. The width adapter is shared by the generator and validator and remains trusted. `make self-verify` exercises the transformation, rechecks the GPU kernel, and tests the complete input range of the narrow square-root helper.

## Translation relation

The translation checker recognizes the standalone backend’s C templates, including its numeric workers. It is embedded into the compiler and also available as a separate executable. It consumes complete C lines under a restricted grammar. It does not compile a second copy of the source and compare that output with the first. Its judgement can be written

```text
Γ ; k ; C ⊢ e ⇓ (location, type) ; k′ ; C′
```

`Γ` maps source bindings to typed locations in the current frame, parameter vector or closure environment. `k` is the next fresh slot. `C′` is the unconsumed suffix after deriving the translation of `e`. For example, the rule for a primitive call derives each argument from left to right, checks its signature against the checker's table, then consumes an assignment to a fresh slot using exactly those locations. The checker rejects an unexpected instruction or a missing premise.

| Construct | What must match |
| --- | --- |
| Atom and literal | Nearest binding, signed integer or Boolean encoding, every decoded octal string byte |
| Call | Callee, arity, operand types and order, result type and location |
| Tail recursion | Direct self-call in tail position, no postcondition, staged arguments, traced parameter area, scratch clear and jump back before the precondition |
| Branch | Test, both arms, their common result location, and the join |
| Loop | Initial values, loop guard, body, accumulator write and increment for folds, or repeated guard and break for `while` |
| Binding and sequence | Scope extension, result escaping the scope and exact range of cleared temporary roots |
| Closures | Capture order, environment locations, structural function signatures, arbitrary argument counts and bodies |
| Macros and contracts | Independent substitution, fresh bindings, preconditions, postconditions and erasure of proof clauses |
| Reductions | Worker independence, captures, operation, identity, range coverage template, dispatch and ordered merge |
| Whole unit | Prototype order, every named function, every lambda, frame extents, return locations and script entry, with no trailing instructions |

For [numeric stack frames](shared.md), the checker independently checks the leaf operations, scalar signatures, frame extent and direct return. Shared library wrappers are added after that check.

The relation checks all branches syntactically, including errors and calls that do not run in a successful bootstrap. Its rules treat corresponding primitive calls as having the same behavior. For instance, mapping `native-build` to `p_build` checks the arguments at the call site. It does not prove the C implementation of `p_build` or the OS filesystem semantics. The input to the C checker uses the standalone header include.

## Source-level theorems

The scanner has a decreasing byte count. Its proof projection also
requires a return position within the input and a valid stopping byte.
The verifier proves this postcondition on the extracted body, including
the base case. The separate `scanner-bounds` theorem uses the compiler's
actual delimiter predicate. This proof-only contract preserves tail
recursion in the executable scanner.

The [laws](../proof/laws.lisp) check graph record layout, fresh-slot allocation, assignment text and frame advance, lexical extension, octal byte encoding, SMT syntax, exclusion of selected unsafe parallel operations, signed operator selection and scanner termination with a valid stopping position. The scanner theorem checks the actual annotated `while` loop. The verifier also checks partial operations when expanding the selected functions and proves the exact output of `write-code`.

These are conditional results. Each domain is visible in the generated proof unit. The proof does not show that every caller in the full compiler establishes every domain. In particular, ordinary `verify compiler/lispect.lisp` still finds a reachable explicit error in `fail`. This helper deliberately rejects invalid input. There is no special-case success path for the compiler source.

## Remaining trust and gaps

The bootstrap seed, scalar encoder, native runtime, translation checker, Lispect verification rules, SMT encoding, Z3, C runtime, Clang and platform remain trusted. Both checkers run on the same bootstrap chain. The [abstract simulation](preservation.md) checks local equations and an unbounded transition system. The structural relation still lacks an independently mechanized soundness proof linking it to full source and C operational semantics. An identical incorrect mapping in the compiler and checker could go undetected. Recompiling a fixed point does not eliminate that possibility.

A complete compiler theorem would need a semantics for successes, errors, divergence and observable effects, a preservation or refinement proof for all source constructs and optimizations, and an argument connecting that proof to the actual executable. Heap safety and functional correctness of the C collector and thread runtime, arbitrary external commands, and soundness of the verifier itself remain outside the present results.
