# Astrally finish benchmark

Use the sibling Astrally checkout and its Python environment with NumPy,
OpenEXR and OpenTimelineIO. Run from Lispect with Clang and Z3 available.

```sh
make bootstrap   # if target/selfhost/lispect is absent
../astrally/.venv/bin/python -B bench/astrally/run.py
```

The runner selects this compiler, a private cache under target/astrally and
Astrally's tools/benchmark_finish_counts.py. A missing shared or C++ path
fails the run. Measurements go to target/astrally/finish.json.
The [sample](finish.json) uses arm64 macOS, Apple Clang 21, Python 3.12.14
and NumPy 2.5.5. Times are milliseconds, median of six rotated trials
after warmup. A cold library load including proof and build took 454 ms
in this sample, outside the timed trials.

| Workload | Original NumPy | Per-channel NumPy | Previous C++ | Shared Lispect |
| --- | ---: | ---: | ---: | ---: |
| 1920 × 1080 counts | 24.82 | 5.13 | 1.15 | 0.383 |
| 3840 × 2160 counts | 98.74 | 20.46 | 4.54 | 1.402 |
| Finish three 1080p frames | 340.61 | 292.22 | 280.05 | 230.43 |

The direct baseline for the change is the previous bundled C++ implementation.
Counts use seeded synthetic RGB32F and rounded alpha16F, including foreign
call overhead. The new sum uses up to eight threads. The render comparison
also includes the new black and duplicate predicates. Each take reads a
synthetic EXR gradient with partial transparency, applies a fade, writes
three master frames and a silent mix, and runs ordinary Astrally checks.
The separate comparison of SHA-256 hashes for the three EXRs, frames.json
and mix.wav happens outside timing. The 17.7% wall-time reduction is specific
to this recipe. Blender, Metal and a full production were not measured.

| 1080p predicate | First pixel | Middle | Last | No early exit |
| --- | ---: | ---: | ---: | ---: |
| Black, previous full scan | 11.794 | 11.777 | 12.096 | 11.915 |
| Black, shared | 0.00069 | 0.290 | 0.580 | 0.557 |
| Duplicate, previous full scan | 5.443 | 5.460 | 5.513 | 5.480 |
| Duplicate, shared | 0.00104 | 0.993 | 1.981 | 1.877 |

The first case places a positive or changed green component at pixel zero.
For the two fast first-pixel timings each trial averages 256 calls. The final
column uses black or identical inputs. Only early exits reach 500× here.
Both signs of zero compare equal. All-negative frames remain distinct from
black. These checks run after finite-range validation and EXR readback.

The [shared library interface](../../docs/shared.md) replaces the private
adapter used in the [earlier one-thread experiment](sample.json).
The original bridge.c and counts.lisp are historical fixtures. Astrally
builds its own direct/finish_counts.lisp with the new compiler.
