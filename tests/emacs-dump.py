"""Exercise final dump failure and retry entirely in memory."""
from io import BytesIO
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
    if event in {"subprocess.Popen", "os.system", "os.mkdir", "os.rename", "os.remove",
                 "os.rmdir", "os.link", "os.symlink"}:
        raise AssertionError(event)


sys.addaudithook(readonly)
root = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(root / "tools/emacs-kit.py"))
finish = driver["finish"]
dest = Path("/virtual/compiled")
build = dest / "build"
pending = build / "strict.pending"
version = "31_1_90-deadbeef"
preloads = build / "staged/preloaded"
local = build / "native-lisp" / version / "preloaded"
hook = build / "lisp/site-load.el"
contents = dest / "Lispect.app/Contents"
units = contents / "Frameworks/native-lisp" / version
files = {pending: version.encode(), preloads: b"ELN directory", build / "staged": b"stage",
         build / "site-load.el": b"startup", build / "core/temacs": b"binary"}
calls = []


def move(src, dst):
    assert dst not in files
    for path in list(files):
        if path == src or src in path.parents:
            files[dst / path.relative_to(src)] = files.pop(path)


def link(src, dst):
    assert dst not in files
    files[dst] = files[src]


def invoke(program, *args, **kwargs):
    calls.append(program)
    if program == "cp":
        assert args[0] == "-cp"
        link(args[1], args[2])
    elif program == "./temacs":
        assert files[local] == b"ELN directory" and preloads not in files
        assert files[hook] == b"startup" and units not in files and pending in files
        assert args[args.index("--eln-dest") + 1] == str(contents / "Frameworks") + "/"
        if calls.count(program) == 1:
            raise subprocess.CalledProcessError(1, program)
        if calls.count(program) == 3:
            files[build / "core/emacs.pdmp"] = b"dump"
    else:
        assert program == "codesign"


def check(*args):
    assert files[preloads] == b"ELN directory"
    assert local not in files and hook not in files


def publish(*args):
    calls.append("publish")
    driver["publish_libraries"](*args)


def copy(src, dst):
    files[dst] = b"partial"
    if calls.count("publish") == 1:
        raise OSError("interrupted library copy")
    files[dst] = files[src]


patch_file = build / "library-patches/patched.elc"
files[patch_file] = b"patched"
files[build / "bytecode.txt"] = b"patched.el\noriginal.el\n"
files[build / "lisp/original.elc"] = b"original"
receipt = build / "bundle.pending"
with patch.dict(finish.__globals__, run=invoke, publish_libraries=publish,
                bundle_key=lambda *args: "known", verify_bundle=lambda *_: calls.append("verify")), \
     patch.dict(driver["PLAN"], compile_units=check, save=lambda path, data: files.update({path: data.encode()})), \
     patch("shutil.copy2", copy), \
     patch.object(Path, "is_symlink", lambda _: False), patch.object(Path, "is_file", lambda p: p in files), \
     patch.object(Path, "is_dir", lambda p: p in files), patch.object(Path, "exists", lambda p: p in files), \
     patch.object(Path, "read_text", lambda p: files[p].decode()), patch.object(Path, "read_bytes", lambda p: files[p]), \
     patch.object(Path, "stat", lambda p: SimpleNamespace(st_size=len(files[p]))), \
     patch.object(Path, "mkdir"), patch.object(Path, "rename", move), patch.object(Path, "unlink", lambda p, **kw: files.pop(p)), \
     patch.object(Path, "open", lambda *_: BytesIO()), patch("os.path.lexists", lambda p: p in files), \
     patch("os.link", link), patch.object(Path, "symlink_to", lambda p, target, **kw: link(target, p)):
    for exc in (subprocess.CalledProcessError, ValueError):
        try:
            finish(dest, 2)
        except exc:
            pass
        else:
            raise AssertionError("accepted invalid dump")
        check()
        assert pending in files and units not in files and "publish" not in calls
    try:
        finish(dest, 2)
    except OSError as exc:
        assert str(exc) == "interrupted library copy"
    else:
        raise AssertionError("accepted incomplete library set")
    check()
    assert pending in files and receipt in files and files[patch_file] == b"patched"
    assert not any(contents in path.parents for path in files)
    finish(dest, 2)
    assert receipt not in files and calls.count("./temacs") == 3
    assert files[contents / "Resources/lisp/patched.elc"] == b"patched"
    assert files[contents / "Resources/lisp/original.elc"] == b"original"
    assert pending not in files and build / "strict.complete" in files
    assert files[units / "preloaded"] == files[local] == b"ELN directory"
    assert files[contents / "MacOS/libexec/Emacs.pdmp"] == b"dump"
    assert calls.count("cp") == 5 and calls[-3:] == ["publish", "codesign", "verify"]
