"""Resume failed bytecode capture and library generation without a real build."""
from collections import Counter
from io import BytesIO, StringIO
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
from types import SimpleNamespace
from unittest.mock import patch


def readonly(event, args):
    if event == "open" and args[2] & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC):
        raise AssertionError(event)
    if event in {"subprocess.Popen", "os.system", "os.mkdir", "os.rename", "os.remove", "os.rmdir"}:
        raise AssertionError(event)


sys.addaudithook(readonly)
root = Path(__file__).resolve().parents[1]
kit = runpy.run_path(str(root / "tools/emacs-kit.py"))
dest = Path("/virtual/compiled")
project = Path("/virtual/kit")
build = dest / "build"
boot = build / "core/bootstrap-emacs"
checkpoint = build / "capture.pending"
early = [f"emacs-lisp/{n}.el" for n in ("macroexp", "cconv", "byte-opt", "bytecomp")]
names = early + [f"extra/{i}.el" for i in range(1636)]
files = {dest / "native.complete": str(project).encode(), project / "bytecode.txt": "\n".join(names).encode()}
files.update({build / "lisp" / name: b"source" for name in names})
calls = Counter()


def save(p, data):
    files[p] = data.encode() if isinstance(data, str) else data


def invoke(program, *args, env, **kwargs):
    if program == "./temacs":
        calls["bootstrap"] += 1
        save(boot.with_suffix(".pdmp"), "dump")
        return
    assert program == boot and env["LISPECT_INITIALIZERS"] == "1"
    inputs = args[args.index("batch-byte-compile") + 1:]
    site = Path(env["LISPECT_SITES"])
    initial = build / "runtime/library-packets.el" in args
    key = ("early-" if initial else "") + site.stem
    calls[key] += 1
    if key == "early-0002" and calls[key] == 1:
        raise subprocess.CalledProcessError(2, "early")
    if env["LISPECT_REPLAY"]:
        save(Path(env["LISPECT_REPLAY"]), b"compiled")
    else:
        for source in inputs:
            save(source.with_suffix(".elc"), b"compiled")
    if not initial:
        save(site, "")
        if key == "0007" and calls[key] == 1:
            raise subprocess.CalledProcessError(2, "failed batch")
        if key != "0009" or calls[key] > 1:
            save(site.with_suffix(".tsv.init"), "")


def fingerprint(inputs, exclude):
    assert dest in inputs and project in inputs and exclude == checkpoint
    return sorted((str(p), v.hex()) for p, v in files.items() if p != exclude)


def select(*args):
    calls["preload"] += 1
    return "31_1_90-feed"


def generate(*args):
    calls["libraries"] += 1
    if calls["libraries"] == 1:
        raise ValueError("late initializer")


def finish(*args):
    assert checkpoint not in files and files[build / "strict.pending"] == b"31_1_90-feed"
    calls["finish"] += 1


retry = kit["finish"]
with patch.dict(retry.__globals__, run=invoke, finish=finish, prepare_preloads=select,
                stage_libraries=generate, capture_sites=lambda *a, **kw: {}), \
     patch.dict(kit["PLAN"], save=save), patch("runpy.run_path", return_value={"fingerprint": fingerprint}), \
     patch.object(Path, "mkdir"), patch.object(Path, "open", lambda *a: BytesIO()), \
     patch.object(Path, "is_file", lambda p: p in files), patch.object(Path, "exists", lambda p: p in files), \
     patch.object(Path, "is_dir", lambda p: p in (build / "runtime", build / "lispect-elisp")), \
     patch.object(Path, "is_symlink", return_value=False), patch.object(Path, "unlink", lambda p, **kw: files.pop(p, None)), \
     patch.object(Path, "read_text", lambda p: files[p].decode()), patch.object(Path, "read_bytes", lambda p: files[p]), \
     patch.object(Path, "stat", lambda p: SimpleNamespace(st_size=len(files[p]))), \
     patch("shutil.copy2", lambda src, dst: save(dst, "executable")):
    try:
        kit["dump"](project, dest, 3)
    except subprocess.CalledProcessError:
        assert json.loads(files[checkpoint])["progress"]["early"] == 2
    else:
        raise AssertionError("ignored failed compiler bootstrap")
    try:
        retry(dest, 3)
    except ValueError as exc:
        assert "0007:" in str(exc) and "0009:" in str(exc), exc
        assert len(json.loads(files[checkpoint])["progress"]["done"]) == 166
    else:
        raise AssertionError("ignored failed or incomplete capture")
    assert build / "lisp/extra/30.elc" not in files and build / "lisp/extra/50.elc" not in files
    assert build / "lisp/extra/40.elc" in files
    assert build / "sites/0007.tsv" not in files
    before = calls.copy()
    retry(dest, 1, plan=True)
    files[boot] = b"changed"
    try:
        retry(dest, 1)
    except ValueError as exc:
        assert "changed since failure" in str(exc)
    else:
        raise AssertionError("resumed after changed executable")
    assert calls == before
    files[boot] = b"executable"
    try:
        retry(dest, 1)
    except ValueError as exc:
        assert str(exc) == "late initializer"
    else:
        raise AssertionError("ignored failed library generation")
    assert calls - before == Counter({"0007": 1, "0009": 1, "preload": 1, "libraries": 1})
    before = calls.copy()
    retry(dest, 4)
    assert calls - before == Counter({"libraries": 1, "finish": 1})
    assert calls["bootstrap"] == 1 and calls["preload"] == 1
