"""Link the native Lispect runtime and ARM64 program on an x86-64 Linux host."""
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile

from rosetta import ROOT, program


def main():
    os.chdir(ROOT)
    compiler = ROOT / 'target/x86_64/lispect'
    source = Path('compiler/lispect.lisp')
    out = ROOT / 'target/arm64'
    out.mkdir(parents=True, exist_ok=True)
    # Keep the exact compiler inputs and section layout used by bootstrap/native.lisp.
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        work = Path(tmp)
        driver = work / 'driver'
        body = source.read_bytes()
        if not body.endswith(b'(main)\n'):
            raise SystemExit('missing compiler entry point')
        driver_source = work / 'driver.lisp'
        driver_source.write_bytes(body[:-7] + Path('bootstrap/native.lisp').read_bytes())
        subprocess.run([compiler, 'build', driver_source, '-o', driver], check=True)
        runtime = ['runtime/' + name + '.lisp' for name in
                   ('heap', 'values', 'io', 'console', 'process', 'image')]
        assembly = subprocess.check_output([driver, 'assembly', *runtime])
        marker = b'_program:\n.space 4194304\n'
        lines = subprocess.check_output([driver, 'words', source]).splitlines()
        if assembly.count(marker) != 1 or lines[0] != b'// lispect-arm64-v1':
            raise SystemExit('unexpected ARM64 bootstrap format')
        image = b''.join(struct.pack('<I', int(word)) for word in lines[1:])
        if not 0 < len(image) <= 4194304:
            raise SystemExit('invalid program length')
        image = image.ljust(4194304, b'\0')
        (work / 'program.bin').write_bytes(image)
        # Place the program before linking so the linker signs the complete binary.
        (work / 'runtime.s').write_bytes(assembly.replace(marker, b'_program:\n.incbin "program.bin"\n'))
        subprocess.run(['clang', '-target', 'arm64-apple-macos13', '-c', 'runtime.s',
                        '-o', 'runtime.o'], cwd=work, check=True)
        sdk = Path(sys.argv[1]).resolve()
        if not (sdk / 'libSystem.tbd').is_file():
            raise SystemExit('expected the Darwin libSystem stub directory')
        subprocess.run(['ld64.lld', '-arch', 'arm64', '-platform_version', 'macos', '13.0', '13.0',
                        '-L', sdk, '-lSystem', '-no_uuid', '-adhoc_codesign',
                        '-o', 'lispect', 'runtime.o'], cwd=work, check=True)
        binary = work / 'lispect'
        if program(binary.read_bytes()).tobytes() != image:
            raise SystemExit('linked program differs from ARM64 compiler output')
        binary.replace(out / 'lispect')


if __name__ == '__main__':
    main()
