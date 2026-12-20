"""Exercise the public shared ABI from a separate Python process."""
import ctypes as c
import sys
from concurrent.futures import ThreadPoolExecutor

lib = c.CDLL(sys.argv[1])
i64, u64 = c.c_int64, c.c_uint64
out = i64(101)
add = lib.lispect_call_add_one
add.argtypes = [i64, c.POINTER(i64)]
add.restype = c.c_int
assert add(41, c.byref(out)) == 0 and out.value == 42
assert add(-1, c.byref(out)) == 2 and out.value == 42
assert add(0, None) == 1
assert add(2**63 - 1, c.byref(out)) == 0 and out.value == -(2**63)
packed = lib.lispect_sum_mix
packed.argtypes = [c.c_size_t, c.c_void_p, c.c_size_t, c.c_void_p, c.c_size_t, c.POINTER(u64)]
packed.restype = c.c_int
n = 65539
left = (c.c_uint32 * (2 * n))()
right = (c.c_uint16 * n)()
for i in range(n):
    left[2 * i + 1] = i
    right[i] = 2
expected = n * (n - 1) // 2 + n * 2


def check(_):
    total = u64(0)
    assert packed(n, left, c.sizeof(left), right, c.sizeof(right), c.byref(total)) == 0
    assert total.value == expected
    assert packed(n, left, c.sizeof(left) - 1, right, c.sizeof(right), c.byref(total)) == 1
    assert total.value == expected


with ThreadPoolExecutor(max_workers=3) as pool:
    list(pool.map(check, range(9)))
total = u64(3)
assert packed(0, None, 0, None, 0, c.byref(total)) == 0 and total.value == 0
assert packed(1, None, 8, right, 2, c.byref(total)) == 1
for fn in (lib.lispect_any_negative, lib.lispect_sum_add_one):
    fn.argtypes = [c.c_size_t, c.c_void_p, c.c_size_t, c.POINTER(u64)]
    fn.restype = c.c_int
data = (i64 * n)()
assert lib.lispect_any_negative(n, data, c.sizeof(data), c.byref(total)) == 0
assert total.value == 0
data[-1] = -1
assert lib.lispect_any_negative(n, data, c.sizeof(data), c.byref(total)) == 0
assert total.value == 1
assert lib.lispect_sum_add_one(n, data, c.sizeof(data), c.byref(total)) == 2
assert total.value == 1
