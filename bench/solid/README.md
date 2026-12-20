# Apple M6 3D solid benchmark

The original voxel scan and the column-counting optimization have different performance profiles. Compare the same algorithm first, then choose a method for single-query latency or batch throughput.

## Work

The [Lispect](volume.lisp), [C++](bench.mm) and [Metal](volume.metal) implementations sample a constructive solid geometry model, a ball with three offset orthogonal cylindrical bores. Each sample tests one voxel center against four squared distances. The output is the volume measured in occupied voxels. This measures implicit solid evaluation and reduction. It says little about mesh editing, polygon generation, CAD kernels or rendering.

Positions are centered integer lattice coordinates. The sphere radius is 7/16 of the side length and bore radius is 7/64. The offsets are 3, −5 and 7 voxels. All intermediate squared distances and counts fit in signed 32 bits for the tested sizes. The CPU Lispect program uses i64. Metal uses 32-bit arithmetic, with the partial counts summed into 64 bits by the host.

## Lispect 0.7 automatic discovery

The [ordinary CPU source](volume.lisp) is the only source of both automatic variants. The compiler finds the high-coordinate intervals, checks its [source-specific proof obligations](../../docs/intervals.md), and emits either CPU code or a generated Metal kernel. The manually written [column implementation](column.lisp) is a separate reference. The [handwritten Metal](column.metal) and [C++](bench.mm) implementations use the same interval geometry. The new C++ row uses the same binary32 square-root shortcut as ARM64 Lispect. The earlier C++ row uses ten integer steps. Every row computes the same integer count.

### Single-model latency

Median wall time in ms, 15 interleaved trials. Smaller is faster. The CPU launchers create and join workers for each invocation. The GPU rows include command submission, waiting and CPU summation of the shared buffer. The [full results](results-auto-0.7.txt) give minimum, median, maximum, setup and GPU-only timing.

| Program | 64³ | 256³ | 512³ |
| --- | ---: | ---: | ---: |
| Original Lispect CPU, one | 0.2643 | 12.2019 | 93.8070 |
| Original Lispect CPU, up to four | 0.2545 | 4.2994 | 30.5760 |
| Automatic Lispect CPU, one | 0.0043 | 0.0472 | 0.1820 |
| Automatic Lispect CPU, up to four | 0.0043 | 0.0482 | 0.0947 |
| C++ i32 voxel scan, four | 0.1049 | 1.9110 | 14.5415 |
| C++ integer columns, four | 0.0435 | 0.0758 | 0.1945 |
| C++ hardware sqrt columns, four | 0.0434 | 0.0482 | 0.0867 |
| Handwritten Metal columns | 0.2816 | 0.4842 | 0.4104 |
| Manual Lispect GPU columns | 0.2723 | 0.5410 | 0.4457 |
| Automatic Lispect GPU | 0.2816 | 0.5328 | 0.6348 |

At 512³, the one-thread speedup versus the same Lispect source with `--no-interval` was 515×. With up to four CPU threads it was 323×. Tuned four-thread C++ had the lowest large-grid median. C++ ranged from 0.0801 to 0.1051 ms and automatic four-thread Lispect from 0.0890 to 0.1378 ms. A 500× advantage over those optimized competitors was not observed. At 64³ the projected Lispect CPU job runs a single worker. C++ always launches four, so the small-grid comparison includes different launch costs.

### Throughput of 16 different 512³ models

Each trial evaluates the same 16 pairs of radii. Each CPU row submits 16 independent calls and the GPU rows submit a single command buffer. Times are ms per model from ten rotated trials, including waits and readback.

| Program | Min | Median | Max |
| --- | ---: | ---: | ---: |
| Original Lispect CPU, four | 30.4464 | 35.7110 | 43.4294 |
| Original C++ i32 voxel scan, four | 14.5615 | 16.2956 | 16.4354 |
| C++ integer columns, four | 0.1843 | 0.2024 | 0.2065 |
| C++ hardware sqrt columns, four | 0.0822 | 0.0899 | 0.0933 |
| Automatic Lispect CPU, four | 0.0896 | 0.0956 | 0.0997 |
| Handwritten Metal columns | 0.0165 | 0.0539 | 0.0912 |
| Manual Lispect GPU columns | 0.0157 | 0.0385 | 0.0829 |
| Automatic Lispect GPU | 0.0179 | 0.0356 | 0.0602 |

Automatic GPU throughput was about 1,003× the original Lispect CPU voxel loop and 2.53× tuned four-thread C++. The first comparison combines a change of algorithm, device and submission strategy. The handwritten and generated GPU ranges overlap substantially. A repeatable win over handwritten Metal is not established. These are ratios of rounded medians, without confidence intervals.

