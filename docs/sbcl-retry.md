# Retrying a stage 4 source read

With an updated ARM64 CL image, run the existing stage 4 entry from the
configured source tree. Keep its original build root and resume forms.
For a build that already has a resume script, use the following invocation
with the actual script path.

```sh
"$image" --trace --build-root="$(pwd -P)" --step-limit=1000000000 \
  --retry-source=src/code/show.lisp resume.lisp
```

For forms normally piped to `--stdin`, pass them via `--eval='...'` so the
terminal remains available. Use the exact disk path printed by LOAD or
OPEN, relative to the physical working directory or absolute. The first
matching source read prints `Retry point before`. The parent waits there
while a child finishes the invocation. On failure, edit the source and
press Return to retry. Use q or EOF to exit with failure. Success exits
both processes. Run `sh tests/cl-image/retry-source.sh "$image"` with an
absolute image path for a focused test.

The initial run still executes everything up to the selected read.
The option preserves the parent in memory, including native code and
dynamic bindings. Restart for changes to that prefix or the executable.
Disk writes by children persist. A failure later in the build retries
from the same read. This option does not select which targets to build.

## Retrying with an unchanged upstream tree

Pass `--retry-load=FILE` alongside `--retry-source=SOURCE` to load a local
compatibility file in the child immediately before reading SOURCE. This
requires an image with the retry adapter change. Generate the adapter files
from the repository root with `sh tools/sbcl-direct.sh "$tree" "$image" "$PWD/target/arm64/lispect" prepare 0` on a private stage 4 copy. Each attempt reloads
FILE from disk with the ordinary host readtable and CL-USER package.
Successful definitions remain visible to the child. The caller's dynamic
reader and package bindings are restored before reading SOURCE. Use a
separate file for the adapter. A failure in the adapter fails the attempt.

For the 208-object checkpoint, run this in the configured tree with
`repo` set to the physical Lispect checkout. The target adapter refreshes
only the affected host definitions. The observer reports errors without
handling them. Keep the selected retry path relative to the physical
build root. Do not restart an existing retry parent for adapter edits.

```sh
"$image" --trace --build-root="$(pwd -P)" --step-limit=1000000000 \
  --retry-source=src/code/show.lisp --retry-load=obj/lispect/arm64-target-adapter.cl \
  '--eval=(load "loader.lisp")' --eval="$(cat "$repo/compiler/sbcl/arm64-stage4.cl")"
```

Run `sh tests/cl-image/retry-adapter.sh "$image"` for the focused check.
The fixture changes only its own adapter and compares the original input
byte for byte after a retry. The earlier-stage files and saved target
objects must be kept in a separate checkpoint copy, since a child may
write the math journal or target files before failing.

## A later checkpoint within an open file

For a long target that repeatedly fails partway through, keep the
source checkpoint and add a second stop at a top-level stream read.
From the repository first run the preparation command above. The
initial adapter loads the host fixes. The first preparation copies the [late adapter](../compiler/sbcl/arm64-read-adapter.cl)
into the private tree. Later preparations preserve edits in that copy.
If the tracked adapter changes, compare it with the private copy before
retrying.

```sh
"$image" --trace --build-root="$(pwd -P)" --step-limit=1000000000 \
  --retry-source=src/code/show.lisp --retry-load=obj/lispect/arm64-target-adapter.cl \
  --retry-read=src/code/defsetfs.lisp --retry-offset=8169 \
  --retry-read-load=obj/lispect/arm64-read-adapter.cl \
  '--eval=(load "loader.lisp")' --eval="$(cat "$repo/compiler/sbcl/arm64-stage4.cl")"
```

The second stop occurs before the first nonrecursive
READ-PRESERVING-WHITESPACE of the specified file at or beyond the
given byte position. The default is zero. Match the absolute path or
the path relative to the physical build root. Choose an offset after
the previous form started and before the next read. At this SBCL
revision 8169 is the start of the THE expander before GETF.

The stream buffer, cursor, compiler state and already written part of
the output stream remain in the waiting process. On failure, edit
`obj/lispect/arm64-read-adapter.cl` and press Return. Disk changes to
the buffered source are not re-read. Use q at this prompt to return
to the outer retry if the earlier adapter needs to change. Use q
again to exit. EOF cancels both. Success exits all waiting processes.
Keep both prefixes immutable during a retry. Output files published
on disk can outlive the child.

The focused test is `sh tests/cl-image/retry-read.sh "$image"`.

## Running the Darwin ARM64 source host

For a full workspace image, use `--sbcl-source-host` from the first
invocation. The source loader owns the XC packages, and host CL:CONSTANTP
remains available while the cross compiler loads. The older 59-module
image does not accept this flag. Run on an isolated configured tree that
has the saved host objects. In the following example `tree` and `image`
are absolute paths. Run from the repository root.

