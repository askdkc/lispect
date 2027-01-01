#!/usr/bin/env python3
"""Time the linked Apple ARM64 executables built through lispect compile.

The three builds share the sources, inputs, validation driver and checks.
A run excludes process startup and linking. For very short operations
insert the same batched timing path into all three copies of main. The
provider and client stay byte-identical to the original test cases.
"""
import argparse
from hashlib import sha256
import itertools
import json
import os
from pathlib import Path
import platform
import re
import runpy
from statistics import median, quantiles
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
DATA = Path(__file__).with_suffix('')
CASES = json.loads((DATA / 'cases.json').read_text())
ROUND_STATS = runpy.run_path(str(Path(__file__).with_name('optimizer_stats.py')))['paired']
KEYS = ('clang', 'lto', 'lispect')
ORDERS = tuple(itertools.permutations(KEYS))
# Vary both operands. Factorials include nonzero short products as well
# as values beyond the wrapping threshold. Keep a sum of EVERY result.
BATCH = '''
 if (argc == 4) {
   uint64_t iters = strtoull(argv[1],0,10);
   uint64_t x = strtoull(argv[2],0,10), check_sum = 0;
   uint64_t start = now();
   for (uint64_t j = 0; j < iters; ++j) {
     x = x * UINT64_C(6364136223846793005) + 1;
     uint64_t n = 128 + ((x >> 27) & 255);
     check_sum += @expression@;
   }
   uint64_t elapsed = now() - start;
   printf("%llu %llu\\n",(unsigned long long)check_sum,(unsigned long long)elapsed);
   return 0;
 }
'''


def sha(path):
    return sha256(path.read_bytes()).hexdigest()


def output(*cmd, timeout=90):
    return subprocess.check_output(cmd, text=True, timeout=timeout).strip()


def prepare(name, folder):
    case = CASES[name]
    folder.mkdir()
    parts = re.split(rb'^// FILE ([A-Za-z0-9_.-]+)\n', (DATA / (name + '.case')).read_bytes(),
                     flags=re.MULTILINE)
    if parts[0] or len(parts) < 7:
        raise ValueError('invalid fixture')
    files = []
    for k in range(1, len(parts), 2):
        path = folder / parts[k].decode()
        data = parts[k+1]
        if k == 5 and 'batch' in case:
            pos = data.index(b'{', data.index(b'int main(')) + 1
            data = data[:pos] + BATCH.replace('@expression@', case['batch']).encode() + data[pos:]
        path.write_bytes(data)
        files.append(path)
    return files


def assembly(path, name):
    """Count actual linked instructions in one symbol. LTO can inline it."""
    listing = output('otool', '-tvV', path)
    code = []
    active = False
    for row in listing.splitlines():
        if row.endswith(':'):
            if active:
                break
            active = row == '_' + name + ':'
        elif active and re.match(r'^[0-9a-f]{16}\s', row):
            code.append(row.split()[1])
    if not code:
        return None
    return dict(instructions=len(code), loads=sum(op.startswith('ld') for op in code),
                stores=sum(op.startswith('st') for op in code),
                calls=sum(op in ('bl', 'blr') for op in code),
                indirect=code.count('blr'), returns=code.count('ret'),
                opcodes_sha256=sha256(' '.join(code).encode()).hexdigest())


def paired(a, b):
    if min(a + b) < 10000:
        return dict(speedup=None, reason='under 10 microseconds')
    ratios = [x/y for x, y in zip(a, b)]
    detail = ROUND_STATS(a, b)
    return dict(speedup=median(ratios), q1=quantiles(ratios, method='inclusive')[0],
                wins=sum(r > 1 for r in ratios), elapsed_ratio=detail['ratio'],
                elapsed_ci95=detail['ci95'], median_speedup=1/detail['ratio'])


def compare(programs, args, rounds, offset):
    samples = {key: [] for key in KEYS}
    checks = set()
    for i in range(-2, rounds):
        for key in ORDERS[(i + offset) % len(ORDERS)]:
            answer, ns = output(programs[key], *args, timeout=15).split()
            checks.add(answer)
            if i >= 0:
                samples[key].append(int(ns))
    if len(checks) != 1:
        raise ValueError('timed checksums disagree')
    return dict(arguments=args, checksum=checks.pop(), samples_ns=samples,
                median_ns={k: median(v) for k, v in samples.items()},
                paired={k: paired(samples[k], samples['lispect']) for k in KEYS[:2]})