### Method and reproduction

```sh
make bootstrap
make benchmark-metal
```

Run on a Metal-capable Mac with Make, Clang and Z3. [build.sh](build.sh) compiles the original and automatic CPU paths and emits the shader descriptors. [The harness](bench.mm) uses the same runtime for the GPU rows. The release reproduced the measured CPU C and Metal host/shader files byte for byte. For single-model timings only, run `bench/solid/build.sh` followed by `target/solid/benchmark bench/solid/volume.metal bench/solid/column.metal`.

Apple M6, arm64 macOS 27.2.1, Clang 21.0.0, `-O3 -march=native`. The runner rotates variants with a stride coprime to the variant count. The ten-trial batch medians average the two middle samples. All 720 single-query and 1,760 batch results including warmups matched the independent three-loop coordinate oracle. The three fixed volumes were 71,980, 4,512,404 and 36,046,920. No timed answers failed or were retried. A separate 30-case boundary check included both automatically derived paths. [First experiment](results-auto-first.txt) records the earlier wide-integer worker before narrowing and adding the faster C++ reference.

One-time device setup took 55.77 ms and the automatic Metal pipeline took 61.58 ms to create. Other pipelines benefited from caching. Times exclude process and pipeline startup, proof search, compilation and initial buffer allocation. These numbers cover volume queries. They do not measure meshing, CAD editing or rendering.

## Historical Lispect 0.6 GPU results

The [generated voxel kernel](voxel.lisp) evaluates the same predicate as [handwritten Metal](volume.metal). The second implementation changes the algorithm. For any fixed x and y the sphere yields one integer interval in z. The vertical bore can remove it entirely. The other two bores share a z center, so their union removes at most one clipped interval. [Lispect](column.lisp), [C++](bench.mm) and [handwritten Metal](column.metal) all implement the column version. It is a manually written algorithm, not an automatic compiler rewrite.

### Single-query latency

Times are median milliseconds over eleven warm runs per row with rotated order. Wall time includes dispatch, synchronization and readback. Each size has one warmup. All 396 results, including warmups, matched the independent coordinate oracle. See [full min/median/max timings](results-metal-0.6.txt).

| Program | 64³ | 256³ | 512³ |
| --- | ---: | ---: | ---: |
| Lispect CPU i64, one thread | 0.1679 | 10.6853 | 82.7631 |
| Lispect CPU i64, up to four | 0.1645 | 4.3028 | 30.7920 |
| C++ i64, one | 0.1580 | 10.6028 | 82.2698 |
| C++ i64, four | 0.1063 | 4.2120 | 29.9541 |
| C++ i32, one | 0.0884 | 5.8707 | 47.2481 |
| C++ i32, four | **0.0701** | 1.9066 | 14.5450 |
| Handwritten Metal, voxel | 0.1446 | 1.4417 | 6.6498 |
| Lispect Metal, voxel | 0.1449 | **1.3224** | **6.4759** |
| C++ i32, four, columns | **0.0264** | **0.0693** | **0.1914** |
| Handwritten Metal, columns | 0.1290 | 0.4842 | 0.5667 |
| Lispect Metal, columns | 0.1292 | 0.5502 | 0.6294 |

At 512³ the occupied volume was 36,046,920 voxels. The generated voxel kernel took 6.1592–6.6530 ms against 6.4170–7.0693 ms for handwritten Metal. The ranges overlap. The GPU execution intervals alone were 5.4433 ms and 5.7868 ms at the median. The generated version was 2.25× faster than four-thread C++ i32 and 4.75× faster than four-thread Lispect on the original voxel workload.

The smaller column workload is particularly sensitive to GPU launch and synchronization time. CPU C++ columns won for single queries on all three grids. At 512³ the two column kernels had the same 0.0306 ms median GPU execution interval. The [earlier development run](results-metal-initial.txt) illustrates how much the host latency can vary. The final run uses proof-based guard removal on aligned grids and varies the order between trials.

### Throughput of 16 different 512³ solids

Each trial varies radius from 209 through 224 and bore from 41 through 56. GPU variants encode 16 dispatches into one command buffer and wait once. CPU variants process all 16 sequentially, creating and joining their four threads per query. This models the actual CPU launchers, without a persistent CPU thread pool. Timing includes host submission and accumulation, excludes one-time pipeline creation and buffer allocation, and divides each batch time by 16. The seven measured trials plus one warmup across seven variants checked 896 answers.

