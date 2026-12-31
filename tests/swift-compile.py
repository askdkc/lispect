"""Exercise the native command from outside the checkout and check Swift ABI handling."""
from pathlib import Path
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")

with tempfile.TemporaryDirectory(prefix="Swift test ") as tmp:
    work = Path(tmp)
    source = work / "hello.swift"
    exe = work / "hello"
    cmd = [cli, "compile", source.name, "-o", exe.name]
    source.write_text('print("Hello, world!")\n')
    subprocess.run(cmd, cwd=work, check=True)
    assert subprocess.check_output([exe]) == b"Hello, world!\n"

    source.write_text(r'print("Hello, \(CommandLine.arguments.last!)!")' + "\n")
    subprocess.run(cmd, cwd=work, check=True)
    assert subprocess.check_output([exe, "世界"], text=True) == "Hello, 世界!\n"

    source.write_text("let broken =\n")
    result = subprocess.run(cmd, cwd=work, capture_output=True)
    assert result.returncode and b"hello.swift" in result.stderr, result
    assert subprocess.check_output([exe, "again"]) == b"Hello, again!\n"
    assert set(work.iterdir()) == {source, exe}

# Exercise both directions even if a newer Swift toolchain changes print's IR.
ir = """declare swiftcc ptr @lookup(ptr)

define ptr @test(ptr %0) {
entry:
  %1 = load atomic ptr, ptr %0 monotonic, align 8
  %2 = call swiftcc ptr @lookup(ptr %1)
  store atomic ptr %2, ptr %0 monotonic, align 8
  ret ptr %2
}
"""
for valid in (ir, ir.replace("monotonic", "acquire", 1), ir.replace("monotonic", "seq_cst")):
    module = subprocess.check_output([unit, "--import"], input=valid, text=True)
    assert subprocess.check_output([unit, "-"], input=module, text=True) == valid
for bad, message in [
    (ir.replace("call swiftcc", "call fastcc"), "calling convention mismatch"),
    (ir.replace("declare swiftcc", "declare"), "calling convention mismatch"),
    (ir.replace("monotonic", "release", 1), "unsupported atomic ordering"),
]:
    result = subprocess.run([unit, "--import-checked"], input=bad, text=True, capture_output=True)
    assert result.returncode and message in result.stderr, result
print("Swift executable, arguments, failed rebuild, calling conventions and atomic operations passed")
