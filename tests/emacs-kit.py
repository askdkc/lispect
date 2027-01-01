"""Audit a rebuilt Darwin Emacs against a source kit, with no upstream checkout."""
from collections import Counter
from functools import lru_cache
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
BIN = Path(os.environ.get("LISPECT_EMACS_BIN", ROOT / "target/arm64"))


def run(*args, **kw):
    return subprocess.check_output(args, **kw)


def object_symbols(directory):
    # Keep one immutable result per object and nm mode for this audit.
    @lru_cache(maxsize=None)
    def symbols(flags, obj):
        output = run("nm", flags, directory / obj, text=True)
        return frozenset(row.split()[-1] for row in output.splitlines() if row.strip())
    return symbols


def arm64_traps(exe):
    # Only inspect aligned instructions in the thin Darwin ARM64 text
    # section. Ignore matching bytes in literals, data and code signatures.
    sections = re.findall(rb"(?m)^ *sectname __text\s+segname __TEXT\s+addr \S+"
                          rb"\s+size (0x[0-9a-fA-F]+)\s+offset ([0-9]+)\s",
                          run("otool", "-l", exe))
    if len(sections) != 1:
        raise ValueError("Expected a single Mach-O __TEXT,__text section")
    size, offset = int(sections[0][0], 16), int(sections[0][1])
    if size % 4 or offset % 4 or not size or offset < 32 or offset + size > exe.stat().st_size:
        raise ValueError("Invalid ARM64 text range")
    brk = re.compile(re.escape((0xd4200000 | (0x5512 << 5)).to_bytes(4, "little")))
    count = 0
    with exe.open("rb") as stream:
        if stream.read(8) != bytes.fromhex("cffaedfe0c000001"):
            raise ValueError("Expected a thin ARM64 Mach-O executable")
        stream.seek(offset)
        while size:
            length = min(size, 256 * 1024)
            block = stream.read(length)
            if len(block) != length:
                raise ValueError("Truncated ARM64 text section")
            count += sum(hit.start() % 4 == 0 for hit in brk.finditer(block))
            size -= length
    return count


def audit_initializer_spans(driver, data, records, installed):
    """Derive expected native sites from compiler offsets, independently of the manifest."""
    expected = []
    end = 0
    for start, size, digest, *code in sorted(records):
        assert start >= end and size > 0 and start + size <= len(data)
        end = start + size
        part = data[start:end]
        assert hashlib.sha256(part).hexdigest() == digest
        if code or driver["INIT_CALL"].fullmatch(part):
            expected.append((start, size))
    assert expected == [(row[0], row[1]) for row in installed], "initializer coverage mismatch"
    return len(records) - len(expected)


