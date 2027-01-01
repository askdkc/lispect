# simdjson 3.13.0 on Darwin ARM64

The [runner](../../bench/native/simdjson.py) checks the supplied source
archive against its pinned digests. It builds the unmodified parser with
Clang and with Lispect's direct object emitter using the checked Clang
frontend output. It also links a copy of each parser with the **same**
optional port. The benchmark client is shared. An installed version can
be measured separately with `--installed`.

```sh
make target/arm64/lispect-unit
python3 -B bench/native/simdjson.py "$ARCHIVE" --work target/parser-bench --verify --rounds 24
```

The work directory must be empty or contain a prior build receipt.
Subsequent runs reuse matching objects. Four-way runs use multiples of
12 rounds to balance neighbouring executions. Use multiples of 20 with
the installed library as a fifth executable.

The port checks the layout and relocations of the two parser vtables.
The original implementations remain callable. Array shortcuts recheck
the input and decline uncertain splits. The minifier carries quote and
escape state across 64-byte blocks. It needs disjoint buffers and can
write up to the original input length. An unclosed string goes back to
the original parser with the source intact. Guard-page tests use no
trailing input or output padding.

Compare `direct_vs_clang` for the two unmodified parsers,
`port_vs_matched` when both use the port and `port_vs_clang` for the
combined change. These measure different effects. The upstream code and
the licensed source archive are supplied by the caller.