print("1,640 simulated files, 166/168 batches reused, no second bootstrap or preload")

# A failed publication must leave no partial slot table in the build.
from contextlib import contextmanager

stage = build / "stage"
tree = {}
products = ("libraries", "library-patches", "staged", "initializers.tsv", "libraries.tsv")


@contextmanager
def temporary(dir):
    assert dir == build
    try:
        yield stage
    finally:
        for path in list(tree):
            if stage in path.parents:
                del tree[path]


def generate_files(directory, out, captures, jobs, ranges, *, output_root):
    assert directory == build and out == stage / "staged" and output_root == stage
    for name in products:
        tree[stage / name] = name


def rename(source, target):
    if target == build / "initializers.tsv" and fail:
        raise OSError("simulated publication error")
    assert target not in tree
    tree[target] = tree.pop(source)


with patch.dict(kit["stage_libraries"].__globals__, prepare_libraries=generate_files), \
     patch("tempfile.TemporaryDirectory", temporary), patch("os.path.lexists", lambda p: p in tree), \
     patch.object(Path, "iterdir", lambda p: iter(list(tree))), patch.object(Path, "rename", rename):
    fail = True
    try:
        kit["stage_libraries"](build, {}, 1, {})
    except OSError:
        assert not tree
    else:
        raise AssertionError("Published incomplete slots")
    fail = False
    kit["stage_libraries"](build, {}, 1, {})
    assert tree == {build / name: name for name in products}
print("Library generation rolled back incomplete slot tables before retry")

# A one-library retry can move its initializer out of another capture batch.
# Inject failures at each publication boundary, including the bytecode rename.
from hashlib import sha256

def check_replay():
    name = "a.el"
    target = build / "lisp/a.elc"
    batch = build / "sites/0001.tsv"
    previous = build / "sites/0003.tsv.init"
    init = batch.with_suffix(".tsv.init")
    replay = stage / "output.elc"
    records = stage / "sites/retry.tsv"
    packets = records.with_suffix(".tsv.init")
    body, call = b"new function", b"new initializer"
    raw = body + call
    row = f"a.el\tf\t0\t{len(body)}\t{sha256(body).hexdigest()}\tsig\tform\n"
    packet = f"a.el\t{len(body)}\t{len(call)}\t{sha256(call).hexdigest()}\t1 1 192 135\n"
    old = {target: b"old", batch: "b.el\tkeep\na.el\told\n", previous: "a.el\told\nc.el\tkeep\n"}
    state = {}
    def move(src, dst):
        if dst == failure and not src.name.startswith("previous-"):
            raise OSError("replay interrupted")
        state[dst] = state.pop(src)
    def publish():
        kit["publish_replay"](name, replay, raw, records, batch, target, {previous})

    with patch.object(Path, "is_symlink", return_value=False), patch.object(Path, "exists", lambda p: p in state), \
         patch.object(Path, "read_text", lambda p: state[p]), patch.object(Path, "write_text", lambda p, s: state.update({p: s})), \
         patch.object(Path, "rename", move), patch.object(Path, "replace", move), \
         patch.object(Path, "unlink", lambda p, **kw: state.pop(p, None)):
        for failure in (batch, previous, init, target, None):
            state = {**old, replay: raw, records: row, packets: packet}
            try:
                publish()
            except OSError as exc:
                assert failure and str(exc) == "replay interrupted"
                assert {p: s for p, s in state.items() if stage not in p.parents} == old
            else:
                assert failure is None and state[target] == raw and state[init] == packet
                assert state[batch] == "b.el\tkeep\n" + row and state[previous] == "c.el\tkeep\n"
        for stale in (packet.replace("a.el", "x.el"), packet.replace(sha256(call).hexdigest(), "stale"),
                      packet.replace("1 1 192 135", "bad"),
                      f"a.el\t0\t{len(body)}\t{sha256(body).hexdigest()}\n"):
            state = {**old, replay: raw, records: row, packets: stale}
            before = state.copy()
            try:
                publish()
            except ValueError:
                assert state == before
            else:
                raise AssertionError("accepted invalid replay manifest")