print("Dump and partial library failures rolled back, packaging retry skipped the dump")


def exercise_link():
    from contextlib import contextmanager

    scratch = dest / "scratch"
    marker = dest / "native.pending"
    complete = dest / "native.complete"
    obj = build / "core/alloc.o"
    app = dest / "Lispect.app"
    initial = {marker: "kit", obj: "verified"}
    tree = dict(initial)
    tools = {name: folder for name, folder in driver["PROGRAMS"].items() if folder}
    events = []
    installed = {}

    @contextmanager
    def temporary(dir):
        assert dir == dest
        try:
            yield str(scratch)
        finally:
            for path in list(tree):
                if scratch in path.parents:
                    del tree[path]

    def stage(kit, candidate, inputs, *_):
        events.append("projection")
        assert all(tree[scratch / "helpers" / name] == name for name in tools)
        tree[candidate] = "bundle"
        tree[inputs / "lisp"] = "sources"
        if fault == "projection":
            raise ValueError("projection")
        if fault == "collision":
            tree[candidate / "Contents/MacOS/bin/emacsclient"] = "existing"

    def do_link(work, output, flags, helpers, jobs, verified):
        events.append("link")
        assert tree == initial and output == scratch / "helpers"
        assert verified == tree[obj] and work == build
        tree.update({output / name: name for name in tools})
        if fault == "link":
            raise ValueError("link")

    def rename(src, dst):
        if src.parent == scratch / "helpers":
            assert dst == scratch / app.name / "Contents/MacOS" / tools[src.name] / src.name
            assert dst not in tree
            installed[src.name] = tree.pop(src)
            return
        if fault == "marker" and dst == complete:
            raise ValueError("marker")
        assert dst not in tree
        tree[dst] = tree.pop(src)

    action = driver["stage_link"]
    with patch.dict(action.__globals__, stage_inputs=stage, link=do_link), \
         patch("tempfile.TemporaryDirectory", temporary), patch.object(Path, "mkdir"), \
         patch.object(Path, "iterdir", lambda p: [q for q in tree if q.parent == p]), \
         patch.object(Path, "symlink_to", lambda p, target: tree.update({p: target})), \
         patch("os.path.lexists", lambda p: p in tree), patch.object(Path, "rename", rename):
        for fault in ("projection", "link", "collision", "marker", None):
            events.clear()
            installed.clear()
            try:
                action(Path("/kit"), dest, {"link": []}, 2, [], None, "verified", marker)
            except ValueError as exc:
                reason = "Unexpected packaged helper: emacsclient" if fault == "collision" else fault
                assert fault and str(exc) == reason and tree == initial
            else:
                assert installed == {name: name for name in tools}
                assert fault is None and tree == {complete: "kit", obj: "verified", app: "bundle",
                                                  build / "etc": contents / "Resources/etc",
                                                  build / "lisp": "sources"}
            assert events == (["link"] if fault == "link" else ["link", "projection"])


exercise_link()
print("Projection, link and marker failures retained the pending build and verified objects")


def exercise_link_commands():
    core = build / "core"
    helpers = dest / "temporary/helpers"
    archive = build / "libgnu.a"
    flags = {p: ["-l" + p] for p in driver["PROGRAMS"]}
    events = []

    def invoke(*cmd, cwd):
        if cmd[0] == "clang" and cwd == build / "helpers":
            name = cmd[-1].name
            inputs = [name + ".o"] + (["pop.o"] if name == "movemail" else [])
            folder = build if name == "make-fingerprint" else helpers
            assert cmd == ("clang", "-arch", "arm64", *inputs, archive, *flags[name], "-o", folder / name)
            events.append(name)
            return
        assert cwd == core
        if cmd[0] == "clang":
            assert cmd[4:] == ("-o", "temacs", "core.o", "eval.o", "alloc.o", *driver["PORTS"],
                               archive, "-framework", "AppKit", "-Wl,-map,../link.map")
            events.append("temacs")
        elif cmd[0] == build / "make-fingerprint":
            assert cmd[1:] == ("temacs",) and "temacs" in events and "make-fingerprint" in events
            events.append("fingerprint")
        else:
            assert cmd == ("codesign", "--force", "--sign", "-", "temacs")
            assert events[-1] == "fingerprint"
            events.append("signature")

    action = driver["link"]
    files = {archive: "lib", core / "temacs": "exe", build / "link.map": "map",
             build / "make-fingerprint": "fingerprint"}
    with patch.dict(action.__globals__, run=invoke), patch.dict(
            driver["REBUILD"], bootstrap_links=lambda *args: (archive, None),
            digest=lambda path: files[path], save=lambda path, data: files.update({path: data}),
            objects=lambda folder: ["eval.o", "alloc.o"]), \
            patch.object(Path, "is_file", lambda p: p in files), \
            patch.object(Path, "read_text", lambda p: files[p].decode()), \
            patch("os.access", return_value=True):
        action(build, None, ["-framework", "AppKit"], flags, 3, "verified")
        assert sorted(events[:-2]) == ["make-fingerprint", "temacs"]
        assert events[-2:] == ["fingerprint", "signature"]
        events.clear()
        action(build, helpers, ["-framework", "AppKit"], flags, 3, "verified")
        assert sorted(events) == sorted(name for name, folder in driver["PROGRAMS"].items() if folder)
        events.clear()
        files[core / "temacs"] = "modified"
        action(build, helpers, ["-framework", "AppKit"], flags, 3, "verified")
    assert sorted(events[:-2]) == sorted({"temacs", *driver["PROGRAMS"]} - {"make-docfile"})
    assert events[-2:] == ["fingerprint", "signature"]