def one(name, lang, args, tmp):
    case = CASES[name]
    folder = tmp / (name + '-' + lang)
    files = prepare(name, folder)
    programs = {key: folder / key for key in KEYS}
    before = {p.name: sha(p) for p in files}
    info = json.loads(output(args.cli, 'compile', *files[:3], '--arm64', '--unit', args.unit,
                             '--language', lang, '--json', '--reference', programs['clang'],
                             '--lto-reference', programs['lto'], *case['options'], '-o', programs['lispect']))
    applied = sorted(x['rule'] for x in info['sites'])
    expected = sorted([case['proof'], *case.get('additional', [])])
    if (applied != expected or info['source_sha256'] != list(before.values())[:3] or
            info['direct_unit_sha256'] != sha(args.unit)):
        raise ValueError(f'{name}: expected {expected}, got {applied}')
    messages = [output(p, timeout=20) for p in programs.values()]
    if len(set(messages)) != 1 or not messages[0]:
        raise ValueError(f'{name}: validation differs')
    target = programs['lispect']
    extra = []
    if name in ('affine', 'square-root'):
        extra.append(output(target, '0', 'check'))
    if name in ('quotients', 'power'):
        for n in (2**63 - 1, 2**63, 2**64-1):
            for x in (1, 2, 47, 2**63, 2**64-1):
                output(target, str(n), str(x), timeout=2)
        extra.append('15 large word pairs against independent arithmetic')
    if name == 'terminator':
        # Exclude the tail-branch-only libSystem variant.
        asm = output('otool', '-tvV', target)
        if 'uminv.16b' not in asm or 'shrn.' not in asm:
            raise ValueError('missing vector scan')
    if name == 'crc' and 'crc32b' not in output('otool', '-tvV', target):
        raise ValueError('missing Arm CRC')
    if 'batch' in case:
        original = [output(p, '1000000').split()[0] for p in programs.values()]
        if len(set(original)) != 1:
            raise ValueError('original large-input checksums disagree')
        extra.append('single input 1000000: ' + original[0])
    if case.get('edges'):
        extra.append(output(target, 'edge', timeout=10))
    run_args = [str(case['argument']), *case.get('arguments', [])]
    if 'batch' in case:
        run_args += ['1000003', 'batch']
    timings = compare(programs, run_args, args.rounds, case['id'])
    if case.get('distributions'):
        timings['input_bytes'] = os.sysconf('SC_PAGE_SIZE') * case['pages']
        timings['distributions'] = {
            label: compare(programs, list(map(str, argv)), args.rounds, case['id'] + i + 1)
            for i, (label, argv) in enumerate(case['distributions'].items())
        }
    sites = {s['symbol']: {k: assembly(p, s['symbol']) for k, p in programs.items()}
             for s in info['sites']}
    keys = ('reference_sha256', 'lto_reference_sha256', 'executable_sha256')
    if (before != {p.name: sha(p) for p in files} or
            [sha(programs[k]) for k in KEYS] != [info[k] for k in keys]):
        raise ValueError('input or executable changed')
    return dict(id=case['id'], evidence=case['evidence'], name=name, language=lang, check=messages[0],
                extra=extra, build=info, linked=sites, sources=before, **timings)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cli', type=Path, default=ROOT / 'target/arm64/lispect')
    parser.add_argument('--unit', type=Path, default=ROOT / 'target/arm64/lispect-unit')
    parser.add_argument('--rounds', type=int, default=24)
    parser.add_argument('--case', action='append', choices=CASES)
    parser.add_argument('--language', action='append', choices=['c', 'c++'])
    args = parser.parse_args()
    if args.rounds < 6 or args.rounds % 6:
        parser.error('choose a positive multiple of six rounds')
    args.cli, args.unit = args.cli.resolve(strict=True), args.unit.resolve(strict=True)
    report = dict(cli=sha(args.cli), unit=sha(args.unit), bench=sha(Path(__file__)), rounds=args.rounds,
                  host=platform.mac_ver()[0], arch=platform.machine(),
                  clang=output('clang', '--version').splitlines()[0],
                  tools={n: sha(ROOT/'tools'/n) for n in
                         ('lispect', 'c-family-closed.py', 'closed_link.py', 'closed_vtable.py')},
                  cases={p.name: sha(p) for p in sorted(DATA.iterdir()) if p.is_file()})
    with tempfile.TemporaryDirectory(prefix='lispect-c-cases-') as tmp:
        report['results'] = [one(name, lang, args, Path(tmp)) for name in (args.case or CASES)
                             for lang in (args.language or ['c', 'c++'])
                             if lang == 'c++' or not CASES[name].get('cpp_only')]
    if not report['results'] or sha(args.cli) != report['cli'] or sha(args.unit) != report['unit']:
        raise ValueError('empty selection or compiler changed')
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
