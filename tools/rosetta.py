#!/usr/bin/env python3
"""Static translation of Lispect ARM64 program words to x86-64 via C11."""

import argparse
import os
from pathlib import Path
import platform
import shutil
import struct
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def program(data):
    """Read __TEXT,__lispect without loading or executing the source image."""
    magic, cpu, _, kind, count, size, _, _ = struct.unpack_from('<8I', data)
    if (magic, cpu, kind) != (0xfeedfacf, 0x100000c, 2) or 32 + size > len(data):
        raise ValueError('expected a thin ARM64 Lispect Mach-O executable')
    pos = 32
    for _ in range(count):
        cmd, length = struct.unpack_from('<II', data, pos)
        if length < 8 or pos + length > 32 + size:
            raise ValueError('invalid Mach-O load command')
        if cmd == 25:
            sections, = struct.unpack_from('<I', data, pos + 64)
            if 72 + 80 * sections > length:
                raise ValueError('invalid Mach-O section count')
            for i in range(sections):
                name, segment, _, n, off = struct.unpack_from('<16s16sQQI', data, pos + 72 + 80*i)
                if (name.rstrip(b'\0'), segment.rstrip(b'\0')) == (b'__lispect', b'__TEXT'):
                    if n % 4 or n > 4194304 or off < 32 + size or off + n > len(data):
                        raise ValueError('invalid Lispect program extent')
                    return memoryview(data)[off:off+n].cast('I')
        pos += length
    raise ValueError('missing __TEXT,__lispect')


# Slot order in arm-unit. Digits give the number of V operands after x0.
SERVICES = """
enter leave clear closure requires ensures
node:1 same:2 tag:1 retag:2 size:1 at:2 push:2 set:3 cons:2 car:1 cdr:1 endp:1 length:1 showlist:1
bytes:1 byte:2 slice:3 cat:2 join:2 lower:1 decimal:1 numeric:1 integer:1 streq:2 div:2 rem:2
print:1 write:1 showint:1 showbool:1 shownode:1 showfn:1 showunit:1 assert:1
argc:0 arg:1 argint:1 argor:2 read:1 gc:0 live:0 cycles:0 root20:1 z3:1 probe:1 build:3 run:2
error:1 assemble:5 step:3 isarm:0 process:2 console:2 location:3 append:4 shared:1 exclusive:1
unborrow:1 mapbytes
""".split()


def service(slot):
    name = SERVICES[slot]
    if slot < 6:
        return ['x[0] = (U)enter(x[0]);', 'leave((V*)x[0], num(0));',
                'clear((V*)x[0], x[1]);',
                '*(V*)x[0] = closure((Code)x[3], x[2], (V*)x[1]);',
                'die("requires failed");', 'die("ensures failed");'][slot]
    if name == 'mapbytes':
        return '*(V*)x[0] = mapbytes(*(V*)x[1], (const uint32_t*)x[2]);'
    symbol, arity = name.split(":")
    args = ', '.join(f'*(V*)x[{i+1}]' for i in range(int(arity)))
    return f'*(V*)x[0] = p_{symbol}({args});'


def signed(n, bits):
    sign = 1 << (bits - 1)
    return (n & (sign - 1)) - (n & sign)


def condition(cc):
    return 'left ' + {0:'==', 1:'!=', 10:'>=', 11:'<', 12:'>', 13:'<='}[cc] + ' right'


# These saves/restores disappear because each translated function owns
# its registers. x0,x1 in the recurrence helper are saved separately.
FRAME = {
    0xa9bc7bfd, 0x910003fd, 0xa90153f3, 0xa9025bf5, 0xf9001bf7,
    0xf9401bf7, 0xa9425bf5, 0xa94153f3, 0xa8c47bfd, 0x910003bf, 0xd503201f,
    0xa9bf53f3, 0xa9bf5bf5, 0xa9bf7bfd, 0xa8c17bfd, 0xa8c15bf5, 0xa8c153f3,
    0x6dbf27e8, 0x6dbf2fea, 0x6dbf37ec, 0x6dbf3fee,
    0x6cc127e8, 0x6cc12fea, 0x6cc137ec, 0x6cc13fee,
}


