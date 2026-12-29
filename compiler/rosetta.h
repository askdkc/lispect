// ABI bridge for statically translated Lispect ARM64 program sections.
#include "lispect.h"
#include <stddef.h>

typedef uint64_t U;
typedef int64_t I;
typedef struct { U lo, hi; } Pair;
typedef Pair (*Translated)(U, U, U, U);
typedef union { uint32_t w[4]; U q[2]; float f[4]; } Vec;

_Static_assert(sizeof(V) == 24 && offsetof(V, o) == 8 && offsetof(V, literal) == 16,
               "Lispect value layout changed");
_Static_assert(offsetof(Object, items) == 80 && offsetof(Object, code) == 88,
               "Lispect closure layout changed");

// Slots may hold integers, object pointers or literal pointers.
static inline U load64(U address) {
    U word;
    memcpy(&word, (void *)address, sizeof word);
    return word;
}
static inline void store64(U address, U word) {
    memcpy((void *)address, &word, sizeof word);
}
static inline U sdiv64(I a, I b) {
    if (!b) return 0;
    if (a == INT64_MIN && b == -1) return (U)a;
    return (U)(a / b);
}
static inline uint32_t sshl32(uint32_t a, int8_t shift) {
    if (shift >= 32) return 0;
    if (shift <= -32) return (int32_t)a < 0 ? UINT32_MAX : 0;
    return shift < 0 ? (uint32_t)((int32_t)a >> -shift) : a << shift;
}

// See ao-byte-table. A zero descriptor passes the input byte through.
static V mapbytes(V src, const uint32_t *table) {
    const unsigned char *bytes = (const unsigned char *)str(src);
    size_t n = p_bytes(src).n, length = 0;
    if (n > (SIZE_MAX - 1) / 255) die("string too large");
    for (size_t i = 0; i < n; i++) {
        uint32_t desc = table[bytes[i]];
        length += desc ? desc & 255 : 1;
    }
    Object *out = alloc_obj(length + 1);
    char *cursor = out->data;
    for (size_t i = 0; i < n; i++) {
        uint32_t desc = table[bytes[i]];
        if (!desc) {
            *cursor++ = bytes[i];
        } else {
            memcpy(cursor, (const char *)table + (desc >> 8), desc & 255);
            cursor += desc & 255;
        }
    }
    return ref(out);
}
