"""Direct C-family frontend and Darwin ABI. Foreign compilers are test oracles only."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
example = Path("examples/native-c.c").resolve()


def run(*cmd, **kwargs):
    return subprocess.check_output(cmd, text=True, timeout=30, **kwargs)


with tempfile.TemporaryDirectory(prefix="Lispect frontend ") as temp:
    work = Path(temp)
    marker = work / "foreign"
    for command in ("cc", "c++", "clang", "clang++", "ld", "as", "xcrun", "cpp"):
        path = work / command
        path.write_text('#!/bin/sh\necho "$0" >> "$FOREIGN"\nexit 88\n')
        path.chmod(0o755)
    env = dict(os.environ, PATH=f"{work}:/usr/bin:/bin", FOREIGN=str(marker))
    exe, obj, lir = (work / f for f in ("program", "unit.o", "module.lir"))

    def compile_source(src, *flags, dest=exe):
        run(cli, "compile", src, "--no-clang", *flags, "-o", dest, env=env, cwd=work)
        assert not marker.exists(), marker.read_text()

    # Link a standalone executable with no programs whatsoever on PATH.
    stage = work / "stage"
    stage.mkdir()
    run(unit, "--compile-c", stage, example, "--no-clang", env={"PATH": "/nonexistent"})
    assert run(stage / "program", "a", "b", "c") == "argc=4 sum=6\n"
    # Also require direct selection on the default path.
    run(cli, "compile", example, "-o", exe, env=env)
    assert run(exe, "a", "b") == "argc=3 sum=3\n" and not marker.exists()

    # No cumulative stack growth from fixed locals in repeatedly entered
    # scopes. Use an address-taken array and a record after a function.
    frame = work / "frame.c"
    frame.write_text("""
int read_slot(int *data, int slot) { return data[slot]; }
struct Entry { int x; int y; };
int main(void) {
    int n = 0;
    for (int i=0; i<1200000; ++i) {
        int data[8];
        struct Entry row;
        row.x = i & 7;
        row.y = i & 1;
        int *ptr = &data[row.x];
        *ptr = row.y;
        if (i % 3 == 0) continue;
        n += read_slot(data, row.x);
    }
    return n != 400000;
}
""")
    compile_source(frame, "--emit-ir", dest=lir)
    body = lir.read_text().split('(native ("@main"', 1)[1]
    assert '(stack ' in body and '(stack ' not in body.split('(block "b1"', 1)[1]
    compile_source(frame)
    run(exe)

    # Private callees may expose a field, update an independent field,
    # or write through an alias. An open call always invalidates facts.
    for suffix in ("c", "cpp"):
        fields = work / f"fields.{suffix}"
        fields.write_text("""
struct Pair { long a; long b; };
static long *project(struct Pair *p) { return &p->a; }
static long *relay(struct Pair *p) { return project(p); }
static void advance(struct Pair *p) { p->b+=3; }
static void step(struct Pair *p) { advance(p); }
static void change(long *v) { *v=31; }
static void indirect(struct Pair *p) { change(relay(p)); }
static void unknown(struct Pair *p, int n) { if(n) p->a=17; }
void outside(struct Pair *p) { p->a=23; }
int main(void) {
    struct Pair p;
    p.a=7; p.b=8;
    step(&p);
    long a=*relay(&p);
    long b=p.b;
    indirect(&p);
    long c=p.a;
    unknown(&p,1);
    long d=p.a;
    outside(&p);
    return a!=7 || b!=11 || c!=31 || d!=17 || p.a!=23;
}
""")
        compile_source(fields, "--emit-ir", dest=lir)
        body = lir.read_text().split('(native ("@main"', 1)[1]
        assert '(freeze "7")' in body and "relay" not in body
        assert '(freeze "8")' not in body
        compile_source(fields)
        run(exe)

    headers = work / "headers"
    headers.mkdir()
    (headers / "pair.h").write_text("""
#ifndef PAIR_H
#define PAIR_H
#include <stdint.h>
struct Pair { int8_t delta; uint64_t word; };
#if defined(ENABLE) && !defined(DISABLE)
#define FACTOR 37U
#else
#error expected ENABLE
#endif
#endif
""")
    source = work / "probe.c"
    source.write_text("""
#include "pair.h"
#include "pair.h"
uint64_t scan(const struct Pair *pairs, int n) {
    uint64_t value = 0;
    for (int i = 0; i < n; ++i) {
        if (pairs[i].delta < 0) continue;
        value = value * FACTOR + pairs[i].word;
        if (value == 71) break;
    }
    return value;
}
long narrow(signed char x, unsigned short y, int z, long p, long q, long r,
            long s, long t, short u, unsigned char v) {
    return x + y - z + p + q + r + s + t + u + v;
}
int maybe(const int *p) { return p && *p == 1; }
""")
    compile_source(source, "-I", headers, "-DENABLE", "--emit-ir", dest=lir)
    assert "(record " in lir.read_text() and "signext" in lir.read_text()
    run(unit, "--check-ir", input=lir.read_text(), env={"PATH": "/nonexistent"})
    compile_source(source, "-I", headers, "-DENABLE", "-c", dest=obj)
    launcher = Path("tools/lispect-cc").resolve()
    dep = work / "probe.d"
    run(launcher, "--no-clang", "clang", "-std=c17", "-I", headers, "-DENABLE",
        "-MD", "-MT", "probe.o", "-MF", dep, "-c", source, "-o", obj, env=env)
    assert dep.read_text().startswith("probe.o: ") and dep.read_text().count("pair.h") == 1
    assert not marker.exists()
    caller = work / "caller.c"
    caller.write_text("""
