"""Bootstrap an x86-64 compiler from the compressed seed on Linux or Windows."""

import gzip
import hashlib
import os
import platform
import subprocess
import tempfile
from pathlib import Path

from rosetta import ROOT, build_linux, program, translate


def main():
    os.chdir(ROOT)
    windows = os.name == 'nt'
    out = ROOT / ('target/windows' if windows else 'target/x86_64')
    out.mkdir(parents=True, exist_ok=True)
    archive = Path('bootstrap/lispect-arm64.gz').read_bytes()
    digest = Path('bootstrap/lispect-arm64.sha256').read_text().split()[0]
    if hashlib.sha256(archive).hexdigest() != digest:
        raise SystemExit('Lispect bootstrap seed checksum mismatch')
    with tempfile.TemporaryDirectory(dir=out) as tmp:
        work = Path(tmp)
        seed = work / 'seed.c'
        with seed.open('w') as stream:
            translate(program(gzip.decompress(archive)), stream)

        def host(source):
            exe = source.with_suffix('.exe' if windows else '')
            cc = ([os.environ.get('LISPECT_ZIG', 'zig'), 'cc', '-municode', '-s']
                  if windows else [os.environ.get('CC', 'cc')])
            subprocess.run([*cc, '-std=c11', '-O0', '-Icompiler',
                            source, '-lm', '-o', exe], check=True)
            return exe

        # As in bootstrap/build.lisp, only the trusted first stage needs
        # syntax shims for the old seed. Recompile the original source twice.
        source = Path('compiler/lispect.lisp')
        compat = work / 'driver.lisp'
        compat.write_bytes(b'(defmacro share (v) `,v)\n(defmacro unsafe (op) `,op)\n'
                           + source.read_bytes())
        compiler = host(seed)
        for i, path in enumerate([compat, source, source]):
            unit = work / f'stage{i}.c'
            with unit.open('wb') as stream:
                subprocess.run([compiler, 'emit-c', path], stdout=stream, check=True)
            if i < 2:
                compiler = host(unit)
        if unit.read_bytes() != (work / 'stage1.c').read_bytes():
            raise SystemExit('Lispect bootstrap C output differs between generations')
        if windows:
            binary = host(unit)
            for name in ('lispect.h', 'lispect-windows.h', 'lispect-win-argv.h'):
                (out / name).write_bytes((ROOT / 'compiler' / name).read_bytes())
            binary.replace(out / 'lispect.exe')
            return
        binary = work / 'lispect'
        build_linux(unit, binary)
        if platform.system() == 'Linux' and platform.machine() == 'x86_64':
            subprocess.run([binary, 'check', 'examples/closures.lisp'], check=True)
        binary.replace(out / 'lispect')


if __name__ == '__main__':
    main()
