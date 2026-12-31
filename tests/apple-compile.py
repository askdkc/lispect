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
