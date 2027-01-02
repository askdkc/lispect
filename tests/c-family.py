"""C and C++ drivers, typed IR round trips and direct Darwin objects."""
import os
from pathlib import Path
import shlex
import signal
import shutil
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
examples = Path("examples").resolve()


def output(*args):
    return subprocess.check_output(args, text=True)


with tempfile.TemporaryDirectory(prefix="Lispect C family ") as tmp:
    root = Path(tmp)
    bin_dir = root / "drivers"
    bin_dir.mkdir()
    # Source -> LLVM and linking are permitted. A fallback to LLVM object
    # generation or the assembler must fail, including for saved modules.
    for driver in ("clang", "clang++", "as"):
        wrapper = bin_dir / driver
        wrapper.write_text(f"""#!/bin/sh
case " $* " in
  *" -c "*) exit 80 ;;
  *" -emit-llvm "*|*"native.o "*) exec {shlex.quote(shutil.which(driver))} "$@" ;;
  *) exit 81 ;;
esac
""")
        wrapper.chmod(0o755)
    env = dict(os.environ, PATH=f"{bin_dir}:{os.environ['PATH']}")
    obj = root / "test.o"
    lir = root / "test.lir"
    exe = root / "program"
    ref = root / "reference"

    def compile_file(source, *options, dest=exe):
        subprocess.run([cli, "compile", source, *options, "-o", dest], cwd=root, env=env, check=True)

    for filename, driver in (("native-c.c", "clang"), ("native-cpp.cpp", "clang++")):
        src = examples / filename
        standard = "-std=c++17" if driver == "clang++" else "-std=c17"
        subprocess.run([driver, standard, "-O2", src, "-o", ref], check=True)
        compile_file(src, "--emit-ir", dest=lir)
        assert lir.read_text().startswith("(native-module 1)\n")
        subprocess.run([unit, "--check-ir"], input=lir.read_bytes(), check=True)
        compile_file(src, "--arm64", "-c", dest=obj)
        direct = obj.read_bytes()
        assert "ARM64" in output("otool", "-hv", obj)
        symbols = output("nm", "-m", obj)
        if driver == "clang++":
            assert "weak external" in symbols and "square" in symbols, symbols
        else:
            assert "non-external _sum" in symbols, symbols
        compile_file(lir, "-c", dest=obj)
        assert obj.read_bytes() == direct
        for source in (src, lir):
            compile_file(source)
            for n in (0, 1, 2, 3, 6, 12):
                args = ["v"] * n
                assert output(exe, *args) == output(ref, *args)

    include = root / "header files"
    include.mkdir()
    (include / "offset.hpp").write_text("constexpr int offset = OFFSET;\n")
    for ext in (".cc", ".cxx", ".C", ".c++"):
        path = root / ("math" + ext)
        path.write_text("""#include <offset.hpp>
template<class T> concept Scalar = sizeof(T) == 4;
template<Scalar T> struct Sum { T operator()(T v) const { return v + offset; } };
extern "C" int plus_offset(int x) { return Sum<int>{}(x); }
""")
        compile_file(path.name, "-std=c++20", "-I", include, "-DOFFSET=42", "-c", dest=obj)
        assert "_plus_offset" in output("nm", obj)
    caller = root / "caller.c"
    caller.write_text('extern int plus_offset(int); int main(void){return plus_offset(-42);}\n')
    subprocess.run(["clang", caller, obj, "-o", exe], check=True)
    subprocess.run([exe], check=True)

    # C++ uses the same checked Darwin emitter, including vector loops
    # and dynamic guards when replayed from source-independent .lir.
    arrays = root / "arrays.cpp"
    arrays.write_text("""
extern "C" int sum(int *p, unsigned n) {
    int value = 0;
    for (unsigned i = 0; i < n; ++i) value += p[i];
    return value;
}
long table[3] = {73,42,7};
int main(int argc, char **) { return table[argc]; }
""")
    compile_file(arrays, "--emit-ir", dest=lir)
    compile_file(arrays, "-c", dest=obj)
    assert "___lispect_span" in output("nm", obj)
    if "<4 x i32>" in lir.read_text():
        assert "add.4s" in output("otool", "-tv", obj)
    # Call the emitted reduction from a separate translation unit so
    # the frontend cannot fold the data, the loop or its tail.
    reduction = root / "sum.cpp"
    reduction.write_text(arrays.read_text().split("long table")[0])
    compile_file(reduction, "-c", dest=obj)
    caller.write_text("""extern int sum(int *, unsigned);
int main(void) {
    int a[259], total = 0;
    for (int i = 0; i < 259; ++i) {
        if (sum(a, i) != total) return 1;
        total += (a[i] = i - 31);
    }
    return sum(a,259) != total;
}
""")
    subprocess.run(["clang", caller, obj, "-o", exe], check=True)
    subprocess.run([exe], check=True)
    compile_file(arrays)
    arrays.unlink()
    for replay in (False, True):
        if replay:
            compile_file(lir)
        assert subprocess.run([exe]).returncode == 42
        assert subprocess.run([exe, "last"]).returncode == 7
        assert subprocess.run([exe, "one", "past"]).returncode == -signal.SIGTRAP

    # Loop-carried values and calls which return twice. Exercise the
    # same checked SSA and register allocator through all three drivers.
    control = Path(__file__).with_name("native-control.c").read_bytes()
    for suffix, driver in (("c", "clang"), ("m", "clang"), ("cpp", "clang++")):
        src = root / f"control.{suffix}"
        src.write_bytes(control)
        subprocess.run([driver, "-O2", src, "-o", ref], check=True)
        compile_file(src)
        actual = output(exe)
        assert len(actual.splitlines()) == 128 and actual == output(ref)

    # Distinct translation units must coalesce the same template.
    parts = []
    for name in ("left", "right"):
        src = root / f"{name}.cpp"
        src.write_text("""template<class T> __attribute__((noinline)) T twice(T n) { return n+n; }
""" + f'extern "C" int {name}(int x) {{ return twice(x); }}\n')
        parts.append(src.with_suffix(".o"))
        compile_file(src, "-c", dest=parts[-1])
    caller.write_text("int left(int),right(int); int main(void){return left(-5)+right(5);}")
    subprocess.run(["clang", caller, *parts, "-o", exe], check=True)
    subprocess.run([exe], check=True)

    # Start before LLVM's optimization pipeline. The emitted Lispect IR
    # should expose strength reduction even on the unoptimized input.
    import_source = """
#ifdef __cplusplus
extern "C" {
#endif
unsigned folded(unsigned n) { return (((n+19u)+23u)*16u/8u)%128u; }
unsigned extract(unsigned n) { return ((n << 5) >> 13) & 0x7ffu; }
unsigned top(unsigned n) { return ((n << 20) >> 2) & 0x7fffffffu; }
unsigned long wide(unsigned long n) { return ((n+17ul)*8ul/256ul)%65536ul; }
unsigned long keep(unsigned long n) { return (n / 7ul) + (n % 17ul); }
#ifdef __cplusplus
}
#endif
"""
    driver_source = root / "boundary.c"
    driver_source.write_text("""
unsigned folded(unsigned), extract(unsigned), top(unsigned);
unsigned long wide(unsigned long), keep(unsigned long);
int main(void) {
  unsigned long x = 1;
  for (int i=0; i<4096; ++i) {
    x = i == 0 ? 0UL : i == 1 ? ~0UL : i == 2 ? 1UL << 63 :
        i == 3 ? 0xffffffffUL : 6364136223846793005UL*x + 1442695040888963407UL;
    unsigned n = (unsigned)x;
    if (folded(n) != (((n+19u)+23u)*16u/8u)%128u ||
        extract(n) != ((n << 5) >> 13 & 0x7ffu) ||
        top(n) != ((n << 20) >> 2 & 0x7fffffffu) ||
        wide(x) != ((x+17ul)*8ul/256ul)%65536ul ||
        keep(x) != x/7ul + x%17ul) return 1;
  }
  return 0;
}
""")
    for ext in ("c", "m", "cpp"):
        src = root / ("front." + ext)
        src.write_text(import_source)
        compile_file(src, "--no-clang-opt", "--emit-ir", dest=lir)
        ir = lir.read_text()
        for token in ('(binary add "" 2 "42")', '(binary shl ', '(binary lshr ',
                      '(binary and ', '(binary udiv ', '(binary urem '):
            assert token in ir, token
        assert ' "128"))' not in ir
        subprocess.run([unit, "--check-ir"], input=lir.read_bytes(), check=True)
        compile_file(src, "--no-clang-opt", "-c", dest=obj)
        emitted = obj.read_bytes()
        body = output("otool", "-tv", obj).split("_folded:")[1].split("_extract:")[0]
        assert "ubfiz" in body and "udiv" not in body and "mul" not in body, body
        compile_file(lir, "-c", dest=obj)
        assert emitted == obj.read_bytes()
        subprocess.run(["clang", "-O2", driver_source, obj, "-o", exe], check=True)
        subprocess.run([exe], check=True)

    # Clang's raw IR leaves the constant branch, including unreachable
    # code, object-size queries and an actual startup initializer.
    sizes = root / "sizes.c"
    sizes.write_text("""#include <stddef.h>
__attribute__((noinline)) size_t unknown(char *p) {
    return __builtin_object_size(p, 0);
}
int main(void) {
    char buf[32];
    if ((void *)0) { *(volatile int *)0 = 1; }
    return __builtin_object_size(buf, 0) != 32 ||
           __builtin_object_size(buf + 7, 0) != 25 ||
           unknown(buf) != (size_t)-1;
}
""")
    compile_file(sizes, "--no-clang-opt")
    subprocess.run([exe], check=True)
    live = root / "live.c"
    live.write_text("int main(int n,char **v){if(n>1) return *(volatile int *)0; return 0;}")
    rejected = subprocess.run([cli, "compile", live, "--no-clang-opt", "-c", "-o", obj],
                              cwd=root, env=env, capture_output=True)
    assert rejected.returncode and b"null memory access" in rejected.stderr, rejected
    init = root / "initializer.cpp"
    init.write_text("""volatile int state = 17;
int value = state * 3;
int main() { return value != 51; }
""")
    compile_file(init, "--no-clang-opt", "-c", dest=obj)
    assert "__mod_init_func" in output("otool", "-l", obj)
    compile_file(init, "--no-clang-opt")
    subprocess.run([exe], check=True)
    init.write_text('''int order = 0;
void late() __attribute__((constructor(201))); void late() { order = order * 10 + 2; }
void early() __attribute__((constructor(101))); void early() { order = order * 10 + 1; }
int main() { return order != 12; }
''')
    compile_file(init, "--no-clang-opt")
    subprocess.run([exe], check=True)
    # Global aggregate access may combine an initial field and a nested
    # constant GEP under the opaque-pointer ABI.
    fields = root / "subobject.c"
    fields.write_text("""struct Header { int a, b; };
struct Outer { struct Header h; void *items[3]; long tail; } object;
int main(void) {
    object.h.b = 7;
    object.items[2] = &object.h.b;
    return object.h.a || object.tail || *(int *)object.items[2] != 7;
}
""")
    compile_file(fields, "--no-clang-opt")
    subprocess.run([exe], check=True)

    # The CMake launcher must preserve the depfile and commit only a
    # complete object, including when the build directory contains spaces.
    launcher = Path("tools/lispect-cc").resolve()
    # Keep the intrinsics in the frontend IR. Compare every byte,
    # including canaries on both sides and both overlap directions.
    copies = root / "transfers.c"
    oracle = root / "check-transfers.c"
    routines = []
    checks = ["#include <string.h>", "int main(void) {", "unsigned char a[192], b[192];"]
    for op in ("memmove", "memcpy", "memset"):
        for size in (0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 24, 31, 32, 48, 63, 64, 65):
            name = f"copy_{op}_{size}"
            arg = "0" if op == "memset" else "s"
            routines.append(f"void {name}(void *p, void *s) {{ __builtin_{op}(p, {arg}, {size}); }}")
            checks.append(f"extern void {name}(void *, void *);")
            for dest, src in ((9, 10), (10, 9), (7, 7)) if op == "memmove" else ((11, 89),):
                rhs = "0" if op == "memset" else f"b+{src}"
                checks.extend(["for (int i=0; i<192; ++i) a[i]=b[i]=i*17+5;",
                               f"{name}(a+{dest}, a+{src}); {op}(b+{dest}, {rhs}, {size});",
                               f"if (memcmp(a,b,sizeof a)) return {size + 1};"])
    copies.write_text("\n".join(routines))
    oracle.write_text("\n".join([*checks, "return 0; }"]))
    subprocess.run([launcher, "clang", "-O0", "-Xclang", "-disable-llvm-passes",
                    "-c", copies, "-o", obj], cwd=root, env=env, check=True)
    subprocess.run(["clang", oracle, obj, "-o", exe], check=True)
    subprocess.run([exe], check=True)

    atomic = root / "atomic test.c"
    atomic.write_text("""#include <stdatomic.h>
_Atomic int a;
_Atomic long b;
int main(void) {
    atomic_store(&a, 17);
    if (atomic_fetch_add_explicit(&a, -3, memory_order_acq_rel) != 17) return 1;
    if (atomic_load_explicit(&a, memory_order_acquire) != 14) return 2;
    if (atomic_fetch_add(&b, 0x100000001L) != 0) return 3;
    if (atomic_load(&b) != 0x100000001L) return 4;
    if (atomic_fetch_add_explicit(&a, 1, memory_order_acquire) != 14) return 5;
    if (atomic_fetch_add_explicit(&a, 1, memory_order_release) != 15) return 6;
    if (atomic_fetch_add_explicit(&a, 1, memory_order_relaxed) != 16) return 7;
    return atomic_load(&a) != 17;
}
""")
    dep = root / "build.d"
    command = [launcher, "clang", "-O1", "-MD", "-MF", dep, "-MT", obj,
               "-c", atomic, "-o", obj]
    subprocess.run(command, cwd=root, env=env, check=True)
    assert "stdatomic.h" in dep.read_text()
    asm = output("otool", "-tv", obj)
    for opcode in ("ldaxr", "stlxr", "ldar", "stlr", "ldxr", "stxr"):
        assert opcode in asm, asm
    subprocess.run(["clang", obj, "-o", exe], check=True)
    subprocess.run([exe], check=True)
    # Only the explicitly selected LLVM backend can use the system
    # compiler for object generation. Keep the rejecting PATH for direct runs.
    for flags in ([], ["-flto=thin"]):
        dep.unlink()
        subprocess.run([launcher, "--llvm", command[1], *flags, *command[2:]],
                       cwd=root, check=True)
        assert "stdatomic.h" in dep.read_text()
        subprocess.run(["clang", *flags, obj, "-o", exe], check=True)
        subprocess.run([exe], check=True)
    original = obj.read_bytes()
    atomic.write_text('void bad(void) { __asm__ volatile("nop"); }')
    result = subprocess.run(command, cwd=root, env=env, capture_output=True)
    assert result.returncode and obj.read_bytes() == original and not list(root.glob(".lispect-cc-*"))
    result = subprocess.run([launcher, "--llvm", *command[1:]], cwd=root, capture_output=True)
    assert result.returncode and obj.read_bytes() == original and not list(root.glob(".lispect-cc-*"))

    # Throw from the system C++ runtime across a Lispect frame with
    # a cleanup, typed handlers and a catch-all.
    handlers = root / "handlers.cpp"
    handlers.write_text("""extern void risky();
extern void cleanup();
struct S { ~S() { cleanup(); } };
int any() { try { risky(); return 42; } catch (...) { return 10; } }
int typed() {
    try { S s; risky(); return 42; }
    catch (int) { return 1; }
    catch (double) { return 2; }
}
""")
    subprocess.run([launcher, "clang++", "-O1", "-c", handlers, "-o", obj],
                   cwd=root, env=env, check=True)
    throwing = root / "throw.cpp"
    throwing.write_text("""int any(), typed();
int mode, cleaned;
void cleanup() { ++cleaned; }
void risky() { if (mode == 1) throw 1; if (mode == 2) throw 2.0; }
int main() {
    if (any() != 42 || typed() != 42 || cleaned != 1) return 1;
    mode = 1;
    if (any() != 10 || typed() != 1 || cleaned != 2) return 2;
    mode = 2;
    if (any() != 10 || typed() != 2 || cleaned != 3) return 3;
    return 0;
}
""")
    subprocess.run(["clang++", throwing, obj, "-o", exe], check=True)
    subprocess.run([exe], check=True)

    # Distinct normal and exceptional phi tuples share each invoke.
    # A throw must restore the correct pair without disturbing x0/x1.
    program = subprocess.check_output([unit, "--import"], input=b"""declare i32 @__gxx_personality_v0(...)
declare i64 @risky(i64)
declare void @report(i64, i64)

define i64 @select_path(i64 %x, i64 %y) personality ptr @__gxx_personality_v0 {
entry:
  %flag = icmp slt i64 %x, %y
  br i1 %flag, label %left, label %right
left:
  %a = invoke i64 @risky(i64 %x)
          to label %ok unwind label %fail
right:
  %b = invoke i64 @risky(i64 %y)
          to label %ok unwind label %fail
ok:
  %v = phi i64 [ %a, %left ], [ %b, %right ]
  ret i64 %v
fail:
  %small = phi i64 [ %x, %left ], [ %y, %right ]
  %large = phi i64 [ %y, %left ], [ %x, %right ]
  %caught = landingpad { ptr, i32 }
          cleanup
  call void @report(i64 %small, i64 %large)
  resume { ptr, i32 } %caught
}
""")
    handler = root / "landing.o"
    subprocess.run([unit, "--unit", "-", handler], input=program, env=env, check=True)
    throwing.write_text("""#include <cassert>
extern "C" long select_path(long, long);
static long a, b;
extern "C" long risky(long x) { if (x<0) throw x; return 2*x; }
extern "C" void report(long x,long y) { a=x; b=y; }
int main(){
  assert(select_path(6,2)==4 && select_path(1,4)==2 && a==0 && b==0);
  try { select_path(-5, 3); return 1; } catch (long v) {assert(v==-5 && a==-5 && b==3);}
  try { select_path(43, -81); return 2; } catch (long v) {assert(v==-81 && a==-81 && b==43);}
}
""")
    subprocess.run(["clang++", throwing, handler, "-o", exe], check=True)
    subprocess.run([exe], check=True, timeout=5)

    text = root / "strings.c"
    text.write_text(r'''#include <stdio.h>
int main(void) {
    puts("日本語");
    printf("%s %d %ld %d\n", "C", -12, 1234567890123L, 42);
    return 0;
}
''')
    compile_file(text)
    assert output(exe) == "日本語\nC -12 1234567890123 42\n"
    previous = exe.read_bytes()
    broken = root / "broken.cpp"
    # An ordinary FP64 definition now compiles through the direct
    # frontend. Check its ABI before testing the missing entry point.
    twice = "double twice(double x) { return x+x; }"
    broken.write_text(twice)
    compile_file(broken, "--arm64", "--no-clang", "-c", dest=obj)
    assert "fadd" in output("otool", "-tv", obj)
    caller = root / "caller.cpp"
    caller.write_text("double twice(double); int main(){return twice(-2.25) != -4.5;}\n")
    subprocess.run(["clang++", caller, obj, "-o", ref], check=True)
    subprocess.run([ref], check=True)
    for code, reason in (("int main( {", "broken.cpp"),
                         ('int main() { __asm__ volatile("nop"); }', "cannot translate"),
                         (twice, "link: missing main")):
        broken.write_text(code)
        result = subprocess.run([cli, "compile", broken, "--arm64", "-o", exe], text=True,
                                cwd=root, capture_output=True, env=env)
        assert result.returncode and reason in result.stderr, result
        assert exe.read_bytes() == previous and not list(root.glob(".lispect-apple-*"))
    tls_cpp = root / "tls.cpp"
    tls_cpp.write_text("thread_local int x = 41; int main() { return ++x != 42; }\n")
    compile_file(tls_cpp, "--arm64")
    subprocess.run([exe], check=True)
    for dest in (text, root / "alias", root / "link"):
        if dest.name == "alias":
            os.link(text, dest)
        if dest.name == "link":
            dest.symlink_to(text)
        original = text.read_bytes()
        result = subprocess.run([cli, "compile", text, "-o", dest], capture_output=True, env=env)
        assert result.returncode and text.read_bytes() == original
print("C and C++ source, weak templates, Darwin ABI, guards, IR replay and failed builds passed")
