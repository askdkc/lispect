# Lispect

English · [日本語](README.ja.md)

**Turn an AI coding mistake into a rule the next build enforces.**

Lispect is a statically typed Lisp for coding agents and their reviewers.
When an agent fixes a bug, write down what must stay true alongside the fix.
If a later edit breaks that rule, Lispect rejects the verified build and can
show the agent an input that explains why. The rule survives a new session,
a new model, or a change of maintainer.

Lispect also aims to make both compilation and execution as fast as possible
on Apple silicon. The [Mac release](https://github.com/askdkc/lispect/releases/tag/v0.10.0)
can compile its own source directly to ARM64 machine code. Version 0.10.0
adds [optional MLX support](docs/mlx.md) for tensor and image processing.
[See how it compares with Python, Common Lisp and C++](#benchmarks).

## Quick start

The native release requires an Apple silicon Mac running macOS 13 or later.
Download the binary and evaluate an expression.

```sh
curl -fLO https://github.com/askdkc/lispect/releases/download/v0.10.0/lispect-0.10.0-macos-arm64.tar.gz
tar -xzf lispect-0.10.0-macos-arm64.tar.gz
cd lispect-0.10.0-macos-arm64
./lispect eval '(+ 20 22)'
```

This prints `42`. You can also rebuild the compiler from the included source
without installing a compiler toolchain.

```sh
./lispect build compiler/lispect.lisp -o second
./second build compiler/lispect.lisp -o third
cmp second third
```

A silent `cmp` means the two generations are byte-for-byte identical.

### Make a regression fail the build

Suppose an agent fixes a percentage clamp that used to turn valid inputs
into zero. Save this as `percent.lisp` in the extracted directory.

```lisp
(defun percent ((x i64)) i64
  (ensures (and (<= 0 result) (<= result 100)))
  (cond ((< x 0) 0)
        ((> x 100) 100)
        (else x)))

(defthm keep-valid-percentages ((x i64))
  (requires (and (<= 0 x) (<= x 100)))
  (= (percent x) x))

(print (percent (arg-int-or 0 42)))
```

Install Z3 for proofs if needed (`brew install z3` with Homebrew), then build
and run the standalone executable.

```sh
./lispect build --verified percent.lisp -o percent
./percent 140
./percent 37
```

The outputs are `100` and `37`. Now change `(else x)` to `(else 0)` and run
`./lispect verify percent.lisp`. You may see a counterexample like this one.

```text
lispect: E_PROOF: keep-valid-percentages: theorem (counterexample to obligation: x=37)
```

Zero still satisfies the range check in `ensures`. The theorem catches the
regression because **every valid percentage must pass through unchanged**.
A verified build now fails. Restore `(else x)` to pass again.

### Interactive work

Run `./lispect repl` to try expressions. The REPL can infer types for
`(defun square (x) (* x x))`. Enter `(square 6)` to get `36`, then `:quit`
to exit. Source files require explicit signatures.

## Optional MLX support on Apple silicon

Lispect can run tensor operations with MLX, load SafeTensors weights,
crop and resize JPEG images, and read JSON. The v0.10.0 archive includes
the MLX build driver, runtime headers and [vision test](tests/vision.lisp).

To build the example, install Clang, Z3, MLX (including its headers,
native libraries and Metal shaders), json-c and jpeg-turbo. Run these
commands in the extracted directory, replacing `photo.jpg` with a local
JPEG. In a source checkout, run `make mlx` first. The test prints `OK`
on success.

```sh
tools/lispect-mlx check tests/vision.lisp
tools/lispect-mlx build tests/vision.lisp -o vision
./vision photo.jpg tests/vision.json
```

The executable needs MLX and its Metal shaders at runtime. It runs
without Python or Lispect. The compiler checks argument counts and
Lispect types. Proofs do not cover native library calls or GPU behavior.
See the [MLX guide](docs/mlx.md) for library paths and supported operations.

## How Lispect works

1. **Check the code.** `./lispect --json check percent.lisp` checks names,
   types and function calls without running the program.
2. **Prove the rules.** Lispect follows branches symbolically and asks Z3
   whether any allowed input can violate a contract, loop invariant or
   theorem. `./lispect --json verify percent.lisp` gives an agent the error
   location and, when available, a counterexample.
3. **Build a native executable.** `build --verified` requires the proof to
   succeed. The Mac compiler emits ARM64 directly by default. Use `--c` for
   Clang optimization. Programs built with `--jobs 4` use that route too.
   The finished program runs without Lispect or Z3.

## Design philosophy

**Keep the reason for a fix in the repository.** A test for `37` records
one failure. A theorem about every integer from 0 to 100 records what the
reviewer meant. Put verified builds in CI so each agent has to meet the
same requirement.

**Review the rule as carefully as the fix.** The example still allows
`(percent 140)` to return `0`. If inputs above 100 must return 100, make
that a separate claim. Proofs cover the stated properties and modeled safety
checks. Weakening a claim changes what the build guarantees.

[Language](docs/language.md) · [Proofs and limits](docs/verification.md) · [Native compiler](docs/arm64.md) · [Examples](examples/)

## Benchmarks

### Execution time across languages

The [checksum benchmark](bench/bench.py) mixes 100 million integers and
prints their sum. Every implementation returned `214747980183327845`.
We ran the comparison twice, changing only how Lispect compiled the loop.
The single-threaded build used direct ARM64 in the first run and Clang
in the second. The four-thread build used Clang in both runs.

| Implementation | Threads | Run 1 · default | Run 2 · `--c` |
| --- | ---: | ---: | ---: |
| Lispect 0.9.0 | 1 | 811.146 ms | 16.500 ms |
| Common Lisp (SBCL 2.6.11, typed and precompiled) | 1 | 43.224 ms | 41.089 ms |
| Python (CPython 3.9.6) | 1 | 7,475.764 ms | 7,055.964 ms |
| Lispect 0.9.0 `--jobs 4` | Up to 4 | 6.871 ms | 7.548 ms |

For this loop, **use `--c` for single-threaded speed**. SBCL beat the default
ARM64 build. With Clang, Lispect ran the loop in about 40% of SBCL's time.

Apple M6, macOS 27.2.1, Apple Clang 21. Each median covers seven fresh
processes after one warmup, including startup and output. Compilation and
proof time are excluded.

### Native compiler rebuild

The [rebuild benchmark](bench/arm64.py) used the same v0.9.0 binary and
compiler source for six paired builds on the same Mac. Median time was
**8.708 ms** for direct ARM64 and **7,940.565 ms** for C via Clang.
The 912× difference covers everything from compiler launch to the finished
executable, including the different checks each pipeline performs.

### 3D volume calculation

In the [Lispect 0.7 benchmark](bench/solid/README.md), Lispect automatically
converted a 512³ voxel scan into column counts. It took **0.0947 ms** per
model with up to four CPU threads. Hand-tuned four-thread C++ using the
same method took **0.0867 ms**. These are medians of 15 interleaved trials
on an Apple M6, excluding process startup.

[MIT License](LICENSE) © 2026 dkc
