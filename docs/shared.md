# Numeric leaf functions and Python

The self-hosted compiler automatically assigns local C slots to eligible
functions in ordinary CPU builds. This permits Clang to keep temporary values
in registers. The shared library target also generates public C entry points
for these functions. Python only needs ctypes at run time.

## Try both interfaces

Build from the Lispect root with Clang and Z3 available. The example uses a
macOS filename. The same command accepts a .so output path on Linux.

```sh
make bootstrap
target/selfhost/lispect build --shared --jobs 4 \
  --batch '(sum add-one (i64 1 0)) (any negative (i64 1 0))' \
  examples/shared.lisp -o target/math.dylib
```

```python
import ctypes as c

lib = c.CDLL("./target/math.dylib")
add = lib.lispect_call_add_one
add.argtypes = [c.c_int64, c.POINTER(c.c_int64)]
add.restype = c.c_int
value = c.c_int64()
assert add(41, c.byref(value)) == 0 and value.value == 42
assert add(-1, c.byref(value)) == 2 and value.value == 42

data = (c.c_int64 * 3)(10, 20, 30)
total = c.c_uint64()
for fn, expected in [(lib.lispect_sum_add_one, 63), (lib.lispect_any_negative, 0)]:
    fn.argtypes = [c.c_size_t, c.c_void_p, c.c_size_t, c.POINTER(c.c_uint64)]
    fn.restype = c.c_int
    status = fn(len(data), data, c.sizeof(data), c.byref(total))
    assert status == 0 and total.value == expected
```

The combined Cargo CLI accepts the same flags. Use `emit-c --shared` to
inspect the generated unit. For ordinary serial code the combined CLI also
has a legacy Rust backend. Pass `--hosted` to select the Lispect backend.

## Eligibility and verification

The stack pass accepts named i64 and bool leaves with at most 256 temporary
slots. It checks the parameters, result, body and runtime contracts.
Allowed expressions include scalar literals, local variables, if, let and
let* with a single body, total integer arithmetic, comparisons, Boolean
operations, bit operations and root20. Calls, heap data, effects, loops,
division and remainder retain the regular frame in executable builds.
The separate translation checker derives the slot extent and checks the
stack body against its own scalar operation list. Even a direct return
with zero temporaries gets a valid C array of extent one.

Shared builds require every defun to qualify and reject script expressions.
They always run the verifier, including any defthm claims. Exported names use
lowercase ASCII letters, digits and underscores, with hyphens mapped to
underscores. Collisions are errors. Use a separate module for the numeric
interface. Only the numeric leaf bodies can be invoked through it. The
compiler validates the ordinary C translation before adding ABI wrappers.
The wrappers, C implementation, thread scheduling, library loading and
validity of caller memory remain trusted. Tests exercise these boundaries.

## ABI

All functions return C int status. Zero means success, one means invalid
buffer length or null pointer, and two means a failed Lispect contract.
A failed call leaves the output unchanged. Scalar symbols use the prefix
`lispect_call_` followed by the exported name. Each argument is int64_t,
followed by an int64_t output pointer. Boolean inputs use zero for false
and any nonzero value for true. Boolean outputs are zero or one.

The optional `--batch` argument contains one or more forms such as
`(sum flags (u32 4 0 1 2) (u16 4 3))`. Each buffer lists its native-endian
word type (u16, u32 or i64), positive record stride in words (at most 65536)
and zero-based lanes. The example reads RGB from one four-word record and
alpha from another. The arguments must be i64. Unsigned words are zero
extended. Float buffers supply their raw bits.

A batch symbol uses `lispect_sum_` or `lispect_any_` followed by the name.
Pass a size_t record count, one (const void pointer, size_t byte length)
pair per input in order, then a uint64_t output pointer. Provide up to 32
read-only buffers containing complete records. The caller must keep them
alive and unchanged through return and report true lengths. Unaligned inputs
are supported. Null inputs are allowed for zero records. Each length check
uses division to avoid overflow. Output storage must be writable and aligned.

Sum combines i64 results modulo 2^64. From 65536 records it can use
`--jobs N` partitions, including the calling thread. Any requires a bool
result and stops on the first true value in order. Only visited elements
are checked for preconditions. Empty batches return zero. See the
[Python regression](../tests/shared.py) and [Astrally results](../bench/astrally/README.md).
