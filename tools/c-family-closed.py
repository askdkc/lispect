"""Compile two C-family translation units directly for Apple Arm64.

No independent object files, linker arguments or cached effect summaries
are accepted. Build the executable in a private directory. Clang compiles
the entry point and optional reference executables. Lispect emits the
provider and client and their Mach-O relocations with no tools on PATH.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import runpy
import subprocess
import sys
import tempfile

from closed_link import check_link, destinations, digest, output, run, source_check

HERE = Path(__file__).resolve().parent
CXX = {'.cpp', '.C', '.cc', '.cxx', '.c++'}
EMPTY_PATH = {'PATH': '/nonexistent'}


def options():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('sources', type=Path, metavar='SOURCE', nargs='*')
    ap.add_argument('--language', choices=['c', 'c++'])
    ap.add_argument('--provider', type=Path)
    ap.add_argument('--consumer', type=Path)
    ap.add_argument('--main', type=Path)
    ap.add_argument('--unit', type=Path, help='existing native Lispect unit compiler')
    ap.add_argument('--hosted-libcalls', action='store_true',
                    help='assume Darwin hosted byte functions and readable aligned string granules')
    ap.add_argument('--crc-instructions', action='store_true', help='allow Arm CRC instructions')
    ap.add_argument('--opt-in', action='append', default=[], metavar='RULE')
    ap.add_argument('--disable-rule', action='append', default=[], metavar='RULE')
    ap.add_argument('--no-rtti', action='store_true',
                    help='use the closed virtual-call C++ subset with RTTI disabled')
    ap.add_argument('--arm64', action='store_true', help='require direct code generation')
    ap.add_argument('--baseline', action='store_true', help='ordinary Clang build only')
    ap.add_argument('--reference', type=Path, help='also build ordinary Clang -O3')
    ap.add_argument('--lto-reference', type=Path, help='also build Clang -O3 with full LTO')
    ap.add_argument('--json', action='store_true')
    ap.add_argument('-o', type=Path, required=True)
    a = ap.parse_args()
    explicit = [a.provider, a.consumer, a.main]
    sources = a.sources or explicit
    if (a.sources and any(explicit)) or len(sources) != 3 or not all(sources):
        ap.error('expected provider, consumer and entry source in that order, or three named sources')
    if platform.system() != 'Darwin' or platform.machine() != 'arm64':
        ap.error('the closed-link ABI requires Apple silicon macOS')
    if a.baseline and (a.reference or a.lto_reference or a.arm64):
        ap.error('choose either baseline only or a direct build with optional controls')
    a.sources = [s.resolve(strict=True) for s in sources]
    if len(set(a.sources)) != 3 or any(not s.is_file() for s in a.sources):
        ap.error('expected three distinct regular source files')
    a.language = a.language or ('c++' if a.sources[0].suffix in CXX else 'c')
    allowed = CXX | {'.c'} if a.language == 'c++' else {'.c'}
    if any(p.suffix not in allowed for p in a.sources):
        ap.error('unexpected file extension for ' + a.language)
    if a.no_rtti and (a.language != 'c++' or a.hosted_libcalls or a.crc_instructions):
        ap.error('--no-rtti is for the C++ virtual-call subset only')
    if (a.no_rtti or a.baseline) and (a.opt_in or a.disable_rule):
        ap.error('closed rules require the native source frontend')
    a.products = [p for p in (a.o, a.reference, a.lto_reference) if p]
    destinations(a.products, a.sources + ([a.unit] if a.unit else []))
    if any(p.parent.stat().st_dev != a.o.parent.stat().st_dev for p in a.products):
        ap.error('outputs must be on one volume')
    return a


def direct(a, stage, flags, objects):
    unit = a.unit or runpy.run_path(str(HERE / 'apple-compile.py'))['native_compiler'](stage)
    unit = unit.resolve(strict=True)
    destinations(a.products, [unit])
    if a.no_rtti:
        import closed_vtable
        provider, consumer, sites = closed_vtable.analyze(a.sources, flags)
        for obj, text in zip(objects, (provider, consumer)):
            data = text.encode()
            subprocess.run([unit, '--check-ir'], input=data, check=True, env=EMPTY_PATH)
            subprocess.run([unit, '--unit', '-', obj], input=data, check=True, env=EMPTY_PATH)
    else:
        command = [unit, '--closed-c', stage, 'cpp' if a.language == 'c++' else 'c', *a.sources[:2]]
        for option, rules in (('--opt-in', a.opt_in), ('--disable-rule', a.disable_rule)):
            for rule in sorted(set(rules)):
                command.extend([option, rule])
        if a.hosted_libcalls:
            command.append('--hosted-libcalls')
        if a.crc_instructions:
            macros = output('clang', '-arch', 'arm64', '-dM', '-E', '-x', 'c', os.devnull)
            if '#define __ARM_FEATURE_CRC32 1' not in macros.splitlines():
                raise ValueError('target does not guarantee Arm CRC32')
            command.append('--crc-instructions')
        log = subprocess.check_output(command, text=True, env=EMPTY_PATH)
        sites = [row.split() for row in log.splitlines()]
    for obj in objects:
        header = obj.read_bytes()[:16]
        if header[:8] != bytes.fromhex('cffaedfe0c000001') or header[12:] != b'\1\0\0\0':
            raise ValueError('not an ARM64 Mach-O object')
    records = []
    for fields in sites:
        if (len(fields) not in (2, 3) or not fields[0].startswith('@') or
                (len(fields) == 3 and not fields[2].startswith('@'))):
            raise ValueError('bad closed-link report')
        item = dict(symbol=fields[0][1:], rule=fields[1])
        if len(fields) == 3:
            item['provider'] = fields[2][1:]
        records.append(item)
    return digest(unit), records


def link(a, stage, cc, flags, entry):
    objects = [stage / 'provider.o', stage / 'consumer.o']
    unit, sites = direct(a, stage, flags, objects)
    dependencies = {s['provider'] for s in sites if 'provider' in s}
    if dependencies:
        check_link(objects[0], [objects[1], entry], dependencies, set())
    frozen = {o: digest(o) for o in [*objects, entry]}
    exe = stage / 'direct'
    run(cc, entry, *objects, '-o', exe)
    source_check(frozen)
    if '__interpose' in output('otool', '-l', exe):
        raise ValueError('interposition is incompatible with a closed link')
    if a.hosted_libcalls or dependencies:
        listing = output('nm', '-m', exe).splitlines()
        for name in dependencies:
            label = '(__TEXT,__text) external _' + name
            if sum(s.endswith(label) for s in listing) != 1:
                raise ValueError('lost provider at final link: ' + name)
        if a.hosted_libcalls:
            for name in ('strlen', 'memchr', 'memcmp'):
                for line in listing:
                    if (re.search(r' _' + name + r'(?:$| )', line)
                            and not line.endswith('(undefined) external _' + name + ' (from libSystem)')):
                        raise ValueError('unexpected hosted binding: ' + name)
    return exe, dict(sites=sites, direct_unit_sha256=unit,
                     objects={o.name: h for o, h in frozen.items()})


def main():
    a = options()
    inputs = {p: digest(p) for p in a.sources}
    cpp = a.language == 'c++'
    cc = 'clang++' if cpp else 'clang'
    flags = ['-O3', '-arch', 'arm64', '-x', a.language, '-std=' + ('gnu++17' if cpp else 'gnu17')]
    if a.no_rtti:
        flags.append('-fno-rtti')
    with tempfile.TemporaryDirectory(prefix='.lispect-c-', dir=a.o.parent.resolve()) as tmp:
        stage = Path(tmp)
        entry = stage / 'entry.o'
        run(cc, *flags, '-c', a.sources[2], '-o', entry)
        report = dict(language=a.language, source_sha256=list(inputs.values()), flags=flags,
                      opt_in=sorted(set(a.opt_in)), disabled=sorted(set(a.disable_rule)))
        products = []
        if not a.baseline:
            exe, proof = link(a, stage, cc, flags, entry)
            report.update(proof)
        if a.baseline or a.reference:
            control = stage / 'reference'
            run(cc, entry, *flags, *a.sources[:2], '-o', control)
            if a.baseline:
                exe = control
            else:
                products.append((control, a.reference))
                report['reference_sha256'] = digest(control)
        if a.lto_reference:
            lto = stage / 'lto'
            run(cc, *flags, '-flto', *a.sources, '-o', lto)
            products.append((lto, a.lto_reference))
            report['lto_reference_sha256'] = digest(lto)
        source_check(inputs)
        report['executable_sha256'] = digest(exe)
        for src, dest in [*products, (exe, a.o)]:
            src.replace(dest)
        if a.json:
            print(json.dumps(report, sort_keys=True))


if __name__ == '__main__':
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as err:
        sys.exit('lispect: closed C-family compilation failed: ' + str(err))
