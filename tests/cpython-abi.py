"""Regression tests for Darwin ARM64 features required by unmodified CPython."""
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

unit = Path(sys.argv[1]).resolve()
launcher = Path("tools/lispect-cc").resolve()


def rejected(mode, text, reason):
    result = subprocess.run([unit, mode], input=text, text=True, capture_output=True)
    assert result.returncode and not result.stdout and reason in result.stderr, (reason, result)


with tempfile.TemporaryDirectory(prefix="lispect-cpython-abi-") as tmp:
    work = Path(tmp)
    c_src = work / "abi.c"
    c_obj = work / "abi.o"
    exe = work / "abi"

    c_src.write_text(r"""
#include <math.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static int ctor_log[4];
static int ctor_n = 0;
__attribute__((constructor(200))) static void ctor_late(void) { ctor_log[ctor_n++] = 200; }
__attribute__((constructor(101))) static void ctor_early(void) { ctor_log[ctor_n++] = 101; }

_Thread_local int64_t tls_zero = 0;
_Thread_local int64_t tls_init = 42;
static int target_val = 99;
_Thread_local int *tls_ptr = &target_val;

static void *tls_worker(void *arg) {
    int64_t id = (int64_t)(intptr_t)arg;
    if (tls_zero != 0 || tls_init != 42 || *tls_ptr != 99) return (void *)1;
    tls_zero = id * 10;
    tls_init += id;
    return (void *)(intptr_t)(tls_zero + tls_init);
}

static int demo_fn(void) { return 7; }
struct Slot { int64_t fn_bits; };
static const struct Slot demo_slot = { (int64_t)(uintptr_t)&demo_fn };

struct Hfa3 { double a[3]; };
__attribute__((noinline)) struct Hfa3 make_hfa3(void) {
    struct Hfa3 r = {{ 1.5, -2.25, 3.75 }};
    return r;
}

typedef struct { double r, i; } Cpx;
__attribute__((noinline)) Cpx neg_cpx(Cpx z) {
    Cpx out = { -z.r, -z.i };
    return out;
}

__attribute__((noinline)) int vla_sum(int n) {
    struct Item { int64_t a, b, c; };
    struct Item buf[n];
    int32_t idx[n];
    for (int i = 0; i < n; i++) {
        buf[i].a = i; buf[i].b = i * 2; buf[i].c = i * 3;
        idx[i] = i + 1;
    }
    int sum = 0;
    for (int i = 0; i < n; i++) sum += (int)(buf[i].a + buf[i].b + buf[i].c + idx[i]);
    return sum;
}

static const double tiny_vals[4] = { 1.0e-32, 1.0e-128, 1.0e-308, 5.0e-324 };

int main(void) {
    /* 1. Constructor priority order */
    if (ctor_n != 2 || ctor_log[0] != 101 || ctor_log[1] != 200) return 10;

    /* 2. Thread-local storage across pthreads */
    tls_zero = 777;
    pthread_t th;
    void *ret = NULL;
    if (pthread_create(&th, NULL, tls_worker, (void *)5) != 0) return 11;
    if (pthread_join(th, &ret) != 0) return 12;
    if ((intptr_t)ret != 97 || tls_zero != 777 || tls_init != 42) return 13;

    /* 3. atomicrmw across i8/i16/i32/i64 and ops */
    _Atomic uint8_t a8 = 10;
    if (atomic_fetch_add(&a8, 5) != 10 || atomic_load(&a8) != 15) return 20;
    if (atomic_fetch_or(&a8, 0x20) != 15 || atomic_load(&a8) != 0x2f) return 21;
    if (atomic_fetch_and(&a8, 0x0f) != 0x2f || atomic_load(&a8) != 0x0f) return 22;
    if (atomic_exchange(&a8, 3) != 0x0f || atomic_load(&a8) != 3) return 23;

    _Atomic uint16_t a16 = 100;
    if (atomic_fetch_sub(&a16, 30) != 100 || atomic_load(&a16) != 70) return 24;
    if (atomic_fetch_xor(&a16, 0x55) != 70 || atomic_load(&a16) != (70 ^ 0x55)) return 25;

    _Atomic uint64_t a64 = 0x100000000ULL;
    if (atomic_fetch_or(&a64, 0x55ULL) != 0x100000000ULL) return 26;
    if (atomic_fetch_and(&a64, ~0x10ULL) != 0x100000055ULL) return 27;
    if (atomic_load(&a64) != 0x100000045ULL) return 28;

    /* 4. cmpxchg strong & weak across widths */
    uint8_t exp8 = 3;
    if (!atomic_compare_exchange_strong(&a8, &exp8, 9) || atomic_load(&a8) != 9) return 30;
    exp8 = 1;
    if (atomic_compare_exchange_strong(&a8, &exp8, 4) || exp8 != 9) return 31;

    uint64_t exp64 = 0x100000045ULL;
    if (!atomic_compare_exchange_weak(&a64, &exp64, 0x200000000ULL)) return 32;
    if (atomic_load(&a64) != 0x200000000ULL) return 33;

    /* 5. fence */
    atomic_thread_fence(memory_order_acquire);
    atomic_thread_fence(memory_order_release);
    atomic_thread_fence(memory_order_seq_cst);

    /* 6. ptrtoint in global initializer */
    int (*fp)(void) = (int (*)(void))(uintptr_t)demo_slot.fn_bits;
    if (fp() != 7) return 40;

    /* 7. 3-double HFA & complex vector fneg */
    struct Hfa3 h = make_hfa3();
    if (h.a[0] != 1.5 || h.a[1] != -2.25 || h.a[2] != 3.75) return 50;
    volatile Cpx z_in = { 1.25, -6.5 };
    Cpx z = neg_cpx((Cpx){ z_in.r, z_in.i });
    if (z.r != -1.25 || z.i != 6.5) return 51;

    /* 8. Dynamic alloca with non-1/8 strides */
    volatile int vn = 5;
    if (vla_sum(vn) != 75) return 60;

    /* 9. modf, fpclass, tiny decimal literals */
    double ip = 0.0;
    double fp_part = modf(3.75, &ip);
    if (ip != 3.0 || fp_part != 0.75) return 70;
    if (!isnan(NAN) || !isinf(-INFINITY) || isfinite(INFINITY) || !isfinite(tiny_vals[0])) return 71;

    /* Print raw hex of tiny_vals for bit-exact verification */
    for (int i = 0; i < 4; i++) {
        uint64_t bits;
        memcpy(&bits, &tiny_vals[i], 8);
        printf("%016llx\n", (unsigned long long)bits);
    }
    return 0;
}
""")

    subprocess.run([launcher, "clang", "-O2", "-c", str(c_src), "-o", str(c_obj)], check=True)
    subprocess.run(["clang", "-O2", str(c_obj), "-lpthread", "-lm", "-o", str(exe)], check=True)
    out = subprocess.check_output([exe], text=True).strip().splitlines()
    expected = [f"{struct.unpack('<Q', struct.pack('<d', v))[0]:016x}" for v in (1.0e-32, 1.0e-128, 1.0e-308, 5.0e-324)]
    assert out == expected, (out, expected)

    # Negative / rejection tests for new IR forms
    rejected("--import", "define void @f() {\nentry:\n  fence unordered\n  ret void\n}\n", "invalid fence")
    rejected("--import", "define i32 @f(ptr %p) {\nentry:\n  %v = atomicrmw nand ptr %p, i32 1 seq_cst, align 4\n  ret i32 %v\n}\n", "unsupported atomicrmw")
    rejected("--import", "define { i128, i1 } @f(ptr %p) {\nentry:\n  %v = cmpxchg ptr %p, i128 0, i128 1 seq_cst seq_cst, align 16\n  ret { i128, i1 } %v\n}\n", "cmpxchg type")

print("cpython-abi: ok")

