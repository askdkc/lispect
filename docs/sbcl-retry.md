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
