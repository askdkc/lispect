# Groonga 16.1.8 on Darwin ARM64

This optional port works with an existing Release build made with the
Lispect ARM64 launcher. The base build uses Clang to parse the C and C++
sources and produce the input IR. Lispect emits the machine code. The port
adds four objects produced by Lispect with no external compiler on PATH.
The Darwin linker builds a separate library. It leaves the original Ninja
objects and installed Groonga untouched.

The layout and the list of source files are pinned in [sources.json](sources.json).
The files in this directory adapt Groonga's select, load, index and logging
interfaces. They carry the upstream copyright notices and are distributed
under the [GNU Lesser General Public License, version 2.1 or later](COPYING).
These changes were made on 2027-01-02 for the Lispect ARM64 port.

* `abi.lisp` provides the native interface and manages cursor, mapping
  and per-command scratch lifetimes.
* `select.c` checks the actual command, table, columns, indexes, sort
  order, output format and cache configuration before using specialized
  loops. Unsupported queries retain the ordinary implementation.
* `load.c` handles selected fresh scalar insertions. Updates, unsupported
  values and schema changes continue through Groonga's normal paths.
* `query-log.s` checks whether the logging fast path is legal. Public
  variadic logger calls, custom callbacks and active logs retain their ABI.

## Local verification

Use separate directories for the unmodified Clang build, the Lispect
build and the incremental port. The source, flags and loaded libraries
are checked. The port uses the same 191 C and 29 C++ object inventory as
the existing optimized build. See [the build settings](../../docs/native-ir.md).

```sh
make target/arm64/lispect-unit
python3 -B bench/native/groonga-direct.py "$DIRECT" "$PORT_BUILD"
python3 -B tests/groonga-direct.py "$CLANG_BUILD" "$PORT_BUILD" --source "$GROONGA_SOURCE"
python3 -B bench/native/groonga-search.py "$GROONGA_BENCH_DATA" "$CLANG_BUILD" "$PORT_BUILD" \
  --before "$DIRECT" --rounds 24 --load-rounds 6 --verify-index --report "$PRIVATE/run.json"
python3 -B bench/native/groonga-summary.py "$PRIVATE/run.json"
```

Use a private directory for the optional local corpus and raw report.
The comparison checks every response and reopens the final database
with the Clang build to check all three indexes.
