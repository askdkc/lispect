"""Exercise the read-only native plan with no scratch files or tool invocations."""
import contextlib
import io
import os
from pathlib import Path
import runpy
import sys
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent


def read_only(event, args):
    if event == "open" and args[2] & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC):
        raise AssertionError((event, args))
    if event in ("subprocess.Popen", "os.system", "os.mkdir", "os.rename", "os.remove", "os.rmdir"):
        raise AssertionError((event, args))


sys.dont_write_bytecode = True
sys.addaudithook(read_only)
module = runpy.run_path(str(ROOT / "tools/emacs-native-plan.py"))
classify = module["classify"]
src = ROOT / "emacs/primitives.lisp"
output = ROOT / "emacs/defun-abi.lisp"
obj = ROOT / "tools/lispect"
row = {"source": module["key"](["test", [(str(src), module["digest"](src))]]),
       "ir": module["digest"](output), "object": module["digest"](obj)}
assert classify(row, "test", obj, output, [src], True)[0] == "candidate"
assert classify(row, "changed", obj, output, [src], False)[0] == "preflight"
assert classify(row, "test", obj, output, [src.with_suffix(".missing")], False)[0] == "missing-input"
assert classify(dict(row, object="changed"), "test", obj, output, [src], True)[0] == "compile"
assert classify(dict(row, ir="changed"), "test", obj, output, [src], True)[0] == "preflight"
# An unchanged write must complete under the read-only audit hook.
module["REBUILD"]["save"](src, src.read_bytes())
# Seeded IR is reusable only for the exact program, output and toolchain.
# There must be no object hit until the backend has actually run.
seed = module["REBUILD"]["seed_checked"]
base = ROOT / "synthetic-work/build"
saved = {}
with patch.dict(seed.__globals__, save=lambda p, data: saved.update({p: data})):
    name, record = seed(base, "test", src, src.read_bytes(), output.read_text())
    assert name == "emacs/primitives.o" and len(saved) == 1
    assert saved[base / "emacs/primitives.native.ll"] == output.read_bytes()
    assert record["source"] == row["source"] and record["ir"] == row["ir"]
    assert classify(record, "test", obj, output, [src], True)[0] == "compile"
    assert classify(record, "other", obj, output, [src], True)[0] == "preflight"
    assert classify(record, "test", obj, src, [src], True)[0] == "preflight"
    assert classify(record, "test", obj, output, [src, obj], True)[0] == "preflight"
    assert seed(base, "test", ROOT / "core/eval.lisp", b"unpatched", "ignored") is None
    for ty in (b"[0 x i8]", b"[0 x ptr]"):
        program = b'(global "@table" constant "' + ty + b'" "external" "align 8")\n'
        assert seed(base, "test", ROOT / "core/use.lisp", program, "unchecked") is None
    assert len(saved) == 1
    assert seed(base, "test", ROOT / "core/owner.lisp",
                program.replace(b"[0 x", b"[8 x"), "verified")
    assert len(saved) == 2

kit_driver = module["KIT"]
work = ROOT / "synthetic-work"
def extract_command(args):
    calls.append(args)
    return b"selected commands"


with patch.dict(kit_driver["verify_bundle"].__globals__, run=lambda *a, **kw: calls.append(a)), \
     patch.dict(kit_driver["REBUILD"], save=lambda path, data: saved.update({path: data})), \
     patch("tempfile.TemporaryDirectory", return_value=contextlib.nullcontext(work / "stage")), \
     patch.object(Path, "rename") as renamed, \
     patch("subprocess.check_output", extract_command), patch.object(Path, "mkdir"):
    calls = []
    with contextlib.redirect_stdout(io.StringIO()):
        kit_driver["verify_bundle"](work, "31-abc")
    assert any("extract-editor" in cmd for cmd in calls)
    assert saved[work / "stage/editor/commands.el"] == b"selected commands"
    renamed.assert_called_once_with(work / "editor")
    assert any("eln-strict" in cmd for cmd in calls)
    with patch.object(Path, "is_dir", return_value=True), contextlib.redirect_stdout(io.StringIO()):
        kit_driver["verify_bundle"](work, "31-abc")
    assert any("extract-editor-ir" in cmd for cmd in calls)
    assert saved[work / "stage/editor/commands.lisp"] == b"selected commands"
    assert not any("run" in cmd or "emit-lispect" in cmd for cmd in calls)
    assert any("codesign" in cmd for cmd in calls)
    assert not any(ROOT / "tools/emacs-tree.py" in cmd for cmd in calls)
    calls.clear()
    with patch.object(Path, "is_file", return_value=True), patch.object(Path, "is_dir", return_value=True):
        kit_driver["check_mixed"](work, 3)
    assert len(calls) == 1 and calls[0][1] == ROOT / "tools/emacs-tree.py"
    assert calls[0][-3:] == (work / "eln", "3", "1")
