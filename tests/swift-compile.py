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

# Verify the ownership pass at its actual SIL input. The result may
# alias the second formal. A copy returned to the client still owns +1.
import runpy
ownership = runpy.run_path(str(Path(__file__).resolve().parents[1] / "tools/swift-ownership.py"))
sil = """sil_stage canonical
sil [ossa] @$sClient : $@convention(thin) (@guaranteed AnyObject, @guaranteed AnyObject) -> UInt {
bb0(%0 : @guaranteed $AnyObject, %1 : @guaranteed $AnyObject):
  %2 = function_ref @$sForward : $@convention(thin) (@guaranteed AnyObject, @guaranteed AnyObject) -> @owned AnyObject
  %3 = apply %2(%0, %1) : $@convention(thin) (@guaranteed AnyObject, @guaranteed AnyObject) -> @owned AnyObject
  %4 = begin_borrow %3
  %5 = ref_to_raw_pointer %4 to $Builtin.RawPointer
  end_borrow %4
  %6 = builtin "ptrtoint_Word"(%5) : $Builtin.Word
  %7 = builtin "zextOrBitCast_Word_Int64"(%6) : $Builtin.Int64
  %8 = struct $UInt (%7)
  destroy_value %3
  return %8
} // end sil function '$sClient'
sil [ossa] @$sForward : $@convention(thin) (@guaranteed AnyObject, @guaranteed AnyObject) -> @owned AnyObject {
bb0(%0 : @guaranteed $AnyObject, %1 : @guaranteed $AnyObject):
  %2 = copy_value %1
  return %2
} // end sil function '$sForward'
"""
lowered, stats = ownership["lower"](sil)
assert stats == dict(functions=2, copies=1, forwarded=1, destroyed=1, retained_returns=1)
assert b'cast ptrtoint "" ptr 1' in lowered and b'ObjectRelease' not in lowered
assert lowered.count(b'ObjectRetain') == 2  # declaration and one escaping return
subprocess.run([unit, '--check-ir'], input=lowered, check=True)
for invalid in (
    sil.replace('end_borrow %4', ''),
    sil.replace('end_borrow %4', 'destroy_value %3\n  end_borrow %4'),
    sil.replace('destroy_value %3', 'destroy_value %3\n  destroy_value %3'),
    sil.replace('destroy_value %3', 'destroy_value %1'),
    sil.replace('return %2', 'return %1'),
    sil.replace('copy_value %1', 'load_weak %1'),
    sil.replace('%2 = copy_value %1', 'strong_release %0\n  %2 = copy_value %1'),
    sil.replace('function_ref @$sForward', 'function_ref @$sForeign'),
    sil.replace('ref_to_raw_pointer %4', 'ref_to_raw_pointer %3').replace('destroy_value %3', 'yield %3'),
    sil.replace('return %8', 'br bb1\nbb1:\n  return %8'),
    sil.replace('sil [ossa]', 'sil [dynamically_replacable] [ossa]'),
):
    try:
        ownership["lower"](invalid)
    except ownership["UnsupportedSIL"]:
        pass
    else:
        raise AssertionError("unproved ownership or effects accepted")
print("SIL return origin, borrowed uses, unknown effects and transfer checks passed")