| Program | Min ms/query | Median ms/query | Max ms/query |
| --- | ---: | ---: | ---: |
| Lispect CPU i64 voxel, four | 30.2368 | 30.5455 | 31.0323 |
| C++ i32 voxel, four | 14.5662 | 14.6002 | 14.6569 |
| Handwritten Metal voxel | 1.8743 | 2.4936 | 2.5923 |
| Lispect Metal voxel | 1.8562 | 2.3534 | 2.4007 |
| C++ i32 columns, four | 0.1839 | 0.1887 | 0.1936 |
| Handwritten Metal columns | 0.0307 | **0.0452** | 0.0687 |
| Lispect Metal columns | 0.0330 | 0.0466 | 0.0773 |

The approximately 655× ratio is 30.5455 / 0.0466. It combines the algorithm change, GPU execution and amortized dispatch. On the same column algorithm Lispect Metal achieved 4.05× the throughput of four-thread C++ and was close to handwritten Metal. Neither the 500× threshold nor a win over handwritten Metal is guaranteed. The approximately 13× same-algorithm voxel speedup compares batched Lispect CPU and GPU rows.

### Earlier comparison method

```sh
make bootstrap
make benchmark-metal
```

These commands now run the expanded 0.7 suite. The runner compiles shaders through the system driver at runtime. For just the single-query comparison, omit `--batch` when invoking `target/solid/benchmark bench/solid/volume.metal bench/solid/column.metal` after `bench/solid/build.sh`. The [build script](build.sh) uses the standalone compiler, and the [C wrapper](wrapper.c) invokes its emitted CPU function directly. The [Objective-C++ runner](bench.mm) uses the same [Metal runtime](../../compiler/lispect-metal.h) for both generated and handwritten kernels. A missing device or failed check stops the run.

The final run used Apple M6, macOS 27.2.1 arm64 and Apple Clang 21.0.0. Device setup took 54.79 ms. Individual pipeline setup ranged from 0.10 to 42.78 ms and is cache-sensitive. Each single-query test updates the constants and reduces per-SIMD partial counts from shared memory. There is no discrete GPU copy. Input and output allocation occur outside the timed sections. GPU timestamps are reported separately. Input bounds, signed arithmetic, load validity, output ownership and reduction capacity are checked by the Lispect backend. The [seven column lemmas](../../proof/metal.lisp) check the integer interval model. Hardware checks also exercised 513 non-symmetric matrix transforms, eight nonuniform launch sizes and 30 boundary solids for both generated kernels. No measured samples were retried, skipped or failed. The final compiler emitted byte-identical host/shader sources for the four timed or validated modules.

## Historical CPU timings for 0.4 and 0.5


Median wall time per volume query in ms. Smaller is faster. Original and updated runs are separate interleaved experiments. See [original samples summary](results-0.4.0.txt) and [updated samples summary](results-updated.txt) for minima, maxima, GPU timestamps and setup costs.

| Grid | Occupied | Lispect 0.4 one thread | Lispect 0.4 up to four | C++ i64 four | C++ i32 four | Metal including host |
|---|---:|---:|---:|---:|---:|---:|
| 64³ | 71,980 | 7.835 | 0.162 | 0.093 | **0.056** | 0.364 |
| 256³ | 4,512,404 | 496.168 | 4.337 | 4.232 | 1.911 | **1.606** |
| 512³ | 36,046,920 | 4,077.999 | 30.925 | 30.099 | 14.559 | **7.117** |

| Grid | Updated Lispect one | Updated Lispect up to four | C++ i64 one | C++ i64 four | C++ i32 four | Metal including host |
|---|---:|---:|---:|---:|---:|---:|
| 64³ | 0.252 | 0.252 | 0.238 | 0.126 | **0.073** | 0.176 |
| 256³ | 10.939 | 4.298 | 10.696 | 4.221 | 1.902 | **1.368** |
| 512³ | 84.743 | 30.614 | 83.818 | 30.353 | 14.642 | **6.804** |

In the updated 512³ run Metal took 6.344–7.232 ms and Lispect with four threads took 30.584–33.940 ms. The ratio of medians is about 4.5×. Four-thread C++ i64 took 30.128–31.332 ms. Its range overlaps Lispect's, so the small median gap does not establish a reliable CPU winner. At 256³ the GPU lead over i32 C++ is smaller. At 64³ dispatch and synchronization dominate.

The 0.4 single-thread compiler used a large shared GC root frame for the inner loop. The updated compiler uses private, allocation-free numeric temporaries for eligible reductions even when it launches no threads. The one-thread median dropped by about 48× on the largest grid. This is a code-generation change. Thread count for that comparison stayed at one. The updated run used a development build. Its emitted C for both job counts matched the final 0.5 compiler byte for byte. The final runtime also adds allocation size guards unrelated to this allocation-free kernel.

