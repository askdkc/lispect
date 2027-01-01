"""Exercise both macOS frontends, the checked importer and Mach-O output."""
from pathlib import Path
import subprocess
import sys
import tempfile

cli = Path(sys.argv[1]).resolve()
unit = cli.with_name("lispect-unit")
with tempfile.TemporaryDirectory(prefix="Lispect Apple ") as tmp:
    work = Path(tmp)
    objc = work / "hello.m"
    swift = work / "hello.swift"
    objc.write_text('''#import <AppKit/AppKit.h>
@interface Hello : NSObject
- (NSString *)greet:(NSString *)who;
@end
@implementation Hello
- (NSString *)greet:(NSString *)who {
    return [@"Hello, " stringByAppendingString:who];
}
@end
int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *who = argc > 1 ? [NSString stringWithUTF8String:argv[1]]
                                 : NSStringFromClass([NSWindow class]);
        puts([[[Hello new] greet:who] UTF8String]);
    }
    return 0;
}
''')
    swift.write_text('import AppKit\nprint(NSStringFromClass(NSWindow.self))\n')
    for src, expected in [(objc, b"Hello, NSWindow\n"), (swift, b"NSWindow\n")]:
        cmd = [cli, "compile", src.name]
        exe = work / "program"
        obj = work / "module.o"
        subprocess.run([*cmd, "-framework", "AppKit", "-o", exe.name], cwd=work, check=True)
        assert subprocess.check_output([exe]) == expected
        if src == objc:
            assert subprocess.check_output([exe, "世界"], text=True) == "Hello, 世界\n"
        subprocess.run([*cmd, "-c", "-o", obj.name], cwd=work, check=True)
        assert b"Mach-O 64-bit object arm64" in subprocess.check_output(["file", obj])
        assert set(work.iterdir()) == {objc, swift, exe, obj}

    # Valid Clang input outside the importer's supported subset must never
    # reach the executable via an unchecked fallback.
    objc.write_text('int main(void) { __asm__ volatile("nop"); return 0; }\n')
    result = subprocess.run([cli, "compile", objc, "-o", exe], capture_output=True)
    assert result.returncode and b"cannot translate" in result.stderr, result
    assert subprocess.check_output([exe]) == expected

# Cover the ABI spellings even when the installed frontend optimizes them away.
ir = r'''declare ptr @get()
declare ptr @llvm.objc.retainAutoreleasedReturnValue(ptr)
define void @publish(ptr %slot) {
entry:
  %v = call ptr @get() [ "clang.arc.attachedcall"(ptr @llvm.objc.retainAutoreleasedReturnValue) ]
  store atomic ptr %v, ptr %slot release, align 8
  ret void
}
'''
module = subprocess.check_output([unit, "--import"], input=ir, text=True)
assert subprocess.check_output([unit, "-"], input=module, text=True) == ir
for bad in (ir.replace("attachedcall", "unknown"), ir.replace("release,", "acquire,")):
    result = subprocess.run([unit, "--import-checked"], input=bad, text=True, capture_output=True)
    assert result.returncode and "unsupported" in result.stderr, result
print("Objective-C and Swift AppKit, ARC, release stores, object output and failed rebuild passed")

# Balanced Objective-C reference operations can cross a proved helper.
# A precise release, observation or unrelated operand must keep the pair.
def arc_probe(directory, middle="", target="%x", precise=False):
    source = f"""declare ptr @llvm.objc.retain(ptr)
declare void @llvm.objc.release(ptr)
declare void @observe(ptr)
define internal i64 @peek(ptr %object) {{
entry:
  %v = ptrtoint ptr %object to i64
  ret i64 %v
}}
define ptr @test(ptr %x, ptr %y) {{
entry:
  %owned = call ptr @llvm.objc.retain(ptr %x)
{middle}  call void @llvm.objc.release(ptr {target}){'' if precise else ', !clang.imprecise_release !0'}
  ret ptr %owned
}}
!0 = !{{}}
"""
    data = subprocess.check_output([unit, "--import"], input=source.encode())
    with tempfile.TemporaryDirectory(dir=directory) as tmp:
        path = Path(tmp) / "call.o"
        subprocess.run([unit, "--unit", "-", path], input=data, check=True)
        return set(subprocess.check_output(["nm", "-u", path], text=True).split())


with tempfile.TemporaryDirectory(prefix="Lispect ownership ") as tmp:
    work = Path(tmp)
    pair = {"_objc_retain", "_objc_release"}
    assert not pair & arc_probe(tmp)
    assert not pair & arc_probe(tmp, "  %n = call i64 @peek(ptr %x)\n", "%owned")
    assert pair <= arc_probe(tmp, precise=True)
    assert pair <= arc_probe(tmp, target="%y")
    assert pair <= arc_probe(tmp, "  call void @observe(ptr %owned)\n")
    assert pair <= arc_probe(tmp, "  %v = load volatile ptr, ptr %y, align 8\n")
    slots = b"""declare ptr @llvm.objc.loadWeakRetained(ptr)
define ptr @test() {
entry:
  %slot = alloca i32, align 4
  %value = call ptr @llvm.objc.loadWeakRetained(ptr %slot)
  ret ptr %value
}
"""
    bad_slot = subprocess.run([unit, "--import-checked"], input=slots, capture_output=True)
    assert bad_slot.returncode and b"outside allocation" in bad_slot.stderr

    # Real independently compiled clients check +1 returns, weak zeroing,
    # object identity and observable dealloc/deinit order.
    fixtures = Path(__file__).resolve().parents[1] / "bench/native/ownership"
    for ext, order in (("m", "21"), ("swift", "12")):
        obj = work / ("producer-" + ext + ".o")
        exe = work / "ownership"
        subprocess.run([cli, "compile", fixtures / ("Objects." + ext), "--arm64", "-c", "-o", obj], check=True)
        if ext == "m":
            link = ["clang", "-fobjc-arc", "-O2", "-framework", "Foundation"]
            assert b"_objc_loadWeakRetained" in subprocess.check_output(["nm", "-u", obj])
        else:
            link = ["swiftc", "-O", "-module-name", "Consumer"]
            assert b"_swift_unknownObjectRetain" in subprocess.check_output(["nm", "-u", obj])
        subprocess.run([*link, fixtures / ("Client." + ext), obj, "-o", exe], check=True)
        values = subprocess.check_output([exe, "2049"], text=True).split()
        assert values[:2] == [order, "3073"] and int(values[2]) > 0

print("ARC barriers, weak slots, transferred results and destruction order passed")
