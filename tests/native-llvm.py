"""Guarded LLVM code generation must cross the same typed IR boundary as Emacs."""
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
native = runpy.run_path("tools/native-unit.py")
source = """#include <stdio.h>
struct item { long key; long value; };
struct item table[4] = {{1,11},{2,22},{3,33},{4,44}};
typedef long (*Operation)(long);
__attribute__((noinline)) long dispatch(long n, Operation op) {
  return op(table[n].value);
}
long square(long x) {return x*x;}
long inc(long x) {return x+1;}
int main(int argc, char **argv) {
  printf("%ld\\n",dispatch(argc & 3, argc==2 ? square : inc));
}
"""

with tempfile.TemporaryDirectory(prefix="Typed IR ") as tmp:
    work = Path(tmp)
    src = work / "table.c"
    src.write_text(source)
    lir = work / "table.lir"
    exe = work / "checked"

    def compile_file(path, *flags, output=exe):
        subprocess.run([cli, "compile", path, "--llvm", *flags, "-o", output], check=True, cwd=work)

    compile_file(src, "--emit-ir", output=lir)
    program = lir.read_bytes()
    assert program.startswith(b"(native-module 1)")
    assert b'(record "%struct.item" natural i64 i64)' in program
    assert b'(global "@table" mutable' in program
    generated = native["checked_llvm"](unit, program)
    assert "call void @__lispect_span(ptr @table," in generated
    assert "call void @__lispect_callee(ptr %op)" in generated
    checked = subprocess.check_output([unit, "--clang-llvm", "clang", "-O2", src], text=True)
    assert "call void @__lispect_span(ptr @table," in checked
    assert "call void @__lispect_callee(ptr %op)" in checked
    # Clang leaves the entry label implicit in some C++ support functions.
    # Arguments and blocks share a numeric namespace, including phi sources.
    implicit = b"""define i64 @pick(i64 %0, i1 %flag) {
  %2 = add i64 %0, 1
  br i1 %flag, label %yes, label %end
yes:
  br label %end
end:
  %value = phi i64 [ %2, %1 ], [ %0, %yes ]
  ret i64 %value
}
"""
    imported = subprocess.check_output([unit, "--import"], input=implicit)
    regenerated = subprocess.check_output([unit, "-"], input=imported)
    assert b"\n1:\n" in regenerated
    subprocess.run(["clang", "-x", "ir", "-Wno-override-module", "-c", "-", "-o", work / "pick.o"],
                   input=regenerated, check=True)
    for path in (src, lir):
        compile_file(path)
        for n, expected in enumerate((23, 1089, 45, 12)):
            assert subprocess.check_output([exe, *(["arg"] * n)], text=True) == f"{expected}\n"
    # The full Darwin emitter now handles these same guards from C
    # and serialized IR, including the indirect call.
    for path in (src, lir):
        subprocess.run([cli, "compile", path, "--arm64", "-o", exe], check=True)
        for n, expected in enumerate((23, 1089, 45, 12)):
            assert subprocess.check_output([exe, *(["arg"] * n)], text=True) == f"{expected}\n"
    saved = exe.read_bytes()
    invalid = program.replace(b'(i64 "%n")', b'(ptr "%n")', 1)
    assert invalid != program
    lir.write_bytes(invalid)
    for flag in ("--arm64", "--llvm"):
        why = "operand type mismatch"
        failure = subprocess.run([cli, "compile", lir, flag, "-o", exe], capture_output=True, text=True)
        assert failure.returncode and why in failure.stderr, failure
        assert exe.read_bytes() == saved
print("Typed record, global bounds and indirect call guards preserved from source and saved IR")