#include "pair.h"
uint64_t scan(const struct Pair *, int);
long narrow(signed char,unsigned short,int,long,long,long,long,long,short,unsigned char);
int maybe(const int *);
int main(void) {
    struct Pair v[256];
    uint64_t ref=0;
    for (int i=0; i<256; ++i) {
        v[i].delta = i%4-1;
        v[i].word = 1234567891234567ULL * (i+1);
        if (v[i].delta >= 0) ref = ref * 37 + v[i].word;
        if (scan(v, i+1) != ref) return 1;
    }
    int x=1;
    if (maybe(0) || !maybe(&x)) return 2;
    return narrow(-127,65531,23,1,2,3,4,5,-2147,251) != 63500;
}
""")
    run("clang", "-O2", "-I", headers, "-DENABLE", caller, obj, "-o", exe)
    run(exe)

    # A two-register record in both directions, including padding.
    source.write_text("""struct Pair {long a; int b;};
struct Pair translate(struct Pair p, int dx) {
    p.a += dx; p.b -= dx; return p;
}
long test(int n) {
    struct Pair p;
    p.a = 17; p.b = 27;
    struct Pair v = translate(p,n);
    return v.a * 100 + v.b;
}
""")
    compile_source(source, "-c", dest=obj)
    caller.write_text("""struct Pair {long a; int b;};
extern struct Pair translate(struct Pair, int);
extern long test(int);
int main(void) {
    for(int n=-128; n<128; ++n) {
        struct Pair v=translate((struct Pair){0x100000037L,17},n);
        if (v.a != 0x100000037L+n || v.b != 17-n) return 1;
        if (test(n) != (17+n)*100+27-n) return 2;
    }
    return 0;
}
""")
    run("clang", "-O2", caller, obj, "-o", exe)
    run(exe)

    cpp = work / "functions.cpp"
    cpp.write_text("""
template<typename T> T square(T a) { return a * a; }
long sum(long a, int b) { return square(a) + square(b); }
namespace math {
  int add(int x, int y) { return x+y; }
  long add(long x, long y) { return x+y+1; }
}
int check() { return math::add(8,9) + math::add(8L,9L); }
extern "C" int twice(int n) { return n + n; }
""")
    compile_source(cpp, "-c", dest=obj)
    run(launcher, "--no-clang", "clang++", "-std=gnu++17", "-c", cpp, "-o", obj, env=env)
    names = run("nm", "-g", obj)
    assert "__Z3sumli" in names and "_twice" in names
    caller = work / "client.cpp"
    caller.write_text("""long sum(long,int); extern "C" int twice(int);
namespace math { long add(long, long); }
int check();
int main() { return sum(17,-4) != 305 || twice(-8) != -16 ||
                    math::add(12L,22L) != 35 || check() != 35; }
""")
    run("clang++", caller, obj, "-o", exe)
    run(exe)

    message = work / "send.m"
    message.write_text("""@interface Receiver
- (long)sum:(long)a with:(long)b;
+ (int)kind;
@end
long send_sum(Receiver *obj, long a, long b) { return [obj sum:a with:b]; }
int send_kind(void) { return [Receiver kind]; }
""")
    compile_source(message, "-c", dest=obj)
    run(launcher, "--no-clang", "clang", "-x", "objective-c", "-std=gnu17", "-c",
        message, "-o", obj, env=env)
    assert not marker.exists()
    caller = work / "receiver.m"
    caller.write_text("""#import <Foundation/Foundation.h>
@interface Receiver : NSObject
- (long)sum:(long)a with:(long)b;
+ (int)kind;
@end
@implementation Receiver
- (long)sum:(long)a with:(long)b { return a+b; }
+ (int)kind { return 71; }
@end
long send_sum(Receiver *,long,long);
int send_kind(void);
int main(void) { @autoreleasepool {
    return send_sum([Receiver new],11,31) != 42 || send_sum(nil,1,2) != 0 || send_kind() != 71;
} }
""")
    run("clang", caller, obj, "-framework", "Foundation", "-o", exe)
    run(exe)

    source.write_text("""int main(int n,char **v) {
        int a[3]; a[0]=12; a[1]=42; a[2]=61; return a[n];
    }""")
    compile_source(source)
    for n, rc in enumerate((42, 61, -signal.SIGTRAP)):
        assert subprocess.run([exe, *(["x"] * n)], timeout=10).returncode == rc
    previous = exe.read_bytes()
    for code in ("int main(void){return unknown;}",
                 "int main(void){const int x=3; x=1; return x;}",
                 "int f(int *p){return *p;} int main(){return f(3);}",
                 "int f(int); int main(){return f();}",
                 "long f(int); int f(int a){return a;}",
                 "int main(){int a[2]; return a[3];}",
                 "#include <not_supported.h>\nint main(){ return 0; }"):
        source.write_text(code)
        outcome = subprocess.run([cli, "compile", source, "--no-clang", "-o", exe],
                                 env=env, capture_output=True, timeout=15)
        assert outcome.returncode and exe.read_bytes() == previous, code
    assert not marker.exists() and not list(work.glob(".lispect-apple-*"))
print("Direct source, no external compiler, 256 record scans, C++ linkage, ObjC dispatch and bounds passed")
