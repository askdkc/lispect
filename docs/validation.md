# Validate a change against reviewed requirements

Use the source build in a trusted environment. Validation runs the candidate
with your permissions. It needs Z3, shasum, mktemp, rm, rmdir and timeout.

```sh
cp examples/clamp.lisp target/candidate.lisp
target/arm64/lispect --json validate --baseline-file examples/clamp.lisp \
  --requirements examples/clamp.checks --reference target/candidate.lisp
```

Change the argument index from 0 to 1 in the copy. The function still satisfies
the theorem but the executable uses the default input and fails the cases.

File mode trusts the two files provided by the caller. Keep them outside
the candidate's editing scope. For CI, pin a reviewed commit containing the
source and manifest and use a trusted compiler. Run from the Git root with
repository-relative paths.

```sh
target/arm64/lispect --json validate --baseline "$REVIEWED_COMMIT" \
  --requirements examples/clamp.checks examples/clamp.lisp
```

Git mode rejects any change to the manifest. Review intentional specification
changes separately and select a new baseline. The compiler compares the reader
trees of function signatures and preconditions, theorems, macros, contract
clauses, invariants and assertions. Each old occurrence needs a match with
the same owner. Formatting and comments can change. Adding a precondition to
a previously unrestricted function changes its signature here. The candidate
must prove the retained rules.

This conservative comparison can flag safe refactorings. It cannot detect
every semantic change, such as moving an assertion inside a different branch
of the same function or changing a helper used by a theorem. Define expected
behavior independently and cover the public interface.

## Manifest

Use unique identifiers, at least one named theorem present in both versions,
and at least one case.

```lisp
(theorem already-in-range)
(case negative ("-1") "0\n")
(case passthrough ("37") "37\n")
(case upper ("140") "100\n")
(mutant discard-valid clamp lo already-in-range)
```

* A case specifies argument strings and exact stdout. Each invocation has
  empty stdin and a ten-second timeout. It must exit zero with empty stderr.
  Use small, deterministic text fixtures.
* A mutant temporarily replaces a named function body with one expression,
  keeping its signature and leading contracts. The specified theorem must
  fail with E_PROOF. A surviving mutant, a type error, a different failed
  rule or a solver error fails validation. The source stays unchanged.
* The native CLI builds from the same in-memory source it inspected, using
  `build --verified` in a fresh directory. `--reference` also checks the same
  examples on the ARM64 reference encoder. Neither binary is retained. JSON
  includes source, baseline, manifest and executable SHA-256 values plus
  exit status and output streams.
* Require a successful command and `complete: true` with scope `manifest`.
  Early errors may emit only a diagnostic on stderr. Later checks can be
  skipped after failure. Success covers the listed requirements only.
  `reasoning` reports `task_completion_checked: false`. Its `finish` only
  ends the revision loop.

## Optional suite runner

Python 3.9+ supports these commands. Only validate can report completion.

```sh
tools/lispect-suite --jobs 2 preview examples/clamp.lisp examples/verified.lisp
tools/lispect-suite --jobs 2 validate --baseline "$REVIEWED_COMMIT" examples/clamp.lisp
tools/lispect-suite cl examples/squares.cl
tools/lispect-suite diff --oracle ./reference --inputs vectors.json candidate.lisp
```

Preview reuses successful verification summaries for identical source, compiler
and Z3 bytes in a trusted local cache under target/proof-cache. The unit is one
typed file. The cache cannot capture all environmental changes. Validate always
uses fresh builds. Batch validation uses sibling .checks files and both ARM64
encoders. Independent files run concurrently up to the worker count.

The CL command compares a standalone .cl program's nonempty output and
successful exit with SBCL without init files. Use deterministic scripts with no
external side effects. This samples behavior of the AOT subset, separate from
the stateful CL image.

For diff, supply a trusted reference executable taking the same signed integer
arguments. Each JSON input row is an argument list. For example,
`[[0],[1],[535]]` tests three invocations. On disagreement the runner tries
smaller magnitudes one argument at a time, replays the failure and prints a
candidate regression case. This greedy reduction may miss smaller witnesses.
Review the oracle, input domain and ID before adding the case.

## Runtime regression measurement

```sh
python3 bench/native/compare.py ./old-lispect target/arm64/lispect --runs 60 > times.json
```

The runner builds identical sources and checks bytes and every output. It
alternates fresh processes after two warmups, excluding compilation and proofs.
Results include median and p95 wall time, raw samples and peak RSS from a
separate run. Batch times cover 256 models. The default failure threshold is a
5% increase in median time on any workload. Set `--max-slowdown` to select
another fraction. Host load affects short timings even for identical binaries.

