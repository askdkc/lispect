"""Compare Lispect's Darwin record sizes, alignments and field offsets with LLVM."""
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
BIN = Path(os.environ.get("LISPECT_EMACS_BIN", ROOT / "target/arm64"))


def gep(ty, indices):
    return f"i64 ptrtoint (ptr getelementptr ({ty}, ptr null, {indices}) to i64)"


def check(source, ir, program=None):
    definitions = re.findall(r'^(%[^ ]+) = type (.+)$', ir, re.M)
    if not definitions:
        return 0, 0
    report = subprocess.check_output([BIN / "lispect-unit", source if program is None else "-", "--layouts"],
                                     text=True, input=program)
    rows = {}
    for line in report.splitlines():
        name, *values = line.split()
        assert name not in rows, (source, name)
        rows[name] = list(map(int, values))
    assert set(rows) == {n for n, body in definitions if body != "opaque"}, source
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


UNIT = runpy.run_path(str(ROOT / "tools/native-unit.py"))
NAME = re.compile(r"%[-.a-zA-Z0-9_$]+")
LAYOUT = 'target datalayout = "e-m:o-p270:32:32-p271:32:32-p272:64:64-i64:64-i128:128-n32:64-S128-Fn32"'


class LayoutAudit:
    """Intern complete by-value layouts, including every nested record."""
    def __init__(self):
        self.bodies = {}
        self.origins = {}
        self.records = self.fields = self.individual = 0

    def add(self, source, ir):
        definitions = re.findall(r'^(%[^ ]+) = type (.+)$', ir, re.M)
        if not definitions:
            return
        local = dict(definitions)
        assert len(local) == len(definitions), source
        # Only batch canonical input. Edited and legacy projects still
        # use the original per-file compiler path, including --layouts.
        if not self.matches(source, definitions, ir):
            records, fields = check(source, ir)
            self.records += records
            self.fields += fields
            self.individual += 1
            return
        names, active = {}, set()

        def intern(name):
            if name not in names:
                assert name in local and name not in active, (source, name)
                active.add(name)
                body = NAME.sub(lambda m: intern(m[0]), local[name])
                active.remove(name)
                alias = self.bodies.setdefault(body, f"%lp.layout.{len(self.bodies)}")
                self.origins.setdefault(alias, []).append((source, name))
                names[name] = alias
            return names[name]

        for name, body in definitions:
            intern(name)
            if body != "opaque":
                self.records += 1
                self.fields += len(body.split(", "))

    @staticmethod
    def matches(source, definitions, ir):
        if ("\n" + LAYOUT + "\n") not in ir:
            return False
        if any(not NAME.fullmatch(n) or '%"' in body for n, body in definitions):
            return False
        # Compare on-disk Lispect declarations to the independent parser
        # before sharing a result. No function bodies enter the layout pass.
        expected = UNIT["module_forms"](LAYOUT + "\n" + "".join(
            f"{n} = type {body}\n" for n, body in definitions))
        with source.open("rb") as stream:
            if stream.readline() != b"(native-module 1)\n":
                return False
            for line in stream:
                if line.startswith((b"(native ", b"(global ", b"(extern ")):
                    break
                if line.startswith((b"(data-layout ", b"(record ")):
                    form = next(expected, None)
                    if form is None or line != (form + "\n").encode():
                        return False
        return next(expected, None) is None

    def finish(self):
        if self.bodies:
            ir = LAYOUT + "\n" + "".join(f"{name} = type {body}\n" for body, name in self.bodies.items())
            program = "(native-module 1)\n" + "\n".join(UNIT["module_forms"](ir)) + "\n"
            try:
                check("shared layouts", ir, program)
            except AssertionError as exc:
                match = re.search(r"%lp\.layout\.\d+", str(exc))
                if match and match[0] in self.origins:
                    raise AssertionError((self.origins[match[0]], str(exc))) from exc
                raise
        assert self.records and self.fields
        print(f"LLVM matched {self.records} record layouts and {self.fields} field offsets "
              f"({len(self.bodies)} shared types, {self.individual} individual modules)")


def audit(kit, build):
    layouts = LayoutAudit()
    for group in ("core", "gnu", "helpers"):
        for name in (kit / group / "objects.txt").read_text().splitlines():
            path = Path(name)
            layouts.add(kit / group / path.with_suffix(".lisp"),
                        (build / group / path.with_suffix(".native.ll")).read_text())
    layouts.finish()


if __name__ == '__main__':
    audit(Path(sys.argv[1]), Path(sys.argv[2]))