def vector(w, d, a, b):
    # Keep 32-bit lane arithmetic unsigned until a signed operation needs it.
    # Each emitted loop is independent and can be vectorized by the host.
    op = w & 0xfffffc00
    if op in (0x1e260000, 0x9e660000):
        field = 'w' if op == 0x1e260000 else 'q'
        return f'x[{d}] = v[{a}].{field}[0];'
    if op == 0x4e080c00:
        return f'v[{d}].q[0] = v[{d}].q[1] = x[{a}];'
    if op == 0x4e181c00:
        return f'v[{d}].q[1] = x[{a}];'
    if op == 0x5ef1b800:
        return f'v[{d}].q[0] = v[{a}].q[0] + v[{a}].q[1];'
    if op == 0x4eb1b800:
        return f'v[{d}].w[0] = ' + ' + '.join(f'v[{a}].w[{i}]' for i in range(4)) + ';'
    if op == 0x6eb0a800:
        return (f'{{ uint32_t m = 0; for(int i=0;i<4;i++) if(v[{a}].w[i]>m) '
                f'm=v[{a}].w[i]; v[{d}].w[0]=m; }}')
    if op == 0x6ea06800:
        return f'for(int i=0;i<2;i++) v[{d}].q[i] += (U)v[{a}].w[2*i] + v[{a}].w[2*i+1];'
    if op & 0xffe0ffff == 0x4ee08400:
        return f'for(int i=0;i<2;i++) v[{d}].q[i] = v[{a}].q[i] + v[{b}].q[i];'
    dest = f'v[{d}].w[i]'
    lhs, rhs = f'v[{a}].w[i]', f'v[{b}].w[i]'
    sa, sb = '(int32_t)' + lhs, '(int32_t)' + rhs
    if w & ~31 in (0x4f000400, 0x4f000480):
        expr = str((w >> 5) & 7)
    elif op == 0x4e21d800:
        dest, expr = f'v[{d}].f[i]', f'(float){sa}'
    elif op == 0x6ea1f800:
        dest, expr = f'v[{d}].f[i]', f'__builtin_sqrtf(v[{a}].f[i])'
    elif op == 0x4ea1b800:
        expr = f'(int32_t)v[{a}].f[i]'
    else:
        expr = {0x4e040c00: f'x[{a}]', 0x6e205800: '~'+lhs, 0x6ea0b800: '0u-'+lhs}.get(op)
        if expr is None:
            expr = {
                0x4e201c00: f'{lhs} & {rhs}', 0x4ea01c00: f'{lhs} | {rhs}',
                0x6e201c00: f'{lhs} ^ {rhs}', 0x4ea08400: f'{lhs} + {rhs}',
                0x6ea08400: f'{lhs} - {rhs}', 0x4ea09c00: f'{lhs} * {rhs}',
                0x4ea03400: f'-({sa} > {sb})', 0x4ea03c00: f'-({sa} >= {sb})',
                0x6ea08c00: f'-({lhs} == {rhs})', 0x4ea04400: f'sshl32({lhs}, {rhs})',
                0x4ea06400: f'{sa} > {sb} ? {lhs} : {rhs}',
                0x4ea06c00: f'{sa} < {sb} ? {lhs} : {rhs}',
                0x6e601c00: f'({dest} & {lhs}) | (~{dest} & {rhs})',
                0x6f200400: f'(U){lhs} >> (32-{b})',
            }[op & 0xffe0ffff]
    return f'for(int i=0;i<4;i++) {dest} = {expr};'


def reg(i):
    return f'x[{i}]' if i != 31 else '0ULL'


def logical_mask(w):
    """Decode the replicated, rotated ARM64 logical immediate."""
    s = w >> 10 & 63
    length = ((w >> 22 & 1) << 6 | (63 ^ s)).bit_length() - 1
    if length < 1 or w & 31 == 31:
        raise ValueError('invalid logical immediate or stack destination')
    width = 1 << length
    ones = (s & (width - 1)) + 1
    if ones == width:
        raise ValueError('reserved logical immediate')
    rot = (w >> 16 & 63) % width
    run = (1 << ones) - 1
    lane = ((run >> rot) | (run << (width - rot))) & ((1 << width) - 1)
    return sum(lane << i for i in range(0, 64, width))


