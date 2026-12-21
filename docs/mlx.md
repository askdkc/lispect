# MLX and JPEG for Apple silicon

The v0.10.0 macOS archive includes the compiler, `tools/lispect-mlx` and
the vision test. Run the commands below from the extracted directory.
In a source checkout, run `make mlx` first.

To build an MLX program, install Clang, Z3,
MLX (including headers, Metal shaders and native libraries), json-c and
jpeg-turbo. Set `LISPECT_MLX_DIR` to a directory with `include/mlx` and
`lib/libmlx.dylib` to override the Homebrew MLX path. The 0.32.4 MLX wheel
includes both. Set `HOMEBREW_PREFIX` to override /opt/homebrew.
Use only trusted programs and model files. Replace `photo.jpg` with a local
JPEG. The test prints `OK` if the tensor, image and JSON checks pass.

```sh
tools/lispect-mlx check tests/vision.lisp
tools/lispect-mlx build tests/vision.lisp -o vision
./vision photo.jpg tests/vision.json
```

The self-hosted compiler provides `check-mlx` and `emit-mlx`. They opt into
additional primitive signatures in the frontend and translation checker.
The driver links the emitted code with the MLX runtime, json-c and TurboJPEG.
The executable uses MLX and its Metal shaders at runtime. Neither Python nor
the compiler runs. The fast standalone ARM64 assembler does not link these
external libraries. Standard programs retain their existing primitive set.

Native values use managed nodes. The runtime checks the underlying payload
kind, keeps it alive across garbage collection and releases it with the node.
The compiler checks arity and Lispect types. Device behavior, resource limits,
native exceptions, float rounding and library calls are outside the verifier.
Read the MLX declarations in compiler/lispect.lisp for argument order.

- `mlx-configure` sets cache and memory limits in bytes. `mx-load` reads
  SafeTensors, `mx-weight` fetches a named tensor. File reads take a path
  and a lowercase SHA-256 digest. An empty digest disables pinning.
- `jpeg-gray` starts an asynchronous decode. `jpeg-width`, `jpeg-height`
  and `jpeg-blit!` wait for it. Blit takes image, byte buffer, flat destination
  offset, source x/y/width/height, counterclockwise quarter-turn flag and
  destination width/height. The interpolation uses two fixed-point ARM
  rounding paths defined in compiler/jpeg.lisp.
- `mx-buffer` allocates a u8, f16 or f32 host buffer by element count.
  `mx-store!` writes numerator/denominator at a flat index. `mx-copy!`
  copies a contiguous floating tensor range to a floating buffer.
  `mx-array` takes a snapshot with an exact shape. `mx-item` reads a
  contiguous integer tensor. `mx-submit` schedules one tensor, and
  `mx-eval` waits for the tensor children of a node.
- Shapes and permutations are integer lists. Slice upper bounds are exclusive.
  `mx-concat` takes a node of arrays and an axis. Layer normalization takes
  the reciprocal epsilon denominator. Attention takes the squared inverse
  scale and optionally a mask. Scalar offset and division take fractions.
- JSON helpers operate on objects, arrays, integers and text. `json-merged`
  returns serialized text with the second object's fields taking precedence.
  `clock-us` is monotonic. `read-line` returns empty text at EOF.

`(mx-compiled fn x)` traces a unary tensor-to-tensor Lispect closure using
MLX. Reuse the same closure to reuse its traces. Use only pure tensor
operations and immutable captures in the body. MLX may call it just once per
input shape. Never store input tensors or intermediate tracers in mutable
nodes, perform I/O inside the closure or inspect tensor data during tracing.
The compiled graph retains no input pixels across calls.

### Batch cropping and scalar reads

`(jpeg-blit-batch! image bytes boxes width height)` writes equally sized
grayscale planes, tightly packed in input order starting at offset zero.
Each child of `boxes` is a node whose five child labels are decimal x, y,
crop width, crop height and a rotation flag (0 or 1). Rotation by 90 degrees
counterclockwise precedes scaling. Bounds are checked for the entire batch
before writing. At eight or more crops the runtime uses Apple's concurrent
dispatch queue. The call waits for all planes before returning.

`(json-int-at xs i)`, `(json-int-at2 xs i j)` and `(json-text-at xs i)`
perform scalar reads without temporary native nodes. They check types and
array bounds like the corresponding nested reads. The MLX runtime may
collect unused values while waiting for submitted graphs to finish.
