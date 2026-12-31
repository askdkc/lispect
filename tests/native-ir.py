"""Integration tests for the common checker and direct Darwin code generator."""
from pathlib import Path
import os
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
example = Path("examples/native-ir.ll").resolve()


def lower(mode, text):
    return subprocess.check_output([unit, mode], input=text, text=True)


def rejected(mode, text, reason):
    result = subprocess.run([unit, mode], input=text, text=True, capture_output=True)
    assert result.returncode and not result.stdout and reason in result.stderr, result


with tempfile.TemporaryDirectory(prefix="Lispect IR ") as tmp:
    work = Path(tmp)
    lir = work / "compute.lir"
    obj = work / "compute.o"
    exe = work / "test"

    def compile_file(src, *flags, output=obj, env=None):
        subprocess.run([cli, "compile", src, *flags, "-o", output], check=True, cwd=work, env=env)

    compile_file(example.with_name("arm64.lir"), output=exe)
    subprocess.run([exe], check=True)
    compile_file(example, "--emit-ir", output=lir)
    code = lir.read_text()
    assert code == lower("--import", example.read_text())
    assert lower("--check-ir", code) == ""
    assert "shl i64 %a, 3" in lower("--rewrite", code)
    # Neither assembler nor compiler is allowed for IR -> object.
    blocked = work / "blocked"
    blocked.mkdir()
    for command in ["clang", "as", "swiftc"]:
        path = blocked / command
        path.write_text("#!/bin/sh\nexit 77\n")
        path.chmod(0o755)
    isolated = dict(os.environ, PATH=f"{blocked}:{os.environ['PATH']}")
    compile_file(lir, "-c", env=isolated)
    direct = obj.read_bytes()
    compile_file(example, "-c", env=isolated)
    assert obj.read_bytes() == direct
    assert "ARM64" in subprocess.check_output(["otool", "-hv", obj], text=True)
    assert "_adjust" in subprocess.check_output(["otool", "-rv", obj], text=True)
    assert "lsl" in subprocess.check_output(["otool", "-tv", obj], text=True)
    harness = work / "check.c"
    harness.write_text("""
#include <stdint.h>
#include <stdio.h>
uint64_t adjust(uint64_t x) { return x+2; }
extern uint64_t compute(uint64_t,uint64_t,int64_t);
int main(void) {
  for (int i=-2; i<80; ++i) {
    uint64_t value=compute(UINT64_MAX,5,i);
    if (value != ((i>0 && i%2) ? 42 : UINT64_MAX-5)) return 1;
    printf("%llu\\n", (unsigned long long)value);
  }
}
""")
    def run(*inputs):
        subprocess.run(["clang", "-O2", harness, *inputs, "-o", exe], check=True)
        return subprocess.check_output([exe])

    assert run(obj) == run(example)
    for old, new, why in [
        ("(native-module 1)", "(native-module 2)", "module version"),
        ("(binary mul", "(binary unknown", "binary operation"),
        ('(stack "i64"', '(stack "i32"', "outside allocation"),
        ("(return 11)", "(return 9)", "does not dominate"),
        ('(binary sub "" 7', '(binary sub "" 9', "use before SSA definition"),
        ('(binary mul "" 5', '(binary mul "" 8', "operand type mismatch"),
    ]:
        assert old in code
        for mode in ("--check-ir", "--rewrite", "--arm64"):
            rejected(mode, code.replace(old, new), why)

    released = """declare ptr @malloc(i64)
declare void @free(ptr)
define i64 @bad() {
entry:
  %p = call ptr @malloc(i64 8)
  call void @free(ptr %p)
  %value = load i64, ptr %p, align 8
  ret i64 %value
}
"""
    rejected("--import", released, "outside allocation lifetime")
    raw = work / "input.ll"
    raw.write_text("""define i64 @unknown(ptr %p) {
entry:
  %x = load i64, ptr %p, align 8
  ret i64 %x
}
""")
    failure = subprocess.run([cli, "compile", raw, "-c", "-o", obj], capture_output=True)
    assert failure.returncode and b"arm64:" in failure.stderr and obj.read_bytes() == direct, failure

    # Compare with the platform backend over sign boundaries, narrow
    # arithmetic, signed/unsigned comparisons and both shift directions.
    raw = work / "math.ll"
    definitions = []
    checks = []
    for width in (32, 64):
        ty = f"i{width}"
        ct = f"uint{width}_t"
        for op in ("add sub mul udiv sdiv urem srem and or xor shl lshr ashr eq ne slt sle sgt sge ult ule ugt uge").split():
            name = f"op_{op}_{width}"
            if op in "eq ne slt sle sgt sge ult ule ugt uge".split():
                body = f"%c = icmp {op} {ty} %x, %y\n  %r = zext i1 %c to {ty}"
            elif op in ("udiv", "sdiv", "urem", "srem"):
                body = (f"%k = and {ty} %y, 31\n  %d = add {ty} %k, 1\n"
                        f"  %r = {op} {ty} %x, %d")
            elif op in ("shl", "lshr", "ashr"):
                body = f"%k = and {ty} %y, {width-1}\n  %r = {op} {ty} %x, %k"
            else:
                body = f"%r = {op} {ty} %x, %y"
            definitions.append(f"define {ty} @{name}({ty} %x, {ty} %y) {{\nentry:\n  {body}\n  ret {ty} %r\n}}\n")
            checks.append(f'extern {ct} {name}({ct},{ct}); printf("%llu\\n",(unsigned long long){name}(a[i],a[j]));')
    raw.write_text("\n".join(definitions))
    harness.write_text("""#include <stdint.h>
#include <stdio.h>
int main(void) {
    uint64_t a[]={0,1,7,31,32,63,0x80000000,0x8000000000000000ULL,UINT64_MAX};
    for (int i=0;i<9;i++) for (int j=0;j<9;j++) {
""" + "\n".join(checks) + "\n}}\n")
    compile_file(raw, "-c")
    assert run(obj) == run(raw)

    objc = work / "app.m"
    objc.write_text("int main(int n, char **args) { return n == 2 ? 42 : 3; }\n")
    compile_file(objc, "--arm64", output=exe)
    assert subprocess.run([exe, "a"]).returncode == 42
    assert subprocess.run([exe]).returncode == 3
    swift = work / "scale.swift"
    swift.write_text('@_cdecl("scale")\npublic func scale(_ x: Int64) -> Int64 { x &* 8 }\n')
    compile_file(swift, "--arm64", "-c")
    harness.write_text("extern long scale(long); int main(void){return scale(-5)!=-40;}\n")
    run(obj)
    compile_file(swift, "--arm64", output=exe)
    subprocess.run([exe], check=True)
print("Common IR, SSA, bounds, lifetime, direct ARM64 objects, calls, Swift and Objective-C passed")