def scalar(w, d, a, b):
    dst, lhs, rhs = reg(d), reg(a), reg(b)
    op = w & 0xffe0fc00
    if w & 0xffe0fc1f == 0xeb00001f:
        return f'left = (I){lhs}; right = (I){rhs};'
    if w == 0xf1000463:
        return 'left = (I)--x[3]; right = 0;'
    if w & 0xff800000 in (0xd2800000, 0xf2800000):
        shift = (w >> 21 & 3) * 16
        value = (w >> 5 & 65535) << shift
        if w >> 24 == 0xf2:
            return f'{dst} = ({dst} & ~{65535 << shift}ULL) | {value}ULL;'
        expr = f'{value}ULL'
    elif w & 0xff800000 in (0x91000000, 0xd1000000):
        offset = (w >> 10 & 4095) << (12 if w & 0x400000 else 0)
        if w >> 24 == 0xd1:
            offset = -offset
        expr = f'{"sp" if a == 31 else lhs} + ({offset})'
    elif w & 0xffe00000 == 0x9b000000:
        acc = reg(w >> 10 & 31)
        sign = '-' if w & 0x8000 else '+'
        expr = f'{acc} {sign} {lhs} * {rhs}'
    elif w & 0xffff0fe0 == 0x9a9f07e0:
        expr = condition((w >> 12 & 15) ^ 1)
    elif w & 0xffe00c00 == 0x9a800000:
        expr = f'{condition(w >> 12 & 15)} ? {lhs} : {rhs}'
    elif w & 0xffc0fc00 == 0xd340fc00:
        expr = f'{lhs} >> {w >> 16 & 63}'
    elif w & 0xffc00000 == 0xd3400000 and w >> 16 & 63 == (w >> 10 & 63) + 1:
        expr = f'{lhs} << {64 - (w >> 16 & 63)}'
    elif w & 0xff800000 in (0x92000000, 0xb2000000, 0xd2000000):
        sign = {0x92: '&', 0xb2: '|', 0xd2: '^'}[w >> 24]
        expr = f'{lhs} {sign} {logical_mask(w)}ULL'
    elif op in (0x9ac00c00, 0x9ac02000, 0x9ac02800):
        expr = {0x9ac00c00: f'sdiv64({lhs}, {rhs})', 0x9ac02000: f'{lhs} << ({rhs} & 63)',
                0x9ac02800: f'(I){lhs} >> ({rhs} & 63)'}[op]
    else:
        sign = {0x8b000000: '+', 0xcb000000: '-', 0x8a000000: '&',
                0xaa000000: '|', 0xca000000: '^'}[op & ~0xfc00]
        expr = f'{lhs} {sign} ({rhs} << {w >> 10 & 63})'
    return f'{dst} = {expr};'


def memory(w, d, a):
    pair = w & 0xff800000 == 0xa9000000
    offset = 8 * (signed(w >> 15, 7) if pair else w >> 10 & 4095)
    lines = []
    for i, r in enumerate([d, w >> 10 & 31] if pair else [d]):
        addr = f'x[{a}] + {offset + i*8}'
        if w & 0x400000:
            lines.append(f'{reg(r)} = load64({addr});')
        else:
            lines.append(f'store64({addr}, {reg(r)});')
    return ' '.join(lines)