# Check the same dependency graph used by the scheduler and dry-run plan.
group = work / "core"
reader = group / "reader.lisp"
provider = group / "provider.lisp"
other = group / "other.lisp"
catalog = {
    reader: b'(global "@bytes" constant "[0 x i8]" "external" "" "align 1")\n',
    provider: b'(global "@bytes" constant "[8 x i8]" "" "zeroinitializer")\n',
    other: b'(global "@bytes" constant "[2 x i8]" "internal" "zeroinitializer")\n',
}
rebuild = module["REBUILD"]
with patch.object(Path, "is_file", lambda p: p in catalog), \
     patch.object(Path, "open", lambda p, mode, **kwargs: io.BytesIO(catalog[p])):
    names = ["reader.o", "other.o", "provider.o"]
    jobs = list(rebuild["unit_sources"](group, names))
    assert [j[1] for j in jobs] == [[reader, provider], [other], [provider]]
    _, paths, edge, imports = jobs[0]
    bind = rebuild["bind_arrays"]
    pair = imports.copy()
    pair[b"@more"] = imports[b"@bytes"]
    both = catalog[reader] + catalog[reader].replace(b"@bytes", b"@more")
    tail = b'(native ("@body") ... )\n'
    expected = both.replace(b')\n', b' (provided-array constant "[8 x i8]"))\n')
    assert bind(both + tail, pair) == expected + tail
    assert bind(both.rstrip(), pair) == expected.rstrip()
    for invalid in (tail + both, both.replace(b"external", b"internal"), both.replace(b"0 x", b"8 x")):
        try:
            bind(invalid, pair)
        except ValueError as exc:
            assert "Array import changed" in str(exc)
        else:
            raise AssertionError("accepted changed array declarations")
    tasks = [rebuild["Job"](group / n, None, inputs, None, [], refs)
             for n, inputs, _, refs in jobs]
    reads = []
    def keys():
        declarations = {}
        with patch.object(Path, "read_bytes", lambda p: reads.append(p) or catalog[p]):
            values = [rebuild["job_key"]("test", t.sources, t.links, declarations) for t in tasks]
        rebuild["verify_array_links"](tasks, declarations)
        return values
    baseline = keys()
    assert reads == [reader, other, provider]
    catalog[provider] += b'; unrelated edit\n'
    changed = keys()
    assert baseline[:2] == changed[:2] and baseline[2] != changed[2]
    no_binding = [t._replace(links={}) for t in tasks]
    try:
        rebuild["verify_array_links"](no_binding, {
            p: rebuild["array_declarations"](io.BytesIO(content)) for p, content in catalog.items()})
    except ValueError as exc:
        assert "bindings changed" in str(exc)
    else:
        raise AssertionError("accepted new provider after planning")
    def lower(cmd, **options):
        assert cmd == ["compiler", "-"]
        assert options["input"] == catalog[reader].rstrip()[:-1] + b' (provided-array constant "[8 x i8]"))\n'
        return b"checked"
    with patch("subprocess.check_output", lower):
        assert rebuild["lower_unit"]("compiler", paths, edge, imports) == b"checked"
    catalog[provider] = catalog[provider].replace(b"8 x", b"9 x")
    try:
        keys()
    except ValueError as exc:
        assert "bindings changed" in str(exc)
    else:
        raise AssertionError("accepted stale array dependency after compilation")
    updated = list(rebuild["unit_sources"](group, names))[0][3]
    with patch.object(Path, "read_bytes", lambda p: catalog[p]):
        assert rebuild["job_key"]("test", paths, updated) != baseline[0]
        assert classify({"source": baseline[0]}, "test", obj, output, paths, False, updated)[0] == "preflight"
    try:
        rebuild["lower_unit"]("compiler", paths, edge, imports)
    except ValueError as exc:
        assert "provider changed" in str(exc)
    else:
        raise AssertionError("accepted changed provider")
    catalog[other] = catalog[provider]
    try:
        list(rebuild["unit_sources"](group, names))
    except ValueError as exc:
        assert "Ambiguous" in str(exc)
    else:
        raise AssertionError("accepted duplicate providers")
    assert not rebuild["array_links"]([reader])