def audit_libraries(build, contents, sources):
    selected = {}
    for row in (build / "selected.sexp").read_text().splitlines():
        symbol, source = row[1:].split(' "', 1)
        selected[source.split('" ', 1)[0], symbol] = (len(selected), row.endswith(" macro))"))
    reloads = {}
    seen = set()
    for row in (build / "reloads.tsv").read_text().splitlines():
        name, symbol, index, start, size, digest = row.split("\t")
        assert name in sources and index not in seen
        seen.add(index)
        expected, macro = selected[name, symbol]
        assert expected == int(index)
        reloads.setdefault(name, []).append((int(start), int(size), symbol, index, macro, digest))
    assert "subr.el" in reloads
    units = {}
    edits = {}
    for row in (build / 'libraries.tsv').read_text().splitlines():
        name, symbol, unit, slot, start, size, signature = row.split('\t')
        assert name in sources
        if (name, symbol) in selected:
            assert any(s == symbol and pos > int(start) for pos, _, s, *_ in reloads[name])
        assert units.setdefault(unit, name) == name
        macro = signature.endswith(" macro)")
        edits.setdefault(name, []).append((int(start), int(size), symbol, unit, slot, macro))
    assert len(edits) >= 900
    init = {}
    records = {}
    other = 0
    driver = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
    if (build / "lispect-elisp").is_dir():
        base = len(units)
        records = driver["initializer_records"](build)
        assert set(records) <= set(sources)
        packets = {(name, start): info[0] for name, rows in records.items()
                   for start, size, digest, *info in rows if info}
        for index, line in enumerate((build / "initializers.tsv").read_text().splitlines()):
            name, symbol, unit, slot, start, size, sig = line.split("\t")
            assert name in sources
            arity = int((name, int(start)) in packets)
            assert sig == f"(({arity} . {arity}) nil nil)"
            assert (int(unit) - base, int(slot)) == divmod(index, 100)
            assert symbol == f"lispect--init-{unit}-{slot}"
            units[unit] = "initializers"
            init.setdefault(name, []).append((int(start), int(size), unit, slot, symbol))
        assert init
    native, = (contents / 'Frameworks/native-lisp').glob('*/lispect')
    assert {f.name for f in native.glob('*.eln')} == {f'lib-{n}.eln' for n in units}
    templates = bytearray()
    next_unit = 0
    init_unit = None
    for name in sorted(sources):
        data = bytearray((build / 'lisp' / (name + 'c')).read_bytes())
        if name in records or name in init:
            other += audit_initializer_spans(driver, data, records.get(name, []), init.get(name, []))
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
        for start, size, symbol, index, macro, digest in reloads.get(name, []):
            raw = data[start:start+size]
            prefix = "'(macro . #[" if macro else "#["
            assert raw.startswith(f"\n(defalias '{symbol} {prefix}".encode())
            assert hashlib.sha256(raw).hexdigest() == digest
            doc = re.search(rb"\] ('\(#\$ \. -?\d+\)\))$", raw)
            tail = b" " + doc[1] if doc else b")"
            stub = f"\n(defalias '{symbol} (lispect--p {index})".encode() + tail
            if len(stub) > size:
                stub = f"\n(defalias'{symbol}(lispect--p {index})".encode() + tail
            assert len(stub) <= size
            data[start:start+size] = stub.ljust(size)
        for start, size, unit, slot, sym in init.get(name, []):
            part = data[start:start+size]
            assert part.startswith(b"\n(") and part.endswith(b")")
            if (name, start) in packets:
                expr = packets[name, start]
                assert expr.startswith(("(:lispect-init lp-pool ", "(:lispect-flow lp-pool ",
                                        "(let ((lp-pool (copy-sequence lp-pool))) ", "(let ((lp-pool (vconcat lp-pool "))
                body = f"(defun {sym} (lp-pool) {expr})"
                match = driver["INIT_PACKET"].match(part)
                assert match
                stub = match[1] + f"(lispect--b {unit} {slot} ".encode()
                if len(stub) == match.end() + 1:
                    stub = stub[:-1]
                assert len(stub) <= match.end()
                stub = stub.ljust(match.end()) + part[match.end():]
            else:
                assert driver["INIT_CALL"].fullmatch(part)
                body = f"(defun {sym} () {driver['init_expression'](part)})"
                stub = f"\n(lispect--i {unit} {slot})".encode()
            if init_unit != unit:
                init_unit = unit
                definitions = (build / "libraries" / f"lib-{unit}.el").read_text().splitlines()
            assert definitions[1+int(slot)] == body
            assert len(stub) <= size
            data[start:start+size] = stub.ljust(size)
        next_unit += (len(rows) + 99) // 100
        assert data == (contents / 'Resources/lisp' / (name + 'c')).read_bytes(), name
    assert next_unit == (base if init else len(units))
    if init:
        print(f"Verified {sum(map(len, init.values()))} native initializer sites, {other} other captured forms")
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
    unit = BIN / "lispect-unit"
    edge = (kit / "runtime" if (kit / "runtime").is_dir() else ROOT / "emacs") / "closure-dispatch.lisp"
    source = kit / "core/eval.lisp"
    generated = run(unit, source, edge)
    assert generated == (build / "core/eval.native.ll").read_bytes()
    assert b"call { ptr, i64 } @lp_try_closure(" in generated
    original = source.read_text()
    for before, after in [
            ("(jump (14 34 22))", "(jump (14 22 34))"),
            ('(bind 33 (offset "inbounds nuw " "i8" ptr 18 (i64 "24")))',
             '(bind 33 (offset "inbounds nuw " "i8" ptr 18 (i64 "16")))'),
            ('("@funcall_lambda"', '("@other_lambda"')]:
        assert before in original
        result = subprocess.run([unit, "-", edge], input=original.replace(before, after).encode(),
                                capture_output=True)
        assert result.returncode and not result.stdout and b"closure" in result.stderr


def audit_mixed(work, build):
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


