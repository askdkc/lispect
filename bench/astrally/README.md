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

## Apple silicon and Metal

Use the sibling Astrally checkout with its finish, MLX and test dependencies.
Build Lispect first so that the native compiler matches the Metal runtime.
The runner selects this checkout and stops if the compiled paths are missing.

```sh
make bootstrap
../astrally/.venv/bin/python -B bench/astrally/metal.py
```

[Recorded trials and source hashes](metal.json) on Apple M6, macOS 27.2.1,
Python 3.12.14 and NumPy 2.5.5. Each row uses the median of six warm trials
in rotating order. Times are milliseconds at the Python caller, including
packing, submission, waiting and readback. Device timings in the JSON cover
only the command buffer. Cached library and pipeline setup took 26.6 ms for
finish and 2.3 ms for edges, outside the measurements. An uncached first
use also builds and verifies native code. Reruns write target/astrally/metal.json.

### Exact distance to a 4K target contour

| Synthetic input | Existing Lispect CPU | Same rectangles on parallel CPU | Lispect Metal | Existing CPU / Metal |
| --- | ---: | ---: | ---: | ---: |
| 200 seeded sites | 75.268 | 0.435 | 0.714 | 105.5× |
| Circle | 82.305 | 1.391 | 1.195 | 68.9× |
| 3,600 seeded sites | 70.808 | 4.017 | 2.675 | 26.5× |
| Stripes against a distant rectangle | 1231.556 | 0.536 | 1.111 | 1108.4× |

Given a mask and flat indices, all three paths return the same int64
squared distances in input order. The first three cases have 43,200 query
pixels each. The last has 518,400. The old CPU search visits rows until
their vertical distance rules out a better match. Large separations make
it expensive. The new paths merge adjacent equal horizontal runs into
filled rectangles and minimize the distance to the nearest point in each.
The 1108× result depends on this algorithm and the input geometry. Four
rectangles suffice for the outlined box. The matched parallel CPU is faster
there. At 3,600 sites the GPU beats the same algorithm on CPU by 1.50×.
Automatic selection uses the CPU for up to 16 million query/rectangle pairs.

The complete two-way `compare_ids` call on the stripes includes extracting
both contours, area, centroid and Chamfer measurements. It took 1279.29 ms
on CPU, 1271.96 ms with the previous Metal path and 13.00 ms with the new
Metal path (98.4× relative to CPU). The prior Metal control disables the
new compressed search. All three returned identical scores.

For a smaller displacement, the [existing Astrally benchmark](registered.jsonl)
uses its eyes-v1 image with a three-pixel shift. One-way contour distance
at 2960 × 4188 took 14.17 ms on CPU and 5.23 ms on Metal (2.71×). This
measures Astrally's full backend selection, including its existing local
search. The seven measured trials had zero error. Run the comparison from the Lispect directory.

```sh
LISPECT="$PWD/target/selfhost/lispect" LISPECT_RUNTIME_DIR="$PWD/compiler" \
  ../astrally/.venv/bin/python -B ../astrally/tools/benchmark_metal.py contour masks
```

### Finishing

| Workload | Existing CPU | Lispect Metal | Existing CPU / Metal |
| --- | ---: | ---: | ---: |
| 1080p range validation and pixel counts | 1.907 | 1.171 | 1.63× |
| 4K range validation and pixel counts | 7.525 | 3.190 | 2.36× |
| 4K readback verification, black and duplicate checks, identical frames | 9.780 | 4.025 | 2.43× |
| Three 1080p EXR frames, complete finish | 239.721 | 208.077 | 1.15× |

The range trial includes NumPy finite/half-range validation on the CPU and
uses the shared eight-job counter with an already rounded alpha plane. The
GPU combines validation and counts in one pass over binary32 words. It uses
the exact round-to-even threshold for alpha. The readback trial starts with
interleaved half arrays on both sides. When the first pixel changes, forcing
a full GPU scan takes 3.96 ms at 4K versus 1.69 ms on CPU. The production
path detects early changes and verifies every saved word on CPU in 1.70 ms.

The complete render uses the same gradient, fade and silent mix as the
earlier benchmark. Metal saves and reopens a single interleaved RGBA plane.
Timing includes this layout change, EXR I/O, validation, audio and reporting.
All three EXRs, frames.json and mix.wav matched by SHA-256 on every trial.
No Blender rendering or full film was timed.
