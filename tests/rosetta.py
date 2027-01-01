"""Differential tests for tools/lispect rosetta on an Apple silicon host."""

import argparse
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import rosetta

CLI = ROOT / 'tools/lispect'
WINDOWS = ROOT / 'target/windows'
MATH = """
(defun math ((a i64) (b i64)) unit
  (print (+ a b)) (print (- a b)) (print (* a b))
  (print (< a b)) (print (> a b)) (print (<= a b)) (print (>= a b))
  (print (= a b)) (print (not (= a b)))
  (print (shl a b)) (print (shr a b))
  (print (/ a b)) (print (rem a b)))
(math (arg-int 0) (arg-int 1))
"""
MASKS = """
(defun masks ((x i64)) i64
  (logior (* (logand x 524287) 8)
          (logxor (logand x -16) 71777214294589695)))
(defun alternate ((x i64)) i64 (logior (* x 4) 6148914691236517205))
(print (masks (arg-int 0)))
(print (alternate (arg-int 0)))
"""


def check_services():
    source = (ROOT / 'compiler/arm64.lisp').read_text()
    names = ' '.join(re.findall(r'\(read-all "([^"]+)"', source.split('(defun arm-word')[0])).split()
    assert names == [('p_' if i >= 6 else '') + slot.split(':')[0]
                     for i, slot in enumerate(rosetta.SERVICES)]


def check_masks():
    # Exhaust N:immr:imms with a bit-by-bit, independently rotated lane.
    for field in range(8192):
        s, rot = field & 63, field >> 6 & 63
        w = 0x92000000 | field << 10
        width = 64 if field & 4096 else next(
            (1 << i for i in range(5, 0, -1) if not s >> i & 1), 0)
        if not width or s % width == width - 1:
            try:
                rosetta.logical_mask(w)
            except ValueError:
                continue
            raise AssertionError(f'accepted reserved immediate {w:#x}')
        expected = sum(1 << i for i in range(64) if (i + rot) % width <= s % width)
        assert rosetta.logical_mask(w) == expected, hex(w)


def check_pe(path):
    blob = path.read_bytes()
    assert blob[:2] == b'MZ'
    pe, = struct.unpack_from('<I', blob, 60)
    assert blob[pe:pe+6] == b'PE\0\0\x64\x86'
    assert struct.unpack_from('<H', blob, pe+24)[0] == 0x20b
    assert struct.unpack_from('<H', blob, pe+24+68)[0] == 3


def rejected(work, image, mode):
    src, dest = work/'broken', work/'keep'
    dest.write_bytes(b'original')
    for bad in (b'', b'not a Mach-O', image[:1024], image):
        src.write_bytes(bad)
        proc = subprocess.run([CLI, 'rosetta', src, '--emit-c', '-o', dest], capture_output=True)
        assert proc.returncode and b'lispect rosetta:' in proc.stderr, proc
        assert dest.read_bytes() == b'original'
        if mode == 'windows':
            proc = subprocess.run([WINDOWS/'runner', src], capture_output=True)
            assert proc.returncode == 1 and b'lispect:' in proc.stderr, proc


def wrong_target(work, arm):
    # A misconfigured cross compiler must not replace an existing executable.
    compiler = work/'wrong-cc'
    compiler.write_text('#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done\nprintf bad > "$2"\n')
    compiler.chmod(0o755)
    dest = work/'keep'
    proc = subprocess.run([CLI, 'rosetta', arm, '--target', 'linux', '-o', dest],
                          env=dict(os.environ, LISPECT_LINUX_CC=str(compiler)), capture_output=True)
    assert proc.returncode and b'x86-64 ELF' in proc.stderr, proc
    assert dest.read_bytes() == b'original'


def run(work, mode):
    if mode == 'windows':
        check_pe(WINDOWS/'Rosetta.exe')
        check_pe(WINDOWS/'lispect.exe')
    if mode == 'vm-blink':
        shutil.copy2(WINDOWS/'runner-linux', work/'runner')
    (work/'math.lisp').write_text(MATH)
    (work/'masks.lisp').write_text(MASKS)
    (work/'input').write_text('abcあ<& >"\n')
    cases = [('examples/' + f + '.lisp', ['']) for f in
             'closures collector borrow graphs script higher-order safe fold lists macros ownership while'.split()]
    cases += [('examples/squares.el', ['']), ('examples/squares.cl', ['']),
              ('bench/native/fib.lisp', ['39']), ('bench/native/list.lisp', ['30000']),
              ('bench/native/series.lisp', ['-33 14 3 -7 100']),
              ('bench/mix.lisp', ['0', '15', '16', '17', '100003']),
              ('bench/solid/volume.lisp', ['6 24 5']),
              (work/'masks.lisp', ['0', '-1', '524288', '-317', '-9223372036854775808']),
              (work/'math.lisp', ['-9223372036854775808 -1', '-7 3', '7 -3', '33 65', '1 0'])]
    cases += [('bench/native/' + name + '.lisp', ['input']) for name in
              ('escape-html', 'escape-json', 'percent-encode', 'report-csv')]
    checks = 0
    for i, (path, inputs) in enumerate(cases):
        arm, x86 = work/'arm', work/f'intel{i}'
        subprocess.run([CLI, 'build', ROOT/path, '-o', arm], check=True)
        if i == 0:
            data = bytearray(arm.read_bytes())
            rosetta.program(data)[2] = 0xffffffff
            rejected(work, data, mode)
            wrong_target(work, arm)
        if mode == 'vm-blink':
            runner = ['blink', '-jm', '-C', work, '/runner', '/arm']
        elif mode == 'windows':
            subprocess.run([CLI, 'rosetta', arm, '--target', 'windows', '-o', x86], check=True)
            check_pe(x86)
            runner = [WINDOWS/'runner', arm]
        else:
            target = 'linux' if mode.startswith('linux-') else 'macos'
            subprocess.run([CLI, 'rosetta', arm, '--target', target, '-o', x86], check=True)
            header = x86.read_bytes()[:20]
            if target == 'macos':
                assert struct.unpack_from('<II', header) == (0xfeedfacf, 0x1000007)
            else:
                assert header[:5] == b'\x7fELF\x02' and header[18:20] == b'\x3e\0'
            if mode in ('build', 'linux-build'):
                continue
            runner = [x86]
            if mode == 'linux-blink':
                runner = ['blink', '-jm', '-C', work, '/' + x86.name]
        for args in inputs:
            def result(command):
                p = subprocess.run(command + args.split(), cwd=work, capture_output=True,
                                   env=dict(os.environ, HOME=str(work), TMPDIR=str(work)), timeout=90)
                return p.returncode, p.stdout, p.stderr
            expected = result([arm])
            assert expected[0] == (1 if args == '1 0' else 0), (path, args, expected)
            actual = result(runner)
            assert actual == expected, (path, args, expected, actual)
            checks += 1
    print(f'{mode}: {len(cases)} programs, {checks} execution comparisons passed')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', choices=['build', 'native', 'linux-build', 'linux-blink',
                                         'windows', 'vm-blink'])
    check_services()
    check_masks()
    with tempfile.TemporaryDirectory(dir=ROOT/'target') as temp:
        run(Path(temp), parser.parse_args().mode)
