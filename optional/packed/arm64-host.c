// Apple silicon runtime image. Build this ONCE when bootstrapping from C.
// Every native generation carries the same runtime and replaces the entire
// position-independent code section. No C front end or object linker here.
#if !defined(__APPLE__) || !defined(__arm64__)
#error "The native executable format currently targets macOS arm64"
#endif
#define LISPECT_ARM64_IMAGE
#include "lispect.h"
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <mach-o/ldsyms.h>
#include <stddef.h>

#define IMAGE_BYTES (4u << 20)
// Keep ASan from padding the fixed-size Mach-O code section.
__attribute__((no_sanitize("address"), used, section("__TEXT,__lispect"), aligned(16)))
static const uint32_t program[IMAGE_BYTES / 4] = {0};

typedef void (*Service)(void);
typedef void (*Function)(V *out, V *args, V *captures, const Service *services);
_Static_assert(sizeof(V) == 24 && offsetof(V,o) == 8 && offsetof(V,literal) == 16, "V layout");
_Static_assert(offsetof(Object,items) == 80 && offsetof(Object,code) == 88, "closure layout");
static void rt_leave(V *s) { leave(s, num(0)); }
static void rt_closure(V *d, V *a, size_t n, Function fn) {
    *d = closure((Code)fn, n, a);
}
static void rt_requires(void) { die("requires failed"); }
static void rt_ensures(void) { die("ensures failed"); }

// Keep these in the service order defined by arm-unit in arm64.lisp.
#define PRIMITIVES(X) \
    X(1, node) X(2, same) X(1, tag) X(2, retag) \
    X(1, size) X(2, at) X(2, push) X(3, set) \
    X(2, cons) X(1, car) X(1, cdr) X(1, endp) \
    X(1, length) X(1, showlist) X(1, bytes) X(2, byte) \
    X(3, slice) X(2, cat) X(2, join) X(1, lower) \
    X(1, decimal) X(1, numeric) X(1, integer) X(2, streq) \
    X(2, div) X(2, rem) X(1, print) X(1, write) \
    X(1, showint) X(1, showbool) X(1, shownode) X(1, showfn) \
    X(1, showunit) X(1, assert) X(0, argc) X(1, arg) \
    X(1, argint) X(2, argor) X(1, read) X(0, gc) \
    X(0, live) X(0, cycles) X(1, root20) X(1, z3) \
    X(1, probe) X(3, build) X(2, run) X(1, error) X(5, assemble) X(3, step) X(0, isarm) \
    X(2, process) X(2, console) X(3, location) X(4, append) \
    X(1, shared) X(1, exclusive) X(1, unborrow)
#define A0(k) static void rt_##k(V *d) { *d = p_##k(); }
#define A1(k) static void rt_##k(V *d, V *a) { *d = p_##k(*a); }
#define A2(k) static void rt_##k(V *d, V *a, V *b) { *d = p_##k(*a,*b); }
#define A3(k) static void rt_##k(V *d, V *a, V *b, V *c) { *d = p_##k(*a,*b,*c); }
#define A4(k) static void rt_##k(V *d, V *a, V *b, V *c, V *e) { *d = p_##k(*a,*b,*c,*e); }
#define A5(k) static void rt_##k(V *d,V *a,V *b,V *c,V *e,V *f) { *d=p_##k(*a,*b,*c,*e,*f); }
#define ADAPTER(n,k) A##n(k)
PRIMITIVES(ADAPTER)
static void rt_mapbytes(V *d, V *src, const uint32_t *table) {
    const unsigned char *p = (const unsigned char *)str(*src);
    size_t n = p_bytes(*src).n, len = 0;
    if (n > (SIZE_MAX - sizeof(Object) - 1) / 255) die("string too large");
    for (size_t i = 0; i < n; ++i)
        len += table[p[i]] ? table[p[i]] & 255 : 1;
    Object *o = alloc_obj(len + 1);
    char *dst = o->data;
    for (size_t i = 0; i < n; ++i) {
        uint32_t entry = table[p[i]];
        if (!entry) *dst++ = (char)p[i];
        else if (entry & 255) {
            memcpy(dst, (const char *)table + (entry >> 8), entry & 255);
            dst += entry & 255;
        }
    }
    *d = ref(o);
}
#define ADDRESS(n,k) (Service)rt_##k,
static const Service services[] = {
    (Service)enter, (Service)rt_leave, (Service)clear, (Service)rt_closure,
    rt_requires, rt_ensures, PRIMITIVES(ADDRESS) (Service)rt_mapbytes
};

static const uint32_t *image_code(void) {
    unsigned long bytes = 0;
    const void *code = getsectiondata(&_mh_execute_header, "__TEXT", "__lispect", &bytes);
    if (!code || bytes != IMAGE_BYTES) die("invalid ARM64 runtime");
    return code;
}

#include "arm64-image.h"
#include "arm64-packed.h"

// Reference path for validated programs using the general frontend.
static bool arm64_image(const char *source, const char *dest) {
    uint32_t *words = malloc(IMAGE_BYTES);
    if (!words) return false;
    size_t count = 0;
    const char *s = source + strlen(ARM64_MARK);
    while (*s) {
        if (*s < '0' || *s > '9' || count >= IMAGE_BYTES/4) {
            free(words); return false;
        }
        uint64_t value = 0;
        do {
            value = 10*value + (*s++ - '0');
            if (value > UINT32_MAX) { free(words); return false; }
        } while (*s >= '0' && *s <= '9');
        if (*s && *s++ != '\n') { free(words); return false; }
        words[count++] = (uint32_t)value;
    }
    bool ok = write_program(words, count, dest);
    free(words);
    return ok;
}

int main(int argc, char **argv) {
    const uint32_t *code = image_code();
    if (!code[0]) {
        // Empty bootstrap image, never used once a native compiler exists.
        if (argc != 3) die("expected ARM64 stream and destination");
        V request = p_read(lit(argv[1]));
        if (strncmp(str(request), ARM64_MARK, strlen(ARM64_MARK))) die("invalid ARM64 stream");
        return arm64_image(str(request), argv[2]) ? 0 : 1;
    }
    nargs = argc - 1;
    args = argv + 1;
    V result;
    ((Function)code)(&result, NULL, NULL, services);
    publish_stdout();
    p_gc();
    return 0;
}
