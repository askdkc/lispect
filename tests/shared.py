"""Return ctypes call statuses and output values to tests/backends.lisp."""
import ctypes as c
import sys
from concurrent.futures import ThreadPoolExecutor

lib = c.CDLL(sys.argv[1])
n = int(sys.argv[2])
i64, u64 = c.c_int64, c.c_uint64
out = i64(101)
add = lib.lispect_call_add_one
add.argtypes = [i64, c.POINTER(i64)]
add.restype = c.c_int
print(add(41, c.byref(out)), out.value)
print(add(-1, c.byref(out)), out.value)
print(add(0, None))
print(add(2**63 - 1, c.byref(out)), out.value)

packed = lib.lispect_sum_mix
packed.argtypes = [c.c_size_t, c.c_void_p, c.c_size_t, c.c_void_p, c.c_size_t, c.POINTER(u64)]
packed.restype = c.c_int
left = (c.c_uint32 * (2 * n))()
right = (c.c_uint16 * n)()
for i in range(n):
    left[2 * i + 1] = i
    right[i] = 2


def call_batch(_):
    total = u64(0)
    full = packed(n, left, c.sizeof(left), right, c.sizeof(right), c.byref(total))
    value = total.value
    short = packed(n, left, c.sizeof(left) - 1, right, c.sizeof(right), c.byref(total))
    return full, value, short, total.value


with ThreadPoolExecutor(max_workers=3) as pool:
    for row in pool.map(call_batch, range(9)):
        print(*row)
total = u64(3)
print(packed(0, None, 0, None, 0, c.byref(total)), total.value)
print(packed(1, None, 8, right, 2, c.byref(total)))
for fn in (lib.lispect_any_negative, lib.lispect_sum_add_one):
    fn.argtypes = [c.c_size_t, c.c_void_p, c.c_size_t, c.POINTER(u64)]
    fn.restype = c.c_int
data = (i64 * n)()
print(lib.lispect_any_negative(n, data, c.sizeof(data), c.byref(total)), total.value)
data[-1] = -1
print(lib.lispect_any_negative(n, data, c.sizeof(data), c.byref(total)), total.value)
print(lib.lispect_sum_add_one(n, data, c.sizeof(data), c.byref(total)), total.value)