class Function:
    def __init__(self, words, start):
        self.words = words
        self.start = self.pc = start
        self.stack = 0
        self.labels = set()
        self.calls = set()
        self.data = []
        self.neon = False

    def jump(self, target):
        self.labels.add(target)
        return f'goto L{target};'

    def literal(self, pc, table):
        start = pc + (2 if table else 3)
        branch = self.words[start-1]
        end = start - 1 + (branch & 0x3ffffff)
        if branch >> 26 != 5 or end <= start or end >= len(self.words):
            raise ValueError('invalid literal branch')
        values = self.words[start:end]
        if table:
            if len(values) < 256 or any(desc and ((desc >> 8) < 1024 or
                    (desc >> 8) + (desc & 255) > values.nbytes) for desc in values[:256]):
                raise ValueError('invalid substitution table')
        elif self.words[pc+1] != 0xf9000809 or values[-1] >> 24:
            raise ValueError('invalid string literal')
        self.data.append(f'static const uint32_t data{pc}[] = {{' +
                         ','.join(map(str, values)) + '};')
        self.pc = end
        if table:
            return f'x[2] = (U)data{pc};'
        return f'store64(x[0] + 16, (U)data{pc});'

    def instruction(self, pc, w):
        d, a, b = w & 31, w >> 5 & 31, w >> 16 & 31
        if w in FRAME:
            return ''
        if w == 0xd65f03c0:
            return 'return (Pair){x[0], x[1]};'
        if w == 0xa9bf07e0:
            return 'saved = (Pair){x[0], x[1]};'
        if w == 0xa8c107e0:
            return 'x[0] = saved.lo; x[1] = saved.hi;'
        if w == 0xcb2963ff:
            mov = self.words[pc-1]
            if mov & 0xffe0001f != 0xd2800009:
                raise ValueError('unknown stack extent')
            self.stack = max(self.stack, mov >> 5 & 65535)
            return 'sp = (U)stack;'
        if w == 0x8b2963ff:
            return 'sp = 0;'
        if w in (0x10000069, 0x10000042):
            return self.literal(pc, w == 0x10000042)
        if w == 0x10000003:
            # arm-link emits ADR + MOVZ + MOVK + ADD/SUB for a closure.
            lo, hi, op = self.words[pc+1:pc+4]
            if (lo & 0xffe0001f, hi & 0xffe0001f) != (0xd2800009, 0xf2a00009) or op not in (0xcb090063, 0x8b090063):
                raise ValueError('invalid closure relocation')
            offset = (lo >> 5 & 65535) | ((hi >> 5 & 65535) << 16)
            if offset % 4:
                raise ValueError('unaligned closure')
            target = pc + (offset if op == 0x8b090063 else -offset) // 4
            self.calls.add(target)
            self.pc += 3
            return f'x[3] = (U)fn{target};'
        if w >> 26 == 5:
            return self.jump(pc + signed(w, 26))
        if w >> 24 == 0x54:
            return f'if ({condition(w & 15)}) ' + self.jump(pc + signed(w >> 5, 19))
        if w & 0x7e000000 == 0x34000000:
            test = '!=' if w & 0x1000000 else '=='
            cast = '' if w >> 31 else '(uint32_t)'
            return f'if ({cast}{reg(d)} {test} 0) ' + self.jump(pc + signed(w >> 5, 19))
        if w & 0xffc003ff in (0xf94002f0, 0xf9400290):
            if self.words[pc+1] != 0xd63f0200:
                raise ValueError('missing service call')
            self.pc += 1
            return service(w >> 10 & 4095)
        if w >> 26 == 37 or w == 0xd63f0200:
            if w == 0xd63f0200:
                if self.words[pc-2] != 0xf9402d30:
                    raise ValueError('unknown indirect call')
                callee = '((Translated)x[16])'
            else:
                target = pc + signed(w, 26)
                self.calls.add(target)
                callee = f'fn{target}'
            return (f'tmp = {callee}(x[0], x[1], x[2], x[3]); '
                    'x[0] = tmp.lo; x[1] = tmp.hi;')
        if w & 0xff800000 in (0xf9000000, 0xa9000000):
            if a == 31:
                raise ValueError('unexpected stack access')
            return memory(w, d, a)
        if w >> 24 in (0x1e, 0x4e, 0x4f, 0x5e, 0x6e, 0x6f, 0x9e):
            self.neon = True
            return vector(w, d, a, b)
        return scalar(w, d, a, b)

    def emit(self):
        lines = {}
        while self.pc < len(self.words):
            pc = self.pc
            word = self.words[pc]
            self.pc += 1
            try:
                lines[pc] = self.instruction(pc, word)
            except (KeyError, IndexError, ValueError) as err:
                raise ValueError(f'unsupported word 0x{word:08x} at __lispect+0x{4*pc:x}: {err}') from err
            if word == 0xd65f03c0:
                break
        else:
            raise ValueError('missing return')
        if not self.labels <= lines.keys():
            raise ValueError('branch outside function or into literal')
        head = [f'static Pair fn{self.start}(U out, U argv, U captures, U services) {{',
                'U x[31] = {out, argv, captures, services}, sp = 0;',
                'Pair tmp, saved; I left, right;']
        if self.stack:
            head.append(f'V stack[{(self.stack+23)//24}];')
        if self.neon:
            head.append('Vec v[32];')
        for pc, code in lines.items():
            if pc in self.labels:
                head.append(f'L{pc}: ;')
            if code:
                head.append(code)
        return '\n'.join(self.data + head + ['}'])


