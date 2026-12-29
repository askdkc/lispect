"""Compare Lispect's Darwin record sizes, alignments and field offsets with LLVM."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent


def gep(ty, indices):
    return f"i64 ptrtoint (ptr getelementptr ({ty}, ptr null, {indices}) to i64)"


def check(source, ir):
    definitions = re.findall(r'^(%[^ ]+) = type (.+)$', ir, re.M)
    if not definitions:
        return 0, 0
    report = subprocess.check_output([ROOT / 'target/arm64/lispect-unit', source, '--layouts'],
                                     text=True)
    rows = {}
    for line in report.splitlines():
        name, *values = line.split()
        rows[name] = list(map(int, values))
    probes, expected = [], []
    for name, body in definitions:
        if body == 'opaque':
            assert name not in rows, (source, name)
            continue
        assert name in rows, (source, name, body)
        fields = len(body.split(', '))
        assert len(rows[name]) == fields + 2, (source, name)
        expected.extend(rows[name])
        # The second field of { i8, T } starts at T's ABI alignment.
        probes.extend([gep(name, 'i64 1'), gep('{ i8, ' + name + ' }', 'i64 0, i32 1')])
        probes.extend(gep(name, f'i64 0, i32 {i}') for i in range(fields))
    if not probes:
        return 0, 0
    lines = [f'{name} = type {body}' for name, body in definitions]
    lines.append(f'@offsets = constant [{len(probes)} x i64] [' + ', '.join(probes) + ']')
    asm = subprocess.check_output(['clang', '-arch', 'arm64', '-Wno-override-module',
                                   '-x', 'ir', '-S', '-', '-o', '-'],
                                  text=True, input='\n'.join(lines) + '\n')
    actual = [int(x) for x in re.findall(r'^\s*\.quad\s+(?:0\+)?(\d+)\s*(?:;[^\n]*)?$', asm, re.M)]
    assert len(actual) == len(expected), (source, len(actual), len(expected))
    if actual != expected:
        index = next(i for i, x in enumerate(actual) if x != expected[i])
        raise AssertionError((source, probes[index], expected[index], actual[index]))
    return len(rows), len(expected) - 2 * len(rows)


def audit(kit, build):
    def inspect(source):
        ir = build / source.parent.name / source.with_suffix('.native.ll').name
        return check(source, ir.read_text())

    sources = [kit / group / Path(name).with_suffix('.lisp')
               for group in ('core', 'gnu', 'helpers')
               for name in (kit / group / 'objects.txt').read_text().splitlines()]
    with ThreadPoolExecutor(max_workers=6) as pool:
        records, fields = zip(*pool.map(inspect, sources))
    assert sum(records) and sum(fields)
    print(f"LLVM matched {sum(records)} record layouts and {sum(fields)} field offsets")


if __name__ == '__main__':
    audit(Path(sys.argv[1]), Path(sys.argv[2]))