exercise_link_commands()
print("Verified five packaged helper destinations, build-only fingerprint tool and native signature order")


def exercise_signing():
    from contextlib import contextmanager
    import json

    receipt = build / "bundle.pending"
    complete = build / "strict.complete"
    scratch = dest / "verify-stage"
    candidate = contents / "MacOS/Emacs"
    tree = {pending: version.encode(), candidate: b"candidate"}
    events = []

    @contextmanager
    def temporary(dir):
        assert dir == dest
        try:
            yield scratch
        finally:
            for p in list(tree):
                if scratch in p.parents:
                    del tree[p]

    def rename(src, dst):
        assert dst not in tree
        for p in list(tree):
            if src == p or src in p.parents:
                tree[dst / p.relative_to(src)] = tree.pop(p)

    def save(p, data):
        tree[p] = data.encode() if isinstance(data, str) else data

    def command(tool, *args, **kw):
        assert pending in tree and complete not in tree
        if tool == "codesign":
            op = args[0]
        elif tool == driver["BIN"] / "lispect-emacs":
            assert args[0] == "eln-strict"
            op = "editor"
            save(args[2], b"commands")
        else:
            assert tool == candidate
            op = args[3].name
            if op == "emacs-editor.el":
                assert tree[Path(kw["env"]["LISPECT_EDITOR_ELN"])] == b"commands"
        events.append(op)
        if op == fault:
            raise subprocess.CalledProcessError(1, tool)

    with patch.dict(finish.__globals__, run=command, extract=lambda *_: b"source",
                    bundle_key=lambda *_: tree[candidate].decode()), \
         patch.dict(driver["REBUILD"], save=save), patch.dict(driver["PLAN"], save=save), \
         patch("tempfile.TemporaryDirectory", temporary), patch.object(Path, "mkdir"), \
         patch.object(Path, "is_file", lambda p: p in tree), patch.object(Path, "is_dir", lambda p: False), \
         patch.object(Path, "is_symlink", lambda p: False), patch.object(Path, "exists", lambda p: p in tree), \
         patch.object(Path, "read_text", lambda p: tree[p].decode()), patch.object(Path, "rename", rename), \
         patch.object(Path, "unlink", lambda p: tree.pop(p)), patch("os.path.lexists", lambda p: p in tree):
        for fault in ("--force", "emacs-editor.el", None):
            try:
                if not events:
                    driver["complete_bundle"](dest, version, "sign")
                else:
                    finish(dest, 1)
            except subprocess.CalledProcessError:
                assert fault and events[-1] == fault and complete not in tree
                assert not any(dest / "editor" in p.parents or scratch in p.parents for p in tree)
                assert json.loads(tree[receipt])["phase"] == ("sign" if fault == "--force" else "verify")
                old = events.copy()
                finish(dest, 1, plan=True)
                tree[candidate] = b"changed"
                try:
                    finish(dest, 1)
                except ValueError as exc:
                    assert "inputs changed" in str(exc)
                else:
                    raise AssertionError("Changed app accepted")
                assert events == old
                tree[candidate] = b"candidate"
            else:
                assert fault is None and complete in tree and pending not in tree and receipt not in tree
                assert tree[dest / "editor/commands.eln"] == b"commands"
                assert events.count("--force") == events.count("--verify") == 2


exercise_signing()
print("Signing failure, editor failure, changed app rejection and verification-only retry passed")
