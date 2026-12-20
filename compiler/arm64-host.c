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
__attribute__((used, section("__TEXT,__lispect"), aligned(16)))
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
    X(1, probe) X(3, build) X(2, run) X(1, error)
#define A0(k) static void rt_##k(V *d) { *d = p_##k(); }
#define A1(k) static void rt_##k(V *d, V *a) { *d = p_##k(*a); }
#define A2(k) static void rt_##k(V *d, V *a, V *b) { *d = p_##k(*a,*b); }
#define A3(k) static void rt_##k(V *d, V *a, V *b, V *c) { *d = p_##k(*a,*b,*c); }
#define ADAPTER(n,k) A##n(k)
PRIMITIVES(ADAPTER)
#define ADDRESS(n,k) (Service)rt_##k,
static const Service services[] = {
    (Service)enter, (Service)rt_leave, (Service)clear, (Service)rt_closure,
    rt_requires, rt_ensures, PRIMITIVES(ADDRESS)
};

static const uint32_t *image_code(void) {
    unsigned long bytes = 0;
    const void *code = getsectiondata(&_mh_execute_header, "__TEXT", "__lispect", &bytes);
    if (!code || bytes != IMAGE_BYTES) die("invalid ARM64 runtime");
    return code;
}

// Word stream already contains resolved branches and in-line literal data.
// Only this transport, the ABI and the Mach-O container are platform code.
static bool arm64_image(const char *source, const char *dest) {
    char path[PATH_MAX];
    uint32_t cap = sizeof path;
    if (_NSGetExecutablePath(path, &cap)) return false;
    FILE *in = fopen(path, "rb");
    if (!in) return false;
    const size_t offset = (uintptr_t)image_code() - (uintptr_t)&_mh_execute_header;
    bool ok = !fseek(in, 0, SEEK_END);
    long len = ftell(in);
    if (!ok || len < 0 || (size_t)len < offset + IMAGE_BYTES) {
        fclose(in);
        return false;
    }
    char *image = malloc((size_t)len);
    rewind(in);
    ok = image && fread(image, 1, len, in) == (size_t)len;
    fclose(in);
    if (!ok) { free(image); return false; }
    uint32_t *words = (uint32_t *)(image + offset);
    memset(words, 0, IMAGE_BYTES);
    size_t count = 0;
    const char *s = source + strlen(ARM64_MARK);
    while (*s) {
        if (*s < '0' || *s > '9' || count >= IMAGE_BYTES/4) {
            free(image); return false;
        }
        uint64_t value = 0;
        do {
            value = 10*value + (*s++ - '0');
            if (value > UINT32_MAX) { free(image); return false; }
        } while (*s >= '0' && *s <= '9');
        if (*s && *s++ != '\n') { free(image); return false; }
        words[count++] = (uint32_t)value;
    }
    if (!count || (words[0] >> 26) != 5 || (words[0] & 0x3ffffff) >= count) {
        free(image); return false;
    }
    FILE *out = fopen(dest, "wb");
    ok = out && fwrite(image, 1, len, out) == (size_t)len;
    if (out && fclose(out)) ok = false;
    free(image);
    if (!ok || chmod(dest, 0755)) return false;
    // Apple silicon requires an ad hoc signature on newly emitted executables.
    // Keep the normal "replacing existing signature" notice off script stderr.
    FILE *messages = tmpfile();
    publish_stdout();
    pid_t child = fork();
    if (!child) {
        if (messages && dup2(fileno(messages), STDERR_FILENO) < 0) _exit(126);
        execl("/usr/bin/codesign", "codesign", "--force", "--sign", "-",
              "--identifier", "org.lispect.arm64", dest, (char *)0);
        _exit(127);
    }
    ok = wait_for(child) == 0;
    if (messages) {
        if (!ok) {
            rewind(messages);
            int ch;
            while ((ch = getc(messages)) != EOF) putc(ch, stderr);
        }
        fclose(messages);
    }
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
