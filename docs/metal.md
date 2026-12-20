# Native Metal kernels in Lispect

Use `emit-kernel` to [derive a kernel from ordinary code](intervals.md). A Metal module contains one `defkernel`. The [Lispect backend](../compiler/metal.lisp) typechecks it, proves its safety obligations with Z3, emits Metal Shading Language and generates an Objective-C++ launcher. Clang links the native executable against Foundation and Metal. At startup the Apple Metal driver compiles the embedded shader into a compute pipeline. A built program needs access to an Apple GPU, with no Lispect, Z3 or separate shader file at runtime.

## Try it

Run these commands from the repository root with Clang, Make and Z3 on PATH. Hardware execution requires macOS with Metal access. No offline `metal` tool is required.

```sh
make bootstrap
export PATH="$PWD/target/selfhost:$PATH"
lispect verify bench/solid/voxel.lisp
lispect emit-metal bench/solid/voxel.lisp > target/voxel.metal
lispect build --verified bench/solid/voxel.lisp -o target/voxel
./target/voxel 9 224 56
lispect run bench/solid/column.lisp 9 224 56
```

Both programs print `36046920`. The first evaluates each voxel. The second counts inclusive vertical intervals in the same solid. See the [comparison and timing methodology](../bench/solid/README.md).

Commands `check`, `verify`, `emit-metal`, `emit-metal-host`, `build` and `run` all enforce the kernel checks. `emit-metal` prints MSL. `emit-metal-host` prints a host translation unit that includes [lispect-metal.h](../compiler/lispect-metal.h). Use `LISPECT_RUNTIME_DIR` to locate that header outside the repository. The optional Cargo CLI embeds the header when building. The CPU `--jobs` setting does not control GPU parallelism.

## Type and memory model

```lisp
(defkernel reverse ((n i32 1 4096) (values (buffer i32)))
  (map i32)
  (grid n)
  (load values (- (- count 1) gid)))
```

* A uniform is `(name i32 minimum maximum)`. The bounds are inclusive signed 32-bit integers. List uniforms first, then input buffers. There are at most 128 parameters including up to 29 input buffers.
* The grid is a positive integer expression over uniforms, constants and total integer operations. The maximum is 268,435,456 elements. `gid` is the zero-based invocation index and `count` is the grid extent. These names exist in the body.
* `(buffer T)` is read-only, with exactly `count` elements. `(load input i)` reads the scalar, vector or matrix at index `i`. Stores are implicit. The API does not expose arbitrary pointer casts, in-place aliases, scatter writes or synchronization primitives.
* `(map T)` returns one output element per invocation. `(sum i32)` requires a contribution in [0, 4194303] per invocation. Even at 1024 lanes the largest subtotal fits a uint32. The shader computes partial sums with `simd_sum`. One lane writes each partial, then the host combines the partials into a 64-bit integer.
* Element types are `i32`, `int2`, `int4`, `float`, `float2`, `float3`, `float4`, `float2x2`, `float3x3` and `float4x4`. `bool` is an expression type. Scalar float syntax uses digits on both sides of the decimal point, an optional minus sign and at most 32 characters. Use `(float x)` to convert an i32.
* `let*` provides ordered immutable local bindings. Kernels use `if`, `and` and `or`. All loads must be independently safe, including loads inside branches. Arbitrary user calls and CPU effects are excluded.
* Integer operations include `+`, `-`, `*`, `min`, `max`, `logand`, `shl`, `shr`, signed comparisons and `isqrt`. Shifts require nonnegative input and a shift count from 0 through 30. The mask of `logand` must be nonnegative. Integer square root accepts 0 through 1,048,575.
* Vector and matrix constructors take scalar components or column vectors. Use `+` and `-` for matching shapes, `*` for componentwise vector multiplication, scalar scaling, matrix products and matrix-vector multiplication. `dot` accepts equal vector widths, `cross` requires two float3 values and `transpose` accepts a matrix. `(lane v i)` selects a component or column at a constant, checked zero-based index.

### Integer records and bounded minima

Use `int2` and `int4` to read two or four signed 32-bit words per record.
`(lane (load records gid) 1)` yields an i32. Each extracted word is
unconstrained in the proof. Bind a lane once in a `let*` when reusing it.
The integer vector types support loading, selecting, copying and extracting
lanes. Arithmetic operates on individual i32 lanes.

```lisp
(defkernel nearest ((n i32 1 4096) (points (buffer int2)))
  (map i32) (grid n)
  (ensures (and (>= result 0) (<= result 2147352578)))
  (min-over (i n)
    (let* ((xy (load points i))
           (x (logand (lane xy 0) 32767))
           (y (logand (lane xy 1) 32767))
           (dx (- x gid)))
      (+ (* dx dx) (* y y)))))
```