def translate(words, out):
    if not words or words[0] >> 26 != 5:
        raise ValueError('invalid Lispect entry branch')
    entry = words[0] & 0x3ffffff
    pc, functions, required = 1, {}, {entry}
    while pc < len(words) and words[pc]:
        if words[pc] not in (0xa9bc7bfd, 0xa9bf53f3, 0xa9bf5bf5):
            raise ValueError(f'invalid function prologue at __lispect+0x{4*pc:x}')
        fn = Function(words, pc)
        functions[pc] = fn.emit()
        required.update(fn.calls)
        pc = fn.pc
    if not required <= functions.keys() or any(words[pc:]):
        raise ValueError('invalid function target or trailing program data')
    print('#include "rosetta.h"', file=out)
    for start in functions:
        print(f'static Pair fn{start}(U,U,U,U);', file=out)
    for body in functions.values():
        print(body, file=out)
    print('static V entry(V self, V *argv) { V result = {0};',
          f'fn{entry}((U)&result, (U)argv, 0, 0); return result; }}', file=out)


def linux_compiler():
    cc = os.environ.get('LISPECT_LINUX_CC')
    if cc:
        return [cc]
    if platform.system() == 'Linux' and platform.machine() == 'x86_64':
        cc = shutil.which('musl-gcc') or shutil.which('cc')
        if cc:
            return [cc]
    zig = shutil.which('zig')
    if zig:
        return [zig, 'cc', '-target', 'x86_64-linux-musl']
    cc = shutil.which('x86_64-linux-musl-gcc') or shutil.which('x86_64-linux-gnu-gcc')
    if cc:
        return [cc]
    raise ValueError('install Zig (brew install zig on macOS) or set LISPECT_LINUX_CC')


def build_linux(source, binary):
    cc = linux_compiler()
    flags = ['-std=c11', '-O2', '-static']
    subprocess.run([*cc, *flags, '-I', ROOT / 'compiler', source, '-o', binary, '-lm'],
                   check=True)
    with binary.open('rb') as f:
        header = f.read(20)
    if header[:6] != b'\x7fELF\x02\x01' or header[18:20] != b'\x3e\x00':
        raise ValueError('Linux compiler did not produce an x86-64 ELF executable')


def build_windows(source, binary):
    zig = shutil.which('zig')
    if not zig:
        raise ValueError('install Zig to build Windows x86-64 executables')
    subprocess.run([zig, 'cc', '-target', 'x86_64-windows-gnu', '-municode', '-std=c11',
                    '-O2', '-s', '-I', ROOT / 'compiler', source, '-o', binary], check=True)
    with binary.open('rb') as f:
        header = f.read(64)
        if len(header) != 64 or header[:2] != b'MZ':
            raise ValueError('missing Windows executable header')
        f.seek(struct.unpack_from('<I', header, 60)[0])
        if f.read(6) != b'PE\0\0\x64\x86':
            raise ValueError('expected an x86-64 PE executable')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('image', type=Path)
    parser.add_argument('-o', required=True, type=Path)
    parser.add_argument('--target', choices=['macos', 'linux', 'windows'],
                        default={'linux': 'linux', 'win32': 'windows'}.get(sys.platform, 'macos'))
    parser.add_argument('--emit-c', action='store_true')
    args = parser.parse_args()
    if sys.byteorder != 'little':
        parser.error('translation requires a little-endian host')
    if args.image.resolve() == args.o.resolve():
        parser.error('input and output must differ')
    words = program(args.image.read_bytes())
    with tempfile.TemporaryDirectory(dir=args.o.parent) as tmp:
        source = Path(tmp) / 'translated.c'
        with source.open('w') as out:
            translate(words, out)
        if args.emit_c:
            source.replace(args.o)
            return
        binary = Path(tmp) / 'app'
        if args.target == 'macos':
            subprocess.run(['clang', '-arch', 'x86_64', '-std=c11', '-O2',
                            '-I', ROOT / 'compiler', source, '-o', binary, '-lm'], check=True)
        elif args.target == 'windows':
            binary = binary.with_suffix('.exe')
            build_windows(source, binary)
        else:
            build_linux(source, binary)
        binary.replace(args.o)


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, struct.error, subprocess.CalledProcessError) as e:
        sys.exit(f'lispect rosetta: {e}')
