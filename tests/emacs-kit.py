"""Audit a rebuilt Darwin Emacs against a source kit, with no upstream checkout."""
from collections import Counter
from pathlib import Path
import hashlib
import json
import os
import re
import runpy
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent


def run(*args, **kw):
    return subprocess.check_output(args, **kw)


def audit_libraries(build, contents, sources):
    selected = set()
    for row in (build / "selected.sexp").read_text().splitlines():
        symbol, source = row[1:].split(' "', 1)
        selected.add((source.split('" ', 1)[0], symbol))
    units = {}
    edits = {}
    for row in (build / 'libraries.tsv').read_text().splitlines():
        name, symbol, unit, slot, start, size, signature = row.split('\t')
        assert name in sources
        assert (name, symbol) not in selected
        assert units.setdefault(unit, name) == name
        macro = signature.endswith(" macro)")
        edits.setdefault(name, []).append((int(start), int(size), symbol, unit, slot, macro))
    assert len(edits) >= 900
    native, = (contents / 'Frameworks/native-lisp').glob('*/lispect')
    assert {f.name for f in native.glob('*.eln')} == {f'lib-{n}.eln' for n in units}
    templates = bytearray()
    next_unit = 0
    for name in sorted(sources):
        data = bytearray((build / 'lisp' / (name + 'c')).read_bytes())
        optimized = set(re.findall(
            rb"\[function-put ([^ ]+) [^]\n]*put byte-optimizer byte-compile-inline-expand(?= |\])",
            data))
        end = 0
        rows = edits.get(name, [])
        for index, (start, size, symbol, unit, slot, macro) in enumerate(rows):
            chunk, position = divmod(index, 100)
            assert (int(unit), int(slot)) == (next_unit + chunk, position)
            assert start >= end
            end = start + size
            prefix = "'(macro . #[" if macro else "#["
            loader = "lispect--macro" if macro else "lispect--fn"
            assert data[start:end].startswith(f"\n(defalias '{symbol} {prefix}".encode())
            stub = f"\n(defalias '{symbol} ({loader} {unit} {slot}))".encode()
            if len(stub) > size:
                stub = f"\n(defalias'{symbol}({loader} {unit} {slot}))".encode()
            assert len(stub) <= size
            if not macro and symbol.encode() in optimized:
                owner = json.dumps(name + 'c', ensure_ascii=False)
                templates.extend(f"{owner} ({unit} {slot} ".encode() +
                                 data[start:end].strip()[1:] + b"\n")
            data[start:end] = stub.ljust(size)
        next_unit += (len(rows) + 99) // 100
        assert data == (contents / 'Resources/lisp' / (name + 'c')).read_bytes(), name
    assert next_unit == len(units)
    assert templates and templates == (native / 'inline.dat').read_bytes()


def audit_loop_guards(ir):
    """Find actual guarded loop cursors, independent of LLVM register numbering."""
    count = 0
    for body in ir.split(b'\ndefine ')[1:]:
        if b'call void @__lispect_span(' not in body:
            continue
        cursors = set(re.findall(rb'call void @__lispect_span\(ptr [^,]+, ptr (%[\w.-]+),', body))
        steps = dict(re.findall(rb'^  (%[\w.-]+) = getelementptr [^\n]+?, ptr (%[\w.-]+),',
                                body, re.M))
        for phi, args in re.findall(rb'^  (%[\w.-]+) = phi ptr (.*)', body, re.M):
            if phi in cursors and any(steps.get(v) == phi for v in re.findall(rb'\[ (%[\w.-]+),', args)):
                count += 1
    return count


def audit_closure_edge(kit, build):
    """Verify both the patched evaluator and rejection before emission."""
    unit = ROOT / "target/arm64/lispect-unit"
    edge = ROOT / "emacs/closure-dispatch.lisp"
    source = kit / "core/eval.lisp"
    generated = run(unit, source, edge)
    assert generated == (build / "core/eval.native.ll").read_bytes()
    assert b"call { ptr, i64 } @lp_try_closure(" in generated
    original = source.read_text()
    with tempfile.TemporaryDirectory() as tmp:
        bad = Path(tmp) / "eval.lisp"
        for before, after in [
                ("(jump (14 34 22))", "(jump (14 22 34))"),
                ('(bind 33 (offset "inbounds nuw " "i8" ptr 18 (i64 "24")))',
                 '(bind 33 (offset "inbounds nuw " "i8" ptr 18 (i64 "16")))'),
                ('("@funcall_lambda"', '("@other_lambda"')]:
            assert before in original
            bad.write_text(original.replace(before, after))
            result = subprocess.run([unit, bad, edge], capture_output=True)
            assert result.returncode and not result.stdout and b"closure" in result.stderr