check_replay()
print("Four replay failures restored bytecode and both manifests, four invalid captures rejected")


def check_preload_retry():
    # A single failed stage must not force another startup scan or append
    # a second copy of the already selected definitions.
    from hashlib import sha256
    events = Counter()
    progress = {}
    selected = build / "selected.sexp"
    base = '(base "base.el" ((0 . 0) nil nil))\n'
    extra = '(extra "extra.el" ((0 . 0) nil nil))\n'
    raw = b"\n(defalias 'extra #[0 code])"
    definitions = {"extra.el": [(0, len(raw), sha256(raw).hexdigest(), "extra", "((0 . 0) nil nil)",
                                 "(defun extra () t)")]}
    tree.clear()
    tree[build / "lisp/extra.elc"] = raw

    def scan(command, **kw):
        assert command[:4] == [boot, "-Q", "--batch", "-l"]
        assert command[4].name == "preload.el" and command[5:7] == [build, "--eval"]
        assert "comp-native-version-dir" in command[-1]
        events["scan"] += 1
        return "other bootstrap output\nLISPECT-ABI=31_1_90-deadbeef\n"

    def choose(*args):
        events["selection"] += 1
        if events["selection"] == 1:
            raise OSError("selection")
        tree[selected] = base
        tree[build / "captured.tsv"] = "0\t" + extra

    def extract(*args):
        events["extract"] += 1
        assert tree[selected] == base
        return b"(defun base () nil)\n"

    def publish(path, content):
        if path == selected:
            events["publish"] += 1
            if events["publish"] == 1:
                raise OSError("publish")
        tree[path] = content

    def runtime(*args):
        events["runtime"] += 1
        if events["runtime"] == 1:
            raise OSError("runtime")

    def site(folder, path, units):
        events["site"] += 1
        assert units == [Path("native-lisp/31_1_90-deadbeef/preloaded/lispect-preload-000.eln")]
        tree[folder / "site-load.el"] = "partial"
        if events["site"] == 1:
            raise OSError("site")
        tree[folder / "site-load.el"] = "complete"

    prepare = kit["prepare_preloads"]
    with patch.dict(prepare.__globals__, select_preloads=choose, extract=extract, prepare_runtime=runtime,
                    preload_inlines=lambda *args: None, write_site_load=site), \
         patch("subprocess.check_output", scan), patch.dict(kit["PLAN"], save=publish), \
         patch.object(Path, "read_text", lambda p: tree[p]), patch.object(Path, "read_bytes", lambda p: tree[p]), \
         patch.object(Path, "open", lambda *a: StringIO()), \
         patch("tempfile.TemporaryDirectory", temporary), patch("os.path.lexists", lambda p: p in tree), \
         patch.object(Path, "rename", rename):
        for label in ("selection", "publish", "runtime", "site"):
            try:
                prepare(build, {}, definitions, progress)
            except OSError as exc:
                assert str(exc) == label and build / "site-load.el" not in tree
                progress = json.loads(json.dumps(progress))
            else:
                raise AssertionError(f"missed {label} failure")
        assert prepare(build, {}, definitions, progress) == "31_1_90-deadbeef"
    assert events == Counter(scan=1, selection=2, extract=2, publish=2, runtime=2, site=2)
    assert tree[selected] == base + extra and tree[build / "site-load.el"] == "complete"
    assert tree[build / "lispect-preload-000.el"].count("(defun extra ") == 1


check_preload_retry()
print("Four preload failure stages retried with one bootstrap scan and no duplicate selection")
