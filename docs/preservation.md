# Semantic preservation in Lispect 0.5

## Result

There is **no end-to-end universal proof** that every Lispect program compiles to a semantically equivalent native executable. Three distinct results are available.

1. The standalone compiler now requires a derivation for the actual C emitted on every successful compilation. The compiler fails before returning C to the driver on a mismatch. This check covers the optimized worker and launcher as well as sequential functions.
2. A [Lispect proof program](../proof/semantics.lisp) sends verification conditions and constrained Horn clauses to Z3. There are 55 symbolic local checks and one unbounded reachability check. Each local premise must be satisfiable and the negation of its conclusion must be unsatisfiable under that premise. The Horn query also demands a reachable buffered state.
3. The [compiler-specific proof unit](self-verification.md) separately discharges 222 obligations over extracted helper definitions.

A complete result would have to establish the connection between the first two items for arbitrary source and C executions. Translation validation checks the syntax of a derivation. It does not mechanically establish soundness of that derivation system against C semantics.

## Reproduction

Run these commands from the checkout root with Clang, Make and Z3.

```sh
make self-verify
target/selfhost/lispect run proof/semantics.lisp compiler/lispect.h
make stress-gc
```

To inspect a translation independently, pass the same job limit to both commands.

```sh
target/selfhost/lispect emit-c --jobs 4 bench/solid/volume.lisp > target/solid.c
target/selfhost/proof/validate bench/solid/volume.lisp target/solid.c 4
```

The validation kernel is maintained in [proof/translation.lisp](../proof/translation.lisp) and embedded in [compiler/lispect.lisp](../compiler/lispect.lisp) to retain single-file bootstrapping. Use `make sync-kernel` after changing it. `make check-kernel` rejects drift.

## Formal statements and boundaries

### Frame and control

Let `F` be an arbitrary frame array and `k` the first free slot. Writing the next value at `k` leaves every earlier location unchanged. Clearing the half-open interval `[k,stop)` leaves every other location unchanged. The rules also check capture extension, operand exchange, branch joins and return through a fresh location. For a tail jump, the frame model checks that a staged argument copied into a disjoint parameter area survives clearing the temporary slots. The [translation tests](../tests/translation.lisp) independently mutate the area offset, argument copies, clear range and jump.

An observation is a status, value and world. The three modeled statuses are return, error and a finite suspended prefix. The world is abstract and may include effects. For an arbitrary continuation, the checks compare returning a direct value with reading that value from a saved slot. Separate equations cover selected branches, short circuiting, loop guard failure, break and one iteration.

The Horn system defines the least relation on two configurations. Each has a program position, one live value, abstract world and status. The source tracks the number of issued bytes. The target tracks committed and pending byte counts. It starts with equal positions, values and worlds and zero byte counts. Transitions represent spilling and branching, preserving a caller slot, consuming a coupled primitive reply, buffering output and publishing output across a process boundary.

Z3 proves that no finite number of **these transitions** reaches a pair with unequal positions, live values, world names or statuses, or where

```text
issued ≠ committed + pending
```

Primitive replies are coupled for equal requests and worlds. The relation is an abstract model. It does not independently interpret the source and executable, prove that each emitted C block takes the prescribed steps, or rule out an extra, missing or diverging concrete transition. In particular, byte counts alone do not establish byte equality. The string obligations below reason about byte contents separately.

### Integer operations and parallel reduction

The checker extracts 13 one-expression scalar operations from [lispect.h](../compiler/lispect.h) using a restricted grammar. It proves the extracted bit-vector operations agree with the mathematical specifications for every pair of 64-bit operands. This relies on the C implementation's two's-complement conversions and sign-extending right shift. Division and remainder exceptional paths are outside that extractor.

For an eligible reduction let `⊗` be the operator, `e` its identity, `P` the previously reduced prefix and `A` the next chunk's partial accumulator. The invariant is `sequential = P ⊗ A`. The empty case checks `P ⊗ e = P`. The step checks both syntactic operand orders on arbitrary words. For instance,

```text
sequential ⊗ x = P ⊗ (A ⊗ x)
x ⊗ sequential = P ⊗ (x ⊗ A)
```

The ten base and step checks cover wrapping addition and multiplication, bitwise AND, OR and XOR. The partition checks establish a valid worker count, quotient and remainder, endpoint coverage, adjacency, nonempty intervals and the modular arithmetic of endpoints crossing zero. Together these support induction over a finite sequence of chunks. An empty outer range retains its original seed.

The validator requires the worker term to be independent of the accumulator and free of calls, allocation, partial operations and I/O. It checks the actual capture layout, identity, private frame, interval loop, partial result, partition code, dispatch and sequential combination. The proof assumes each worker computes its assigned subrange with immutable captures and that dispatch and join work as specified. No formalization of POSIX thread scheduling or C concurrency is included.

### Collector

Use an arbitrary directed graph with roots `R`, marked objects `M` and gray objects `G`. For every root-containing successor-closed set `H`, the intended marking invariant is

```text
R ⊆ M ⊆ H
G ⊆ M
successors(M ∖ G) ⊆ M
```

An abstract scan of `x ∈ G` adds its successors to `M`, puts newly marked objects on the worklist and removes `x` from gray. The checks establish the invariant pointwise for arbitrary vertices and each edge, including cycles. Each scan blackens exactly one previously nonblack object. On finite graphs this provides a decreasing measure, the number of objects not yet black. With no gray objects, the marked set contains the roots, is closed under successors and lies in every such set. This characterizes the least reachable set. Further checks concern sweep retention, list unlinking and root-stack capacity.

This is a graph-level argument. Its assumptions include a valid initial heap, complete roots, correct traversal of labels, child references and captures, no concurrent mutation and sufficient memory. Interface checks detect changes at selected C traversal sites. They do not prove those assumptions, memory safety of the C allocator or precise root liveness for every generated program. The instrumentation primitives `gc-live` and `gc-count` expose implementation details. The model does not claim equal counts across different memory management strategies.

### I/O

The modeled stream invariant is `logical = sent ++ pending`. Under a successful flush the pending prefix must precede child output. For a failed flush the model permits a prefix of the pending bytes to have been delivered, followed by failure. Other obligations cover writes, newlines, matching external requests and retaining an existing artifact after a failed publication.

A real counterexample motivated the runtime change. Given a pipe, `write` of `parent>` followed by a child writing `child` produced `child` first because the parent buffer had not been flushed. The runtime now publishes stdout before reads, forks and normal exit. The regression test observes the combined pipe. The model assumes coupled external responses, including process effects. It cannot guarantee the behavior of arbitrary native code run by a user program, the OS, physical output devices or out-of-resource conditions.

## Negative tests

The [integration tests](../tests/translation.lisp) corrupt both a compiler producer and separate C translations. They also change the runtime add operator, omit traversal of a label, omit a flush, corrupt the abstract GC transition, break a partition endpoint and drop pending bytes in the Horn model. These are checks on the sensitivity of the proof workflow. They do not replace the missing source-to-machine refinement proof.