Add `--extended` to include two more workloads. The arithmetic series
uses runtime bounds, coefficients and seed. Its 10,000,000,512 iterations
make a scalar baseline expensive, so start with `--runs 9`. The list test
builds 500,000 cells, forces a collection with the complete list live and
then sums every element. Compare `peak_kib` as well as elapsed time.
The series can use a constant-time formula, so its speedup grows with the
range and does not predict the performance of other folds.

For real text inputs, compare against a compiler saved before the string
optimizations. The older compiler can spend several seconds copying the
growing prefix on each run.

```sh
python3 bench/native/text.py ./old-lispect target/arm64/lispect --runs 5 > text-times.json
```

The runner escapes the compiler source for an HTML text node, percent-encodes
it as a URI component, encodes the ANSI report as a JSON string and converts
the report from TSV to quoted CSV. To time just percent encoding and CSV,
add `--workloads percent-encode report-csv`. It checks every byte against Python's
standard library. Times include file reads, process startup and output.
Compilation and oracle generation are outside the measurements. The
runner alternates order after one warmup and reports raw samples and
medians. Speedups are specific to these transformations and file sizes.

## ARM64 stack and control-flow checks for native modules

Lispect runs these checks automatically when its Darwin ARM64 object
emitter lowers typed native modules (`--unit`) and port functions
(`--port`). They execute before the object writer. The checker reads
the ARM64 instruction words after branch patching and compares storage
effects with the typed blocks. It does not run the program being built.

| Diagnostic | Rejected condition |
| --- | --- |
| `E_TRANSLATION` | Frame setup, teardown, address or size calculation, stack probes, pointer spill, or a direct block transfer disagrees with the expected lowering. |
| `E_LIFETIME` | Two live SSA values occupy the same slot, or a returned pointer can be traced to local stack storage through SSA copies, casts, offsets, selections or block arguments. |
| `E_ALIAS` | A slot falls outside its frame region, or the decoded range of a fixed allocation overlaps live storage or scratch space. |
| `E_LOOP` | A jump re-enters the entry block, a probe has an invalid counter, or a repeated constant-size allocation fails to advance the stack by its aligned size. |

For a positive constant size outside the entry block, the checked
transition is `SP_after + roundUp(size, 16) = SP_before`. The result must
be the new SP. This invariant applies to each visit, including through
a back edge. A fixed frame address fails this check even if a single
iteration would produce the right value. Variable-size allocations
must match the checked multiply, alignment and page-probe sequence.

Run the small regression suite on Apple silicon from the repository root
with a native Lispect host. It needs no Emacs binary or source checkout.

```sh
sh tests/emacs-standalone-native.sh /absolute/path/to/lispect
```

The suite runs `tests/emacs-stack-list.lisp` through a small reference
interpreter and the ARM64 object emitter and linker. The interpreter
models cells by identity, independent of physical addresses. The four
result bits check the value observed after an aliased write, the alias
itself, survival of the previous cell's field and distinct object
identities. The expected mask is 15. The historical fixed-slot bug
returns 3. The test also builds a private faulty emitter and requires
rejection before it can create an object file.

These are targeted checks. The interval check uses the compiler's
liveness information. Pointer provenance is conservative at joins
and does not follow arbitrary loads, foreign calls or heap lifetimes.
The reference interpreter supports only the fixture's instruction
subset. These checks do not establish termination or full semantic
equivalence of all ARM64 output. They do not cover handwritten assembly,
the ordinary Lispect host backend, ELN emission or previously built apps.

### macOS GUI redisplay

In a logged-in Apple silicon desktop session, run the built application through
both clean startup modes with an isolated home directory.

```sh
python3 -B tests/emacs-gui.py "/path/to/Lispect Emacs.app"
```

The test renders several faces on each line and requests a 72-column,
27-row frame. It checks that the frame dimensions settle, that both
startup modes complete Metal blits, and that `LISPECT_METAL=0` uses
the CPU copy. Each run must process the exit timer and stay within 5%
of one core over six idle seconds. Batch startup skips AppKit drawing.

The standalone native suite also runs `tests/emacs-nested-aggregate.lisp`.
It writes and reads all four coordinates of a nested rectangle. Dropping
the second field index used to corrupt the rectangle AppKit received,
triggering repeated resizing and redisplay while the editor was idle.