```sh
repo=$(pwd -P)
sh tools/sbcl-direct.sh "$tree" "$image" "$repo/target/arm64/lispect" prepare 0
(
  cd "$tree" || exit 1
  test -e obj/lispect/arm64-advance.cl || printf '%s\n' '(in-package "CL-USER")' > obj/lispect/arm64-advance.cl
  exec "$image" --sbcl-source-host --trace --build-root="$(pwd -P)" --step-limit=1000000000 \
    --retry-source=src/code/show.lisp --retry-load=obj/lispect/arm64-target-adapter.cl \
    --retry-read=src/code/defsetfs.lisp --retry-offset=8169 \
    --retry-read-load=obj/lispect/arm64-read-adapter.cl \
    --retry-advance=obj/lispect/arm64-advance.cl \
    '--eval=(load "loader.lisp")' --eval="$(cat "$repo/compiler/sbcl/arm64-stage4.cl")"
)
```

With tracing enabled the source host prints `LOAD-NS` after successful
LOADs. The number is elapsed nanoseconds including decoding, execution,
nested loads and any time waiting for retries within that invocation.
Do not add nested times or count a `LOAD` start as a completion.
For the slowest completed host objects, run
`grep '^LOAD-NS .*obj/from-host/.*[.]lpc$' "$log" | sort -k2,2nr | head`.

The source host shares linked ARM64 entries with identical lowered text.
Each invocation supplies its own constant pool. The cache retains up to
4,096 entries and 16 MiB of combined input text and encoded word strings.
An explicit full GC clears the cache. Loaded functions retain their
references to live code.

## Advancing through a long prefix

Add `--retry-advance=obj/lispect/arm64-advance.cl` to the preceding
command on the single-threaded Darwin host. This option requires
`--retry-read` and a separate file for repairs. It is opt-in.

After the first configured stream checkpoint, the next file boundary
and the next nonrecursive file read after a minute in the same file
become new recovery points. An advancing point retains the stream
buffer. Its adapter is loaded **only on retry**. Put the new definitions
in the private adapter before pressing Return. After the following
successful advance those definitions belong to the retained prefix.
Maintain the corresponding source fix for future fresh runs. Do not
reapply earlier edits unconditionally in the next repair.

The terminal supervisor waits for completion via a pipe. The previous
advancing parent exits after the successor fork, so the number of
retained processes does not grow with the number of files. A failed
worker returns to the most recent parent. Use q there to return to the
initial stream checkpoint. The outer source checkpoint, when enabled,
remains available. EOF cancels the run. As with ordinary retry, disk
writes survive and the compiler does not skip any targets.

Run `sh tests/cl-image/retry-advance.sh "$image"` to verify multiple
advances, a repaired child, retained state and EOF.

## Retry the last LOAD in a group

For an interactive ARM64 host source group, select the first file to
checkpoint. Use an isolated configured tree. For example, the following
command replays 18 host objects once, then processes entries 19–43.

```sh
SBCL_ARM64_SOURCE_HOST=1 \
SBCL_ARM64_RETRY_LOADS_FROM=src/compiler/arm64/parms.lisp \
make sbcl-arm64-group SBCL_ARM64_TREE="$copy" SBCL_ARM64_IMAGE="$image" \
  SBCL_ARM64_PREFIX=18 SBCL_ARM64_END=43
```

The image option is `--retry-loads-from=FILE`. Each LOAD at the selected
depth replaces the retained parent before cache lookup, FASL decoding
or source reading. A nested LOAD belongs to its caller's attempt.
Check the first `Advanced checkpoint before` line. The path must match
a LOAD in this run. On failure fix the disk input in the copy and press
Return. The ordinary LOAD cache and file overlay still apply. Use
`SBCL_ARM64_RETRY_ADAPTER=obj/lispect/repair.cl` to load a separate
repair file on retry while leaving upstream sources unchanged. Preserve
the earlier repairs in the retained state and update the repair file
for the current failure. Disk side effects survive a failed child.

This mode applies to LOAD groups. Compile groups retain the original
group checkpoint. Keep the original group checkpoint when editing the
initial adapter or changing the group selection. A rolling LOAD session
cannot also use a source or stream checkpoint.

### Retry one form

The image accepts `--retry-each-form` with `--retry-advance=ADAPTER`.
For the stage 4 command above, this advances at each eligible top-level
stream read after the configured offset. For a LOAD session, use
`--retry-loads-from=FILE --retry-advance=ADAPTER --retry-each-form`.
This checkpoints each top-level source form or compiled component
at the selected LOAD depth. Each checkpoint incurs fork and
copy-on-write costs. Use this for repeated failures in long files.
These retries reuse the buffered source or decoded object graph.
Make the repair in ADAPTER. Restart to change buffered input.

### Measuring the cost

With `--trace --sbcl-source-host`, each `LOAD-STATS` line reports
elapsed nanoseconds in garbage collection (including sweep), native
link requests (including FASL links), code emissions on cache misses,
native units and separately compiled dynamic operand sites, in that
order. A unit can use an existing code mapping. GC time is included
in elapsed time. Nested LOADs are included in the caller's counters.
`WORK` records cumulative samples at input opens, advancing checkpoints
and exit. Compare samples within the same successful process lineage.
A worker's failed attempt does not update its parent.