print("External array dependencies, changed and duplicate providers and missing sizes passed")

# An unchanged lowering must not lose an already compiled object when
# another job fails the preflight barrier. No backend process may start.
import json
from hashlib import sha256
from types import SimpleNamespace

tasks, cached, store = [], {}, {}
for stem in ("stable", "broken"):
    source = group / (stem + ".lisp")
    assembly = base / (stem + ".s")
    binary = base / (stem + ".o")
    store[source] = b"edited"
    store[assembly] = b"same assembly"
    store[binary] = b"cached object"
    ir = sha256(store[assembly]).hexdigest()
    command = ["as"]
    cached[binary.name] = dict(source="previous", ir=ir,
                               backend=module["key"](["backend", command, assembly.name, ir]),
                               object=sha256(store[binary]).hexdigest())
    tasks.append(rebuild["Job"](binary, assembly, [source], lambda: b"same assembly", command))
with patch.object(Path, "read_bytes", lambda p: store[p]):
    fresh = dict(source=rebuild["job_key"]("version", tasks[0].sources), ir=cached["stable.o"]["ir"])
rebuild["retain_backend"](fresh, cached["stable.o"])
assert fresh["object"] == cached["stable.o"]["object"] and fresh["source"] != "previous"
changed = dict(source="new", ir="different")
rebuild["retain_backend"](changed, cached["stable.o"])
assert "object" not in changed and "backend" not in changed
store[base / "native.json"] = json.dumps(cached).encode()
def fail():
    raise ValueError("bad definition")

scheduler = rebuild["run_jobs"]
with patch.dict(scheduler.__globals__, frontend_key=lambda _: "version", toolchain=lambda _: "backend",
                save=lambda path, data: store.update({path: data})), \
     patch.object(Path, "is_file", lambda p: p in store), patch.object(Path, "read_bytes", lambda p: store[p]), \
     patch.object(Path, "read_text", lambda p: store[p].decode()), \
     patch.object(Path, "stat", lambda p: SimpleNamespace(st_size=len(store[p]))), \
     contextlib.redirect_stderr(io.StringIO()), contextlib.redirect_stdout(io.StringIO()):
    try:
        scheduler(base, [tasks[0], tasks[1]._replace(lower=fail)], 2, [])
    except ValueError as exc:
        assert "preflight failed" in str(exc)
    else:
        raise AssertionError("accepted a failed native preflight")
    state = json.loads(store[base / "native.json"])
    assert state["stable.o"]["object"] == cached["stable.o"]["object"]
    assert "object" not in state["broken.o"]
    _, verified = scheduler(base, tasks[:1], 1, [])
    assert verified == {"stable.o": cached["stable.o"]["object"]}
    store[base / "native.json"] = json.dumps({"stable.o": fresh}).encode()
    _, verified = scheduler(base, [tasks[0]._replace(lower=fail)], 1, [])
    assert verified == {"stable.o": cached["stable.o"]["object"]}
print("Unchanged lowering retained its verified object across an unrelated preflight failure")

if len(sys.argv) == 3:
    kit, work = (Path(p).resolve() for p in sys.argv[1:])
    counts = module["plan"](kit, work, True)
    is_file = Path.is_file
    with contextlib.redirect_stdout(io.StringIO()), patch.object(
            Path, "is_file", lambda p: work not in p.parents and is_file(p)):
        fresh = module["plan"](kit, work)
    assert fresh["preflight"] == sum(counts.values())
print("Native plan passed without filesystem writes or subprocesses")
