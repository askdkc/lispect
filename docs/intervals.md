# Automatically proving interval reductions

The [compiler pass](../compiler/interval.lisp) takes ordinary Lispect, including the [original volume loop](../bench/solid/volume.lisp). It does not read a shader, a geometry library or a prewritten interval algorithm. The automatic CPU and Metal benchmark rows use this same source. [The ring example](../examples/ring.lisp) uses a different dimension, strictness, center, binding names and argument order in its comparisons.

## Inspect and replay

```sh
make bootstrap
export PATH="$PWD/target/selfhost:$PATH"
lispect optimize bench/solid/volume.lisp > target/specialized.lisp
lispect emit-proof bench/solid/volume.lisp > target/volume.smt2
z3 target/volume.smt2
lispect build --jobs 4 bench/solid/volume.lisp -o target/volume
./target/volume 9 224 56
lispect emit-kernel bench/solid/volume.lisp > target/columns.lisp
lispect build --verified target/columns.lisp -o target/gpu
./target/gpu 9 224 56
```

Both executables print `36046920`. The final executable requires Metal. `emit-metal` and `emit-metal-host` can also consume the original file directly. To compare the CPU code with and without projection, use `--no-interval` before the filename. The printed CPU specialization is portable Lispect using `root20`. Compiling the original directly also enables the range-proved narrow worker ABI.

For each SMT-LIB query group expect `sat` for the input premises and `unsat` for the negation of the property. `emit-proof` exports the candidate questions, not a proof of their answers. The compiler runs Z3 itself on the path that enables the optimization. A solver error, timeout, unexpected reply or counterexample keeps the original CPU implementation. Explicit optimization and Metal export instead report failure. A malformed lowering caught by the structural validator fails compilation.

## Discovery boundary

The current search is a rule-based compiler optimization. It specializes a single first-order `i64` function with one result expression, optionally called by a single printed argument adapter. The CPU path also accepts a printed call with literal integer arguments.
The [direct ARM64 encoder](arm64.md#numeric-optimization-in-the-direct-encoder)
can also retain one arbitrary trailing script expression, including a loop
over many calls. It checks the original program first and substitutes only
the guarded function definition. The Metal adapter accepts the bare definition or a call taking `arg-int` arguments in order. This prevents dropping unrelated top-level effects.

* The first parameter is the per-axis bit width. There may be up to eleven further integer parameters. The fast domain is 1–9 bits and −256 through 256 for every other parameter. These are conservative specialization limits. The CPU binary retains the entire original expression outside that domain. The exported GPU kernel checks this domain at launch and rejects out-of-range inputs.
* The search inlines immutable `let` and `let*` bindings with lexical shadowing, alpha-renames parameters, and recognizes a zero-seeded sum of unit indicators over a packed 2D or 3D power-of-two grid. The source may use a product of equal side lengths or a shift by a multiple of the bit width.
* The pass partitions a conjunction into conditions independent of the most significant coordinate and comparisons containing one squared term in that coordinate. It isolates the affine center, converts strict integer comparisons to inclusive endpoints and folds same-center bounds using minimum or maximum. It can intersect up to six groups and subtract one group of concentric excluded intervals. A disconnected union of exclusions needs a more general algorithm.
* The eligible arithmetic is deliberately limited. Unknown calls, mutations, irregular strides, observable iteration effects, different accumulator updates, or an unsupported range block the fast path. Expansion has a size budget. Every program first passes the ordinary compiler. No function name, benchmark-specific offsets or expected output counts select the rewrite.

## What is proved

Let `S = 2^bits`. For a fixed low field `j`, the remaining coordinate `z` ranges over `[0,S)`. The reduction's invariant is that `P(k)` counts exactly the occupied points in `[0,k)` in this column. The compiler builds the prefix expression from the discovered constraints. It checks nine obligations per candidate.

1. A bit-vector formula relates the actual source masks, shifts and trip count to the projected fields and stride.
2. Packing and unpacking are mutual inverses over the selected grid. This proves complete coverage and establishes the count bound of `2^27`.
3. A generated integer equality compares the source predicate with the discovered guard and grouped squared distances. Symbols for coordinates and scalar parameters are arbitrary. Local signed interval analysis checks arithmetic ranges before applying mathematical-integer equalities.
4. The ten-step integral square-root algorithm used in Metal and the portable CPU path preserves the narrowing invariant.
5. The ARM64 CPU path uses binary32 square root and truncation. The proof checks that under the stated rounding error bound and exact perfect squares, its integer part agrees with floor square root. This assumes the hardware and compiler honor these numerical properties. `make self-verify` also compares both implementations for all 1,048,576 radicands.
6. A squared-distance predicate is equivalent to an integer interval with explicit handling of negative budgets.
7. `P(0) = 0`.
8. For arbitrary `0 ≤ z < S`, `P(z+1) − P(z)` equals the original membership bit expressed in interval form.
9. `0 ≤ P(S) ≤ S`. A partial count and the full result therefore fit the worker representation.

The base and step give the column identity by finite induction. The bijection and additivity lift that identity to the full fold. Common subexpressions are then shared. The pass reconstructs the lowered expressions from their bindings, checks them against the prefix formula, and checks the projection grid and specialization bounds. The CPU checker validates the generated C against the rewritten source. The C path authorizes a private 32-bit scalar frame only for the proved fast worker. The native path marks the same checked loop body by identity before selecting signed NEON operations. The original worker retains wrapping i64 operations. The [Metal backend](metal.md) also checks its own memory and launch obligations.

## Limits and trust

This is a proof of a particular rewrite scheme under its range and arithmetic hypotheses. The recognizer, range analysis, expression reification, checks connecting the representations, Z3, runtime, C and Metal toolchains remain trusted. The integer identities do not prove arbitrary machine code correct. The optimization proof is separate from `verify` and `--verified` on an original program. For instance, a program that reads strict `arg-int` values may fail whole-program verification while the guarded numerical transformation succeeds.

To change the pass, edit `compiler/interval.lisp` and run `make sync-interval`. `make check-interval-source` checks that the compiler embeds the same implementation. `make self-verify` exports the CPU specialization, SMT-LIB script and kernel into `target/selfhost/proof`. The [regressions](../tests/translation.lisp) include a compiler mutant that adds an excluded interval instead of subtracting it. The proof fails, and ordinary compilation uses the unmodified program.

