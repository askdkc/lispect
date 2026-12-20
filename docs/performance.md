# Performance of the integer checksum

These measurements are historical results from 0.1. The 0.3 compiler implements parallelization in Lispect and uses a different runtime. Run the commands below to measure the current checkout.

On one Apple M6, the four-thread Lispect build took **5.931 ms** at the median to compute and print a checksum over 100 million counters. The single-thread build took **14.213 ms**. The 500× target depends on the comparison. This program exceeded it against a CPython loop when parallelized. It fell short on one thread and against optimized SBCL.

## Reproduce

From the repository root, with Make, Clang, Z3, Python 3 and a 64-bit SBCL on PATH, run the following.

```sh
make bootstrap
python3 bench/bench.py --iterations 100000000 --script-iterations 10000000 --runs 7
```

The [runner](../bench/bench.py) builds both Lispect binaries with `--verified` and compiles the SBCL program to a FASL before timing. The input size is a runtime argument. The native program, CPython and SBCL all perform the same integer work. For each counter `i`, mask `1664525*i + 1013904223` to 32 bits, XOR that value with its upper 16 bits, then add it to a signed 64-bit sum. The [Lispect source](../bench/mix.lisp) proves the sum stays between zero and `n × 2³²` for `0 ≤ n < 2²⁹`. Each printed answer is also checked against [Python](../bench/mix.py). The [SBCL baseline](../bench/mix.sbcl.lisp) declares fixnum types and uses speed 3, safety 0 and debug 0.

## Measurements

Apple M6, macOS 27.2.1 arm64, Apple Clang 21.0.0, Z3 5.4.1, CPython 3.9.6 and SBCL 2.6.11. Each row has seven measured fresh processes after one warmup. The runner rotates the execution order. Times include launch, input handling, computation, output collection and exit. The SBCL process loads the FASL, CPython starts with `-S`, and Lispect native executables need only their system libraries. Build and proof time are excluded. The zero-trip control shows the median launch and fixed costs. Those costs remain in the measured times.

### 100,000,000 counters

All programs printed `214747980183327845`.

| Program | Zero-trip ms | Min ms | Median ms | Max ms | Time / single-thread | Time / four-thread |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Lispect native | 2.060 | 14.000 | 14.213 | 14.365 | 1.00× | 2.40× |
| Lispect native `--jobs 4` | 1.861 | 5.789 | 5.931 | 6.121 | 0.42× | 1.00× |
| CPython loop | 8.155 | 6,468.644 | 6,593.968 | 6,629.686 | 463.95× | 1,111.75× |
| SBCL typed FASL | 11.097 | 40.329 | 40.695 | 41.188 | 2.86× | 6.86× |

### 10,000,000 counters

All programs printed `21474829453926644`. This historical comparison used the interpreter from 0.1 and both native builds. The current `run` command compiles a temporary executable, so its timings include compilation.

| Program | Zero-trip ms | Min ms | Median ms | Max ms | Time / single-thread | Time / four-thread |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Lispect native | 2.238 | 2.680 | 2.965 | 3.294 | 1.00× | 1.39× |
| Lispect native `--jobs 4` | 1.727 | 2.003 | 2.127 | 2.415 | 0.72× | 1.00× |
| Lispect script | 2.003 | 524.830 | 530.376 | 532.764 | 178.87× | 249.33× |

All timed and warmup samples passed. No retries or skipped implementations. Ratios use unrounded medians. Min and max show observed variation across these seven runs. They give no confidence interval for a different machine, workload or operating system load.

## Why this case is fast

A fold over independent integers gives Clang a counted loop with unboxed machine values. On this host the emitted assembly includes vector shifts, XORs and additions. The parallel compiler pass recognizes the associative sum and distributes intervals across up to four threads. No list allocation, external I/O or calls occur inside this loop.

```sh
target/selfhost/lispect asm bench/mix.lisp
target/selfhost/lispect emit-c --jobs 4 bench/mix.lisp
```

The comparisons against CPython and SBCL include different startup costs. The four-thread result also uses more cores than either baseline. Short scripts can spend most of their time starting the process. Programs dominated by allocations, recursion, serial dependencies or I/O need separate measurements. These results do not establish a general 500× speedup.