def audit(kit, work, reference=None):
    build = work / 'build'
    contents = work / 'Lispect.app/Contents'
    exe = contents / 'MacOS/Emacs'
    # Refuse both conventional binary extensions and renamed Mach-O files.
    for f in kit.rglob('*'):
        assert not f.is_symlink(), f
        if not f.is_file():
            continue
        assert f.suffix not in {'.c', '.m', '.o', '.a', '.ll', '.elc', '.eln', '.pdmp', '.dylib'}, f
        with f.open('rb') as inp:
            assert inp.read(4) not in (b'\xcf\xfa\xed\xfe', b'\xca\xfe\xba\xbe', b'!<ar', b';ELC'), f
    runpy.run_path(str(ROOT / "tests/emacs-layout.py"))["audit"](kit, build)
    verify_guards = runpy.run_path(str(ROOT / "tools/emacs-unit.py"))["without_spans"]
    inputs = {}
    guards = {}
    snapshots = grown_accesses = 0
    tag_checks = joins = selected = guarded_joins = loop_guards = 0
    for group in ('core', 'gnu', 'helpers'):
        names = (kit / group / 'objects.txt').read_text().splitlines()
        assert names and len(set(names)) == len(names)
        assert names == (build / group / 'objects.txt').read_text().splitlines()
        guards[group] = 0
        for name in names:
            assert (kit / group / Path(name).with_suffix('.lisp')).is_file()
            assert (build / group / name).stat().st_size
            ir = (build / group / Path(name).with_suffix('.native.ll')).read_bytes()
            verify_guards(ir.decode())
            counts = len(re.findall(rb'^  %lp\.capacity\.\d+ = load i64, ptr ', ir, re.M))
            assert counts == len(re.findall(rb'^  %.*? = .*?call .*?ptr @xpalloc\(', ir, re.M)), name
            snapshots += counts
            grown_accesses += len(re.findall(rb'call void @__lispect_span\(.*?i64 %lp\.capacity\.', ir))
            calls = ir.count(b'call void @__lispect_span(')
            tags = ir.count(b'call void @__lispect_tag(')
            tag_checks += tags
            assert ir.count(b'define private void @__lispect_span(') == int(calls + tags > 0)
            guards[group] += calls
            loop_guards += audit_loop_guards(ir)
            joins += len(re.findall(rb'^  %lp\.base\.\d+ = phi ptr ', ir, re.M))
            selected += len(re.findall(rb'^  %lp\.base\.\d+ = select i1 ', ir, re.M))
            guarded_joins += ir.count(b'call void @__lispect_span(ptr %lp.base.')
        inputs[group] = set(names)
    sort_ir = (build / 'core/lispect-sort.ll').read_text()
    verify_guards(sort_ir)
    assert "call void @__lispect_span(ptr %local, ptr %local, i64 2048, i64 1, i64 %bytes)" in sort_ir
    dispatch = (build / 'core/lispect-primitives.ll').read_text()
    if "lp_dp_walk" in (kit / "primitives.lisp").read_text():
        names = {"_Fsafe_length", "_Fproper_list_p", "_Fmemq", "_Fassq", "_Frassq"}
        def symbols(flags, obj):
            output = run("nm", flags, build / "core" / obj, text=True)
            return {row.split()[-1] for row in output.splitlines() if row.strip()}
        assert names <= symbols("-gU", "lispect-primitives.o")
        assert names <= symbols("-u", "fns.o")
        body = dispatch.split("define internal i64 @ml_lp_dp_walk(", 1)[1].split("\n}", 1)[0]
        assert "call i64 @ml_lp_dp_walk(" not in body and body.count("br label %again") == 3
        print("Five Lispect list primitives linked with constant-stack traversal")
        if "lp_dp_list_length" in (kit / "primitives.lisp").read_text():
            sizes = {"_list_length", "_Flength", "_Flength_less", "_Flength_equal",
                     "_Flength_greater", "_Fstring_bytes"}
            assert sizes <= symbols("-gU", "lispect-primitives.o")
            assert sizes <= symbols("-u", "fns.o")
            for op in ("short_count", "long_count"):
                fn = f"@ml_lp_dp_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
            print("Lispect sequence lengths, bounded comparisons and string bytes linked")
    verify_guards(dispatch)
    ordinary, command = dispatch.split("define internal { ptr, i64 } @lp_try_command(", 1)
    assert ordinary.count("call void @__lispect_span(ptr %frame,") == 4
    assert command.count("call void @__lispect_span(ptr %frame,") == 7
    audit_closure_edge(kit, build)
    assert all(guards.values()), guards
    assert snapshots and grown_accesses, "No xpalloc capacity tracking"
    print(f"Captured {snapshots} xpalloc counts, {grown_accesses} direct span checks")
    assert tag_checks, "No disjoint pointer tags checked"
    print(f"Checked {tag_checks} pointer tag operations")
    assert loop_guards, "No guarded loop-carried pointers"
    print(f"Bounds checks on {loop_guards} loop-carried addresses")
    assert joins and selected and guarded_joins, (joins, selected, guarded_joins)
    print(f"Allocation tracking across {joins} phi and {selected} select instructions, "
          f"{guarded_joins} span checks on merged addresses")
    # On arm64 llvm.ubsantrap(18) lowers to BRK 0x5512. LLVM can prove
    # checks redundant and merge failure blocks, so counts can differ.
    traps = len(re.findall(rb'\bbrk\s+#0x5512\b', run('otool', '-tvV', exe)))
    assert traps, "No bounds failure sites survived in the linked executable"
    print(f"Span checks before optimization {guards}, linked ARM64 trap sites {traps}")
    archive = run('ar', '-t', build / 'libgnu.a', text=True).splitlines()
    assert {f for f in archive if f.endswith('.o')} == inputs['gnu']
    link = (build / 'link.map').read_text()
    linked = set(re.findall(r'^\[ *\d+\] (\S+\.o)$', link, re.M))
    expected = inputs['core'] | {'core.o', 'lispect-port.o', 'lispect-primitives.o',
                                 'lispect-posix.o', 'lispect-sort.o'}
    if (work / "native.complete").exists():
        assert not (work / "native.pending").exists()
        assert json.loads((build / "native-errors.json").read_text()) == {}
        records = json.loads((build / "native.json").read_text())
        objects = {"core/" + n for n in expected}
        objects.update(f"{group}/{n}" for group in ("gnu", "helpers") for n in inputs[group])
        assert set(records) == objects
        for name, row in records.items():
            obj = build / name
            if obj.name in inputs[obj.parent.name]:
                suffix = ".native.ll"
            elif obj.name in ("lispect-primitives.o", "lispect-sort.o"):
                suffix = ".ll"
            else:
                suffix = ".s"
            assert hashlib.sha256(obj.read_bytes()).hexdigest() == row["object"], name
            assert hashlib.sha256(obj.with_suffix(suffix).read_bytes()).hexdigest() == row["ir"], name
        print(f"Verified {len(records)} cached native objects and their compiler inputs")
    assert linked == expected, linked ^ expected
    assert str(build / 'libgnu.a') + '(fingerprint.o)' in link
    sources = set((kit / 'bytecode.txt').read_text().splitlines())
    audit_libraries(build, contents, sources)
    bytecode = contents / 'Resources/lisp'
    assert sources == {str(p.relative_to(bytecode).with_suffix('.el')) for p in bytecode.rglob('*.elc')}
    assert 'Dump complete' in (build / 'bootstrap.log').read_text()
    assert 'Dump complete' in (build / 'dump.log').read_text()
    assert (build / 'core/emacs.pdmp').read_bytes() == (contents / 'MacOS/libexec/Emacs.pdmp').read_bytes()
    manifest = (work / "eln/manifest.tsv").read_text().splitlines()
    seen = set()
    for row in manifest:
        fields = row.split("\t")
        if fields[0] == "UNIDATA":
            name = fields[1]
            assert b"\x00" in (build / "lisp" / name).read_bytes()
        else:
            name = fields[0]
            assert len(fields) == 7 and (work / "eln" / Path(name).with_suffix(".eln")).is_file()
        seen.add(Path(name))
    assert seen == {f.relative_to(build / 'lisp') for f in (build / 'lisp').rglob("*.el")}
    print(f"Rebuilt {sum(map(len, inputs.values()))} native modules and {len(sources)} bytecode files")
    run('codesign', '--verify', '--deep', '--strict', work / 'Lispect.app')
    units, = (contents / 'Frameworks/native-lisp').glob('*/preloaded')
    assert len((build / 'selected.sexp').read_text().splitlines()) >= 1000
    with tempfile.TemporaryDirectory() as tmp:
        report = Path(tmp, 'definitions.tsv')
        run(exe, '-Q', '--batch', '-l', ROOT / 'tools/emacs-inventory.el',
            bytecode, build / 'selected.sexp', report, cwd=tmp)
        assert report.read_bytes() == (build / 'definitions.tsv').read_bytes()
        counts = Counter()
        for line in report.read_text().splitlines():
            kind, file, name = line.split('\t', 2)
            assert file in sources and name
            counts[kind] += 1
        rows = (build / 'libraries.tsv').read_text().splitlines()
        selected = (build / 'selected.sexp').read_text().splitlines()
        assert counts['library-macro'] == sum(row.endswith(' macro)') for row in rows)
        assert counts['library'] + counts['library-macro'] == len(rows)
        assert counts['preloaded-macro'] == sum(row.endswith(' macro))') for row in selected)
        assert counts['preloaded'] + counts['preloaded-macro'] + counts['dump-only'] == len(selected)
        print("Top-level definitions", dict(counts))
        # All direct function and macro bodies in this kit must resolve
        # to native slots. Aliases and variable references have no body.
        assert not (counts['bytecode'] or counts['macro'] or counts['other']), counts
        run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-preload.el', units, build / 'selected.sexp', cwd=tmp)
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-library.el',
                  build / 'libraries.tsv', cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-loop-memory.el',
                  cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-expanded.el',
                  cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-special.el',
                  cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-closure-dispatch.el',
                  cwd=tmp, text=True).strip())
        subprocess.run([sys.executable, ROOT / 'tests/emacs-sites.py', exe], cwd=tmp, check=True)
        subprocess.run([sys.executable, ROOT / 'tests/emacs-closures.py',
                        ROOT / 'target/arm64/lispect-emacs', exe], cwd=tmp, check=True)
        subprocess.run([sys.executable, ROOT / 'tests/emacs-bootstrap.py', work,
                        *([reference] if reference else [])], cwd=tmp, check=True)
        macro_args = ['-Q', '--batch', '-l', ROOT / 'tests/emacs-macros.el']
        def macro_transcript(binary):
            # pcase documentation carries source paths in help button properties.
            source_dir = binary.parent.parent / "Resources/lisp"
            return run(binary, *macro_args, cwd=tmp).replace(os.fsencode(source_dir), b"@lisp")
        expansions = macro_transcript(exe)
        if reference:
            assert macro_transcript(reference) == expansions
            args = ['-Q', '--batch', '-l', ROOT / 'bench/emacs/core/primitives.el']
            assert run(reference, *args, cwd=tmp) == run(exe, *args, cwd=tmp)
            args = ['-Q', '--batch', '-l', ROOT / 'tests/emacs-preload-compare.el',
                    build / 'selected.sexp']
            assert run(reference, *args, cwd=tmp) == run(exe, *args, cwd=tmp)
            args = ['-Q', '--batch', '-l', ROOT / 'tests/emacs-library-compare.el']
            assert run(reference, *args, cwd=tmp) == run(exe, *args, cwd=tmp)
            print("Preloaded and on-demand library transcripts matched the reference")
        run(exe, '-Q', '--batch', '--eval',
            "(unless (and (cdr (assq 'dumped-with-pdumper (pdumper-stats))) "
            "(native-comp-available-p)) (error \"No dump or native support\"))", cwd=tmp)
        for name in ('emacsclient', 'ebrowse', 'etags'):
            assert b'31.1.90' in run(contents / 'MacOS/bin' / name, '--version', cwd=tmp)
        hexl = contents / 'MacOS/libexec/hexl'
        sample = bytes(range(256))
        assert sample == run(hexl, '-de', input=run(hexl, input=sample, cwd=tmp), cwd=tmp)
        # Only synthetic local files are offered to the mailbox utility.
        source, dest = Path(tmp, 'source'), Path(tmp, 'copy')
        source.write_bytes(b'From test\nSubject: export test\n\nbody\n')
        original = source.read_bytes()
        run(contents / 'MacOS/libexec/movemail', source, dest, cwd=tmp)
        assert dest.read_bytes() == original
    print("Dump, Lispect preloads, helper executables and signature passed")


if __name__ == '__main__':
    audit(*(Path(s).resolve() for s in sys.argv[1:]))