def audit(kit, work, reference=None):
    if not __debug__:
        raise RuntimeError("Bundle verification requires Python assertions")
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
    layouts = runpy.run_path(str(ROOT / "tests/emacs-layout.py"))["LayoutAudit"]()
    verify_guards = runpy.run_path(str(ROOT / "tools/native-unit.py"))["without_spans"]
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
            decoded = ir.decode()
            layouts.add(kit / group / Path(name).with_suffix(".lisp"), decoded)
            verify_guards(decoded)
            counts = len(re.findall(rb'^  %lp\.capacity\.\d+ = load i64, ptr ', ir, re.M))
            assert counts == len(re.findall(rb'^  %.*? = .*?call .*?ptr @xpalloc\(', ir, re.M)), name
            snapshots += counts
            grown_accesses += len(re.findall(rb'call void @__lispect_span\(.*?i64 %lp\.capacity\.', ir))
            calls = ir.count(b'call void @__lispect_span(')
            tags = ir.count(b'call void @__lispect_tag(')
            tag_checks += tags
            indirect = ir.count(b'call void @__lispect_callee(')
            assert ir.count(b'define private void @__lispect_span(') == int(calls + tags + indirect > 0)
            guards[group] += calls
            loop_guards += audit_loop_guards(ir)
            joins += len(re.findall(rb'^  %lp\.base\.\d+ = phi ptr ', ir, re.M))
            selected += len(re.findall(rb'^  %lp\.base\.\d+ = select i1 ', ir, re.M))
            guarded_joins += ir.count(b'call void @__lispect_span(ptr %lp.base.')
        inputs[group] = set(names)
    layouts.finish()
    sort_ir = (build / 'core/lispect-sort.ll').read_text()
    verify_guards(sort_ir)
    assert "call void @__lispect_span(ptr %local, ptr %local, i64 2048, i64 1, i64 %bytes)" in sort_ir
    dispatch = (build / 'core/lispect-primitives.ll').read_text()
    generated = (kit / "primitives.lisp").read_text()
    if "lp_dp_walk" in generated:
        names = {"_Fsafe_length", "_Fproper_list_p", "_Fmemq", "_Fassq", "_Frassq"}
        symbols = object_symbols(build / "core")
        assert names <= symbols("-gU", "lispect-primitives.o")
        assert names <= symbols("-u", "fns.o")
        body = dispatch.split("define internal i64 @ml_lp_dp_walk(", 1)[1].split("\n}", 1)[0]
        assert "call i64 @ml_lp_dp_walk(" not in body and body.count("br label %again") == 3
        print("Five Lispect list primitives linked with constant-stack traversal")
        if "lp_dp_export_fcons " in generated:
            lists = {"_Fcons", "_Flist", "_Fmake_list", "_free_cons", "_lp_cons_sweep",
                     "_list1", "_list2", "_list3", "_list4", "_list5", "_listn"}
            assert lists <= symbols("-gU", "lispect-primitives.o")
            assert not lists & symbols("-gU", "alloc.o")
            assert {"_Fcons", "_Flist", "_Fmake_list", "_lp_cons_sweep"} <= symbols("-u", "alloc.o")
            assert "_free_cons" in symbols("-u", "lread.o")
            cells = {"_cons_block", "_cons_block_index", "_cons_free_list",
                     "_dp_cons_reserve", "_dp_cons_cells_slot"}
            assert cells <= symbols("-u", "lispect-primitives.o")
            assert cells <= symbols("-gU", "alloc.o")
            fn = "@ml_lp_dp_cons_fill("
            loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in loop and loop.count("br label %again") == 2
        if "lp_dp_export_fmake_bool_vector" in generated:
            constructors = {"_Fmake_bool_vector", "_Fbool_vector"}
            helpers = {"_make_clear_bool_vector", "_make_uninit_bool_vector", "_bool_vector_fill"}
            names = {"_Fbool_vector_" + name for name in (
                "exclusive_or", "union", "intersection", "set_difference", "subsetp",
                "not", "count_population", "count_consecutive")}
            targets = constructors | helpers | names
            assert targets <= symbols("-gU", "lispect-primitives.o")
            assert constructors <= symbols("-u", "alloc.o")
            # Fcopy_sequence now calls the constructor inside the Lispect
            # module. The reader still references it across object files.
            assert {"_make_clear_bool_vector", "_bool_vector_fill"} <= symbols("-u", "fns.o")
            assert "_make_uninit_bool_vector" in symbols("-u", "lread.o")
            if "lp_dp_export_fcopy_alist" in generated:
                clone = dispatch.split("define internal i64 @dp_clone_bits(", 1)[1].split("\n}", 1)[0]
                assert "call i64 @make_uninit_bool_vector(i64 %bits)" in clone
            assert names <= symbols("-u", "data.o")
            assert not targets & (symbols("-gU", "alloc.o") | symbols("-gU", "data.o"))
            for op in ("loop", "pop", "scan"):
                fn = f"@ml_lp_dp_bits_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") == 2
        if "lp_dp_export_fmarker_last_position" in generated:
            for host, entries in {
                "buffer.o": "buffer_live_p get_buffer buffer_name buffer_last_name buffer_file_name buffer_base_buffer buffer_modified_p buffer_modified_tick buffer_chars_modified_tick current_buffer",
                "marker.o": "marker_buffer marker_position marker_last_position copy_marker marker_insertion_type set_marker_insertion_type",
                "editfns.o": "point point_marker mark_marker buffer_size point_min point_min_marker point_max point_max_marker gap_position gap_size bobp eobp",
            }.items():
                targets = {"_F" + name for name in entries.split()}
                assert targets <= symbols("-gU", "lispect-primitives.o")
                assert targets <= symbols("-u", host)
                assert not targets & symbols("-gU", host)
            extern = symbols("-u", "lispect-primitives.o")
            assert {"_current_thread", "_Vbuffer_alist"} <= extern
            if "lp_dp_export_fmake_marker" in generated:
                markers = {"_Fmake_marker", "_Fset_marker", "_build_marker", "_set_marker_restricted",
                           "_set_marker_both", "_set_marker_restricted_both", "_unchain_marker",
                           "_detach_marker", "_marker_position", "_marker_byte_position"}
                assert markers <= symbols("-gU", "lispect-primitives.o")
                assert not markers & (extern | symbols("-gU", "marker.o") | symbols("-gU", "alloc.o"))
                assert "_buf_charpos_to_bytepos" in extern
                if "lp_dp_export_fmake_vector" in generated:
                    constructors = {"_allocate_pseudovector", "_make_vector", "_Fmake_vector",
                                    "_Fmake_record", "_Fvector", "_Frecord"}
                    assert constructors <= symbols("-gU", "lispect-primitives.o")
                    assert not constructors & (extern | symbols("-gU", "alloc.o"))
                    storage = {"_allocate_vector", "_allocate_nil_vector"}
                    if "define ptr @allocate_vector(" in dispatch:
                        assert storage <= symbols("-gU", "lispect-primitives.o")
                        assert not storage & (extern | symbols("-gU", "alloc.o"))
                        assert storage <= symbols("-u", "process.o")
                        bindings = {"_dp_vector_cells_slot",
                                    "_dp_large_vectors_slot", "_consing_until_gc", "_zero_vector"}
                        if "define ptr @allocate_vector_block(" in dispatch:
                            pool = {"_setup_on_free_list", "_allocate_vector_block"}
                            assert pool <= symbols("-gU", "lispect-primitives.o")
                            assert pool <= symbols("-u", "alloc.o")
                            assert not pool & symbols("-gU", "alloc.o")
                            assert "_allocate_vector_from_block" not in extern
                            assert {"_mem_find", "_mem_insert", "_xmalloc"} <= extern
                            bindings.update(("_vector_blocks", "_vector_free_lists",
                                             "_last_inserted_vector_free_idx", "_dp_pool_access"))
                        else:
                            bindings.add("_allocate_vector_from_block")
                        assert bindings <= extern
                        assert bindings <= symbols("-gU", "alloc.o")
                        assert "_lisp_malloc" in extern
                    else:
                        assert storage <= extern
                    assert {"_Fvector", "_Frecord", "_Fmake_vector", "_Fmake_record"} <= symbols("-u", "alloc.o")
                    assert "_allocate_pseudovector" in symbols("-u", "process.o")
                    for name in ("Fvector", "Frecord"):
                        assert f"define i64 @{name}(i64 %n, ptr %args)" in dispatch
                else:
                    assert "_allocate_pseudovector" in extern
                assert "_Fmake_marker" in symbols("-u", "alloc.o")
                assert "_Fset_marker" in symbols("-u", "marker.o")
                fn = "@ml_lp_dp_mk_unlink("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") == 3
            else:
                assert {"_build_marker", "_Fset_marker"} <= extern
            fn = "@ml_lp_dp_buf_scan("
            scan = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in scan and scan.count("br label %again") == 3
        if "lp_dp_export_fprocess_exit_status" in generated:
            processes = {"_F" + name for name in re.findall(
                r"^\(defun lp_dp_export_f((?:set_)?process_\w+|get_process|get_buffer_process|waiting_for_user_input_p) ",
                generated, re.M)}
            assert len(processes) >= 21
            assert processes <= symbols("-gU", "lispect-primitives.o")
            assert processes <= symbols("-u", "process.o")
            assert not processes & symbols("-gU", "process.o")
            fn = "@ml_lp_dp_proc_scan("
            scan = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in scan and scan.count("br label %again") == 3
        if "lp_dp_export_fframep" in generated:
            frames = {"_Fframep", "_Fframe_live_p", "_Fframe_visible_p", "_Fframe_native_height",
                      "_Fframe_root_frame", "_Fframe_list", "_Fwindow_system"}
            assert frames <= symbols("-gU", "lispect-primitives.o")
            assert frames <= symbols("-u", "frame.o")
            assert {"_selected_frame", "_old_selected_frame", "_Vframe_list"} <= symbols("-u", "lispect-primitives.o")
            for name in ("walk", "collect", "leaf"):
                fn = f"@ml_lp_dp_fr_{name}("
                walk = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in walk and walk.count("br label %again") == 3
        if "lp_dp_export_fwindow_valid_p" in generated:
            windows = {"_Fwindow_live_p", "_Fwindow_valid_p", "_Fwindow_buffer",
                       "_Fwindow_pixel_width", "_Fwindow_parameters", "_Fset_window_dedicated_p",
                       "_Fselected_window", "_Fold_selected_window"}
            assert windows <= symbols("-gU", "lispect-primitives.o")
            assert windows <= symbols("-u", "window.o")
            assert {"_selected_window", "_old_selected_window"} <= symbols("-u", "lispect-primitives.o")
            assert {"_selected_window", "_old_selected_window"} <= symbols("-gU", "window.o")
        if "lp_dp_export_fmap_charset_chars" in generated:
            charset = {"_map_char_table_for_charset", "_Fmap_charset_chars", "_Fcharsetp"}
            assert charset <= symbols("-gU", "lispect-primitives.o")
            assert charset <= symbols("-u", "charset.o")
            assert "_map_char_table_for_charset" not in symbols("-gU", "chartab.o")
            for name in ("scan", "edge", "segment"):
                fn = f"@ml_lp_dp_cs_{name}("
                walk = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in walk and walk.count("br label %again") >= 2
        if "lp_dp_export_fmap_char_table" in generated:
            maps = {"_map_char_table", "_Fmap_char_table"}
            assert maps <= symbols("-gU", "lispect-primitives.o")
            assert "_map_char_table" in symbols("-u", "keymap.o")
            assert "_Fmap_char_table" in symbols("-u", "chartab.o")
            assert not maps & symbols("-u", "lispect-primitives.o")
            fn = "@ml_lp_dp_ct_scan("
            walk = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in walk and walk.count("br label %again") == 3
        if "lp_dp_export_funicode_property_table_internal" in generated:
            props = {"_Funicode_property_table_internal", "_Fget_unicode_property_internal",
                     "_Fput_unicode_property_internal"}
            assert props <= symbols("-u", "chartab.o")
            props.update(("_uniprop_table", "_get_unicode_property"))
            assert props <= symbols("-gU", "lispect-primitives.o")
            assert not props & symbols("-gU", "chartab.o")
            assert "_uniprop_table" in symbols("-u", "casefiddle.o")
            fn = "@ml_lp_dp_uc_find("
            loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in loop and loop.count("br label %again") == 2
        if "lp_dp_export_foptimize_char_table" in generated:
            assert "_Foptimize_char_table" in symbols("-gU", "lispect-primitives.o")
            assert "_Foptimize_char_table" in symbols("-u", "chartab.o")
            assert {"_Fequal", "_dp_ct_eq_symbol"} <= symbols("-u", "lispect-primitives.o")
            for name in ("fold1", "fold2", "fold3", "compact"):
                fn = f"@ml_lp_dp_ct_{name}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") == 2
        if "lp_dp_export_fchar_table_range" in generated:
            bounds = {"_char_table_ref_and_range", "_Fchar_table_range"}
            assert bounds <= symbols("-gU", "lispect-primitives.o")
            assert bounds <= symbols("-u", "chartab.o") | symbols("-u", "keymap.o")
            assert not bounds & symbols("-u", "lispect-primitives.o")
            for name in ("probe", "seek"):
                fn = f"@ml_lp_dp_ct_{name}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") == 2
        if "lp_dp_char_table_set_range" in generated:
            writes = {"_char_table_set", "_char_table_set_range", "_Fset_char_table_range"}
            if "lp_dp_char_table_ascii" in generated:
                writes.add("_char_table_ascii")
            assert writes <= symbols("-gU", "lispect-primitives.o")
            assert writes <= (symbols("-u", "chartab.o") | symbols("-u", "data.o") | symbols("-u", "character.o"))
            assert not writes & symbols("-u", "lispect-primitives.o")
            for name in ("patch", "blocks"):
                fn = f"@ml_lp_dp_ct_{name}("
                walk = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in walk and walk.count("br label %again") == 2
        if "lp_dp_char_table_ref" in generated:
            lookup = {"_char_table_ref"}
            if "lp_dp_make_sub_char_table" in generated:
                lookup.update(("_make_sub_char_table", "_uniprop_table_uncompress"))
            assert lookup <= symbols("-gU", "lispect-primitives.o")
            assert lookup <= symbols("-u", "chartab.o") | symbols("-u", "character.o")
            assert not lookup & symbols("-u", "lispect-primitives.o")
            for name in ("find", "descend", "decode", "repeat"):
                fn = f"@ml_lp_dp_ct_{name}("
                walk = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in walk and walk.count("br label %again") >= 2
        if "lp_dp_export_fmake_char_table" in generated:
            charts = {"_Fmake_char_table", "_Fchar_table_subtype", "_Fchar_table_parent",
                      "_Fset_char_table_parent", "_Fchar_table_extra_slot", "_Fset_char_table_extra_slot"}
            assert charts <= symbols("-gU", "lispect-primitives.o")
            assert charts <= symbols("-u", "chartab.o")
            assert not charts & symbols("-u", "lispect-primitives.o")
            assert "_make_vector" in symbols("-gU" if "lp_dp_export_fmake_vector" in generated else "-u", "lispect-primitives.o")
            fn = "@ml_lp_dp_ct_chain("
            chain = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in chain and chain.count("br label %again") == 3
        if "lp_dp_init_casetab" in generated:
            tables = {"_Fcase_table_p", "_Fcurrent_case_table", "_Fstandard_case_table",
                      "_Fset_case_table", "_Fset_standard_case_table", "_lp_init_casetab"}
            assert tables <= symbols("-gU", "lispect-primitives.o")
            assert tables <= symbols("-u", "casetab.o")
            assert not tables & symbols("-u", "lispect-primitives.o")
            for name in ("walk", "fill"):
                fn = f"@ml_lp_dp_ct_{name}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
        if "lp_dp_export_fcompare_strings" in generated:
            names = {"_Fcompare_strings", "_Funibyte_char_to_multibyte", "_Fmultibyte_char_to_unibyte"}
            assert names <= symbols("-gU", "lispect-primitives.o")
            assert not names & (symbols("-gU", "character.o") | symbols("-gU", "fns.o"))
            if "lp_dp_export_fupcase" in generated:
                actions = {"_Fupcase", "_Fdowncase", "_Fcapitalize", "_Fupcase_initials"}
                assert actions <= symbols("-gU", "lispect-primitives.o")
                assert not actions & symbols("-gU", "casefiddle.o")
                assert "_Fupcase" not in symbols("-u", "lispect-primitives.o")
                imports = symbols("-u", "lispect-primitives.o")
                assert "_dp_case_table" in imports
                assert not {"_dp_case_text", "_dp_case_prepare"} & imports
                for name in ("bytes", "run", "emit", "expansion"):
                    fn = f"@ml_lp_dp_case_{name}("
                    loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                    assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
            fn = "@ml_lp_dp_compare_loop("
            loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
            assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
        if "lp_dp_string_cmp" in generated:
            assert {"_Fstring_lessp", "_string_cmp"} <= symbols("-gU", "lispect-primitives.o")
            assert "_string_cmp" in symbols("-u", "fns.o")
            assert "define i32 @string_cmp(" in dispatch
        if "lp_dp_export_fstring_equal" in generated:
            comparisons = {"_Fstring_equal", "_Fsymbol_name"}
            assert comparisons <= symbols("-gU", "lispect-primitives.o")
            assert "_Fstring_equal" not in symbols("-gU", "fns.o")
            assert "_Fsymbol_name" not in symbols("-gU", "data.o")
            assert "_lispsym" in symbols("-u", "lispect-primitives.o")
        if "lp_dp_substring_both" in generated:
            assert "_substring_both" in symbols("-gU", "lispect-primitives.o")
            assert "_substring_both" not in symbols("-gU", "fns.o")
            assert "_substring_both" in symbols("-u", "search.o")
        if "lp_dp_subarray_start" in generated:
            assert "_validate_subarray" in symbols("-gU", "lispect-primitives.o")
            assert "_validate_subarray" in symbols("-u", "fns.o")
        if "lp_dp_string_char_to_byte" in generated:
            positions = {"_string_char_to_byte", "_string_byte_to_char"}
            assert positions <= symbols("-gU", "lispect-primitives.o")
            assert positions <= symbols("-u", "fns.o")
            assert "_string_char_byte_cache_string" in symbols("-gU", "fns.o")
            assert "_string_char_byte_cache_string" in symbols("-u", "lispect-primitives.o")
            for op in ("seek", "previous"):
                fn = f"@ml_lp_dp_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
        if "lp_dp_list_length" in generated:
            sizes = {"_list_length", "_Flength", "_Flength_less", "_Flength_equal",
                     "_Flength_greater", "_Fstring_bytes"}
            assert sizes <= symbols("-gU", "lispect-primitives.o")
            assert sizes <= symbols("-u", "fns.o")
            for op in ("short_count", "long_count"):
                fn = f"@ml_lp_dp_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
            print("Lispect sequence lengths, bounded comparisons and string bytes linked")
        if "lp_dp_export_fcopy_alist" in generated:
            copied = {"_Fcopy_sequence", "_Fcopy_alist", "_Fdelq"}
            assert copied <= symbols("-gU", "lispect-primitives.o")
            assert copied <= symbols("-u", "fns.o")
            extern = symbols("-u", "lispect-primitives.o")
            assert "_dp_copy_nonlist" not in extern
            if "lp_dp_copy_char_table" in generated:
                assert "_copy_char_table" in symbols("-gU", "lispect-primitives.o")
                assert "_copy_char_table" not in extern | symbols("-gU", "chartab.o")
                for name in ("copy0", "copy1", "copy2", "copy3", "copy_extras"):
                    fn = f"@ml_lp_dp_ct_{name}("
                    loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                    assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
            else:
                assert "_copy_char_table" in symbols("-gU", "chartab.o")
            if "lp_dp_export_fvector" not in generated:
                assert {"_Fvector", "_Frecord"} <= extern
            if "lp_dp_export_fmake_bool_vector" not in generated:
                assert "_make_uninit_bool_vector" in extern
            assert {"_copy_intervals", "_make_uninit_string",
                    "_make_uninit_multibyte_string"} <= extern
            for op in ("spine_loop", "copy_entries", "delq_loop"):
                fn = f"@ml_lp_dp_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
        if "lp_dp_export_fsubstring" in generated:
            slices = {"_Fsubstring", "_Fsubstring_no_properties"}
            assert slices <= symbols("-gU", "lispect-primitives.o")
            assert slices <= symbols("-u", "fns.o")
            assert {"_args_out_of_range_3", "_copy_text_properties"} <= symbols("-u", "lispect-primitives.o")
        if "lp_dp_export_ftake" in generated:
            prefixes = {"_Ftake", "_Fntake"}
            assert prefixes <= symbols("-gU", "lispect-primitives.o")
            assert prefixes <= symbols("-u", "fns.o")
            body = dispatch.split("define internal i64 @ml_lp_dp_copy_prefix(", 1)[1].split("\n}", 1)[0]
            assert "call i64 @ml_lp_dp_copy_prefix(" not in body and body.count("br label %again") == 2
            cut = dispatch.split("define internal i64 @ml_lp_dp_cut_prefix(", 1)[1].split("\n}", 1)[0]
            assert "call i64 @ml_lp_dp_nth_loop(" in cut
        if "lp_dp_export_fnthcdr" in generated:
            indexed = {"_Fnthcdr", "_Fnth", "_Felt"}
            assert indexed | {"_Faref"} <= symbols("-gU", "lispect-primitives.o")
            assert indexed <= symbols("-u", "fns.o")
            assert "_Faref" in symbols("-u", "data.o")
            for op in ("nth_short", "nth_loop", "lap", "decode"):
                fn = f"@ml_lp_dp_{op}("
                loop = dispatch.split("define internal i64 " + fn, 1)[1].split("\n}", 1)[0]
                assert "call i64 " + fn not in loop and loop.count("br label %again") >= 2
            print("Lispect list, vector and multibyte indexing linked")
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
    traps = arm64_traps(exe)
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
    driver = runpy.run_path(str(ROOT / "tools/emacs-kit.py"))
    if (kit / "elisp.txt").is_file():
        driver["verify_resources"](kit, build, contents)
    runtime = driver["runtime_inputs"](kit, json.loads((kit / "kit.json").read_text()))
    if runtime:
        driver["verify_hooks"](runtime, build)
    audit_libraries(build, contents, sources)
    bytecode = contents / 'Resources/lisp'
    assert sources == {str(p.relative_to(bytecode).with_suffix('.el')) for p in bytecode.rglob('*.elc')}
    assert 'Dump complete' in (build / 'bootstrap.log').read_text()
    assert 'Dump complete' in (build / 'dump.log').read_text()
    assert (build / 'core/emacs.pdmp').read_bytes() == (contents / 'MacOS/libexec/Emacs.pdmp').read_bytes()
    if (work / "eln").exists():
        audit_mixed(work, build)
    print(f"Rebuilt {sum(map(len, inputs.values()))} native modules and {len(sources)} bytecode files")
    run('codesign', '--verify', '--deep', '--strict', work / 'Lispect.app')
    units, = (contents / 'Frameworks/native-lisp').glob('*/preloaded')
    assert len((build / 'selected.sexp').read_text().splitlines()) >= 1000
    with tempfile.TemporaryDirectory(dir=os.environ.get("LISPECT_STAGE_DIR")) as tmp:
        report = Path(tmp, 'definitions.tsv')
        env = dict(os.environ)
        env.pop("LISPECT_INIT_AUDIT", None)
        if (build / "lispect-elisp").is_dir():
            env["LISPECT_INIT_AUDIT"] = str(Path(tmp, "init.tsv"))
        run(exe, '-Q', '--batch', '-l', ROOT / 'tools/emacs-inventory.el',
            bytecode, build / 'selected.sexp', report, cwd=tmp, env=env)
        if "LISPECT_INIT_AUDIT" in env:
            expected = {}
            actual = {}
            for line in (build / "initializers.tsv").read_text().splitlines():
                name, _, unit, slot, _, _, sig = line.split("\t")
                expected.setdefault(name, []).append((unit, slot, sig[2]))
            for line in Path(env["LISPECT_INIT_AUDIT"]).read_text().splitlines():
                name, unit, slot, arity = line.split("\t")
                actual.setdefault(name, []).append((unit, slot, arity))
            assert actual == expected, "Initializer order or native signature changed"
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
        assert counts['preloaded'] + counts['preloaded-macro'] == len((build / "reloads.tsv").read_text().splitlines())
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
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-native-runtime.el',
                  cwd=tmp, text=True).strip())
        for suite in ('emacs-direct.el', 'emacs-scalar-loops.el', 'emacs-parser-cases.el'):
            print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests' / suite,
                      cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-expanded.el',
                  '--forms', driver["hook_source"](build, "library-forms.el"), cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-special.el',
                  cwd=tmp, text=True).strip())
        print(run(exe, '-Q', '--batch', '-l', ROOT / 'tests/emacs-closure-dispatch.el',
                  cwd=tmp, text=True).strip())
        hooks = driver["hook_source"](build, "library-capture.el").parent
        subprocess.run([sys.executable, ROOT / 'tests/emacs-sites.py', exe, hooks], cwd=tmp, check=True)
        subprocess.run([sys.executable, ROOT / 'tests/emacs-closures.py',
                        BIN / "lispect-emacs", exe, "--hooks", hooks], cwd=tmp, check=True)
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