This computes the minimum squared distance from each `(gid, 0)` to the
masked points. The integer limit must be provably in 1..4096. Each index
from zero to limit minus one is visited. The compiler checks loads for an
arbitrary legal iteration and bounds the minimum by the interval of the
body. It makes no claim about which iteration wins. Nested minima and
minima in grid expressions or postconditions are rejected.

### Buffer files

The native launcher accepts the integer arguments followed by a file for each input. Files contain tightly packed native-endian 32-bit elements. Matrices are column-major. A float3 consumes 12 file bytes, and a float3x3 consumes 36. The runtime packs each three-element column into a 16-byte Metal slot and reverses the conversion for map results. File size is validated before dispatch. Sum results print decimal text. Map results go to stdout as packed binary.

```sh
lispect build examples/normals.metal.lisp -o target/rotate
python3 -c 'import struct; open("target/in.f32","wb").write(struct.pack("<6f",1,2,3,-4,5,6))'
./target/rotate 2 target/in.f32 > target/out.f32
python3 -c 'import struct; print(struct.unpack("<6f",open("target/out.f32","rb").read()))'
```

Expected output is `(-2.0, 1.0, 3.0, -5.0, -4.0, 6.0)`. [The transform example](../examples/transform.metal.lisp) also takes a different matrix for each vertex.

### Reuse and batch dispatch

Compile the emitted host as Objective-C++17 with ARC, `-Icompiler -framework Foundation -framework Metal`. Defining `LP_LIBRARY` excludes the CLI and `LP_PROGRAM` selects the generated descriptor factory name. See [the benchmark](../bench/solid/bench.mm) for usage. Construct an `lp::Kernel`, call `prepare` with the integers and packed inputs, then call `dispatch`. For a map, use `download` after completion. For sums without input buffers, `batch` can submit multiple parameter vectors of the same extent, each with a disjoint output slice, in one command buffer. Each call is synchronous. Use separate instances for concurrent host access.

### Synchronous shared-memory calls

`kernel.dispatchShared(params, {{pointer, bytes}, ...}, &gpuMs)` validates
the grid and exact device strides, borrows immutable inputs until completion
and returns a `ResultView`. The caller owns the storage and must keep the
mapped pages readable until return. On unified memory, page-aligned inputs
can be wrapped directly. Other inputs are copied. Include padding for
three-component columns. A call invalidates any prior preparation or view.
Read the returned data before the next call and serialize access to a kernel.

A map view contains `count` native-layout elements. A sum view contains
`count` uint32 SIMD subtotals. When combining packed counters, use
`simdWidth` to check that no field can overflow, then unpack each subtotal
before accumulating. The optional device time excludes buffer management,
host reduction and waiting overhead. The [Astrally comparison](../bench/astrally/README.md)
reports both device and caller times.

## What the checker establishes

The compiler propagates intervals and rejects unproved signed arithmetic, unsupported types or invalid shapes. Each integer or Boolean expression also has a bit-vector interpretation. The solver checks a nonempty legal domain and tries to falsify grid bounds, each load bound, the reduction contribution limit and an optional per-invocation `(ensures predicate)` placed before the body. `result` in that clause denotes one contribution or map element. Out-of-range host inputs fail before the pipeline runs.

Launch rules check element byte separation, reduction capacity and unique leader writes. Tail lanes contribute zero. Only a proof that all extents are multiples of 256 permits removing the tail guard. The runtime requires a threadgroup size dividing 256 that is a multiple of the device SIMD width. The square-root helper uses ten binary steps. Its proof checks that a trial at bit `b` narrows the root interval from width `2b` to `b`. Client postconditions conservatively see a value in [0, 1023]. The [column proof](../proof/metal.lisp) checks seven integer lemmas for the optimization independently of the benchmark.

The solver treats loaded i32 values as arbitrary. It does not prove the numerical accuracy of floating-point geometry. Types, shapes and index checks still apply to those kernels. A proof failure or solver error blocks publication. The optional alignment optimization falls back to a guard when the alignment proof is inconclusive.

The trusted boundary includes the Lispect translation from kernel syntax to MSL and SMT, the host runtime, Metal's buffer and SIMD semantics, the driver and Z3. The CPU C translation checker does not validate GPU code. Successful proof checks are distinct from driver compilation and hardware execution. `make benchmark-metal` runs the device tests and benchmarks and fails if Metal cannot be accessed.