Run the following benchmark from the checkout on macOS with a
configured ARM64 tree containing the first 18 host objects.

```sh
python3 bench/sbcl/retry-loads.py "$tree" "$image"
python3 bench/sbcl/retry-loads.py "$tree" "$image" --end 43 --repeats 1
```

The benchmark uses a separate APFS copy per mode. It injects a first-form
error in the last source, records initial time to failure and median
time from Return to the next prompt, then restores the original source
and times the successful retry through process exit. These measurements
exclude editing time. The speedup depends on how much preceding work
would have been repeated and how far the failed file gets before error.

## Keep a host across successful edits

For repeated edits after a successful host group, keep the initialized
host and the completed group in one terminal. Use a private copy of
the configured tree.

```sh
SBCL_ARM64_SOURCE_HOST=1 SBCL_ARM64_SESSION=1 \
make sbcl-arm64-group SBCL_ARM64_TREE="$copy" SBCL_ARM64_IMAGE="$image" \
  SBCL_ARM64_PREFIX=18 SBCL_ARM64_END=43
```

At `SESSION-READY`, enter one line of Common Lisp per request.
For example, after editing the last source in the copy, run

```lisp
(with-math-journal (in-host-compilation-mode (lambda () (load "src/code/misc.lisp"))))
```

The image flag `--work-session` enters this loop after the normal
file and eval arguments succeed. Every line runs in a worker. A
`SESSION-COMMIT` makes its definitions and mutations available to
the next request. A `SESSION-ROLLBACK` keeps the last successful
in-memory state. Output and disk writes cannot be rolled back. The
next request can load a repaired source, run checks, or process the
next file. Send `:quit` on its own line or close stdin to finish.
An unresolved failed request gives a failing exit status. Reserve
stdin for trusted commands. Do not combine this mode with retry flags.

Only use a committed prefix when it remains valid. Redefinition cannot
undo arbitrary side effects or rebuild earlier consumers of a macro.
Use the rolling file checkpoint for changes that need a clean prefix.
If the executable itself changes, rebuild and restart.

The end-to-end benchmark includes tool preparation, the initial host
and group, subsequent edits and the final shutdown. Each edit appends
a distinct marker to a private copy of the last file. Both modes must
print each marker. The cold comparison starts the same group afresh
for each edit. The session keeps its prior definitions.

```sh
python3 bench/sbcl/work-session.py "$tree" "$image" --edits 3
```

## Parallel Darwin target compilation

Use a private configured tree with its existing stage 1–3 inputs and
host FASLs. Prepare it as in the serial example. The source host must
include the Darwin worker services. Use an absolute image path.

```sh
repo=$(pwd -P)
sh tools/sbcl-direct.sh "$tree" "$image" "$repo/target/arm64/lispect" prepare 0
(
  cd "$tree" || exit 1
  exec "$image" --sbcl-source-host --trace --build-root="$(pwd -P)" \
    --xc-workers=4 --step-limit=1000000000 \
    --retry-source=src/cold/compile-cold-sbcl.lisp \
    --retry-load=obj/lispect/arm64-workers.cl \
    '--eval=(load "loader.lisp")' --eval="$(cat "$repo/compiler/sbcl/arm64-stage4.cl")"
)
```

The option enables the host's process operations. The adapter sets
SB-COLD's parallelism and installs the compatibility definitions. The
original PARALLEL-MAKE-HOST-2 in src/cold/compile-cold-sbcl.lisp forks a
native Lispect worker per target. The parent runs the compile-time
effects in order before forking the next worker. The bound must be
between 1 and 64. Choose it to fit the memory available for private
heap pages. Each worker uses its own stdout and stderr files in output/.

The parent must remain the same process until it reaps its workers.
Use a single source retry before the group. A moving checkpoint, work
session or read retry cannot own concurrent children. A retry reuses
the loaded host and reruns the target group. Keep the group's output
separate from serial builds. A receipt requires XC-PUBLISHED with the
expected source and object after the final rename, followed by a zero
exit status for that PID. Run `sh tests/cl-image/xc-workers.sh "$image"`
to test the process boundary and unlinking open worker logs.

For a retry in the same host, an uninterrupted prefix of successfully
joined objects can be reused. Verify the source, feature configuration,
adapter dependencies and object digests against the saved attempt first.
Set `sb-cold::*lispect-joined-prefix*` in the private retry adapter to a
list of `(source-path object-path byte-count)` records in target order.
Leave it NIL to start at the first target. The adapter matches each
record to the actual stem and checks the on-disk length. It runs the
upstream compile-time effects of the prefix before parallel compilation
resumes. XC-REPLAYED is a state restoration message. Keep the original
publication and successful exit records as the compilation evidence.
Start the suffix at or before the first changed dependency.
