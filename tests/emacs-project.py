"""Exercise runtime packaging and reconstruction using only in-memory outputs."""
from io import BytesIO
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
import runpy

root = Path(__file__).resolve().parents[1]
kit = runpy.run_path(str(root / "tools/emacs-kit.py"))
install = runpy.run_path(str(root / "tools/emacs-install.py"))
transport = runpy.run_path(str(root / "tests/emacs-transport.py"))
project = Path("/virtual/project")
work = Path("/virtual/compiled")
build = work / "build"
runtime = project / "runtime"
paths = {}
original = Path.read_bytes


def save(path, data):
    assert project in path.parents or build in path.parents
    paths[path] = data.encode() if isinstance(data, str) else bytes(data)


def translate(tool, mode, sources):
    with patch("subprocess.check_output", transport["compiler"]):
        return transport["PLAN"]["translate_packets"]("source", mode, sources)


def rejects(action):
    try:
        action()
    except (ValueError, SystemExit):
        return
    raise AssertionError("accepted an incomplete or mixed project")


def read(path):
    return paths[path] if path in paths else original(path)


with patch.dict(kit["PLAN"], save=save, translate_packets=translate), \
     patch.dict(kit["REBUILD"], save=save), patch.object(Path, "mkdir"), \
     patch("shutil.copyfile", lambda src, dest: save(dest, original(src))):
    kit["bundle_runtime"](project)
assert len(paths) == 16
assert all(p.suffix == ".lisp" for p in paths)
assert paths[runtime / "memory.lisp"] == (root / "compiler/emacs-memory.lisp").read_bytes()
assert all((root / "emacs" / (n + ".lisp")).read_bytes() in paths[runtime / "emacs.lisp"]
           for n in kit["HEAP_SOURCES"])

with patch.dict(kit["PLAN"], save=save, translate_packets=translate), \
     patch.dict(kit["REBUILD"], save=save), patch.object(Path, "mkdir"), \
     patch.object(Path, "read_bytes", read):
    kit["project_hooks"](runtime, build)
for n in kit["HOOKS"]:
    assert paths[build / "runtime" / (n + ".el")] == (root / "emacs" / (n + ".el")).read_bytes()

with patch.object(Path, "is_dir", lambda p: p == build / "runtime"), \
     patch.object(Path, "is_symlink", lambda p: False), \
     patch.object(Path, "is_file", lambda p: p in paths), \
     patch.object(Path, "stat", lambda p: SimpleNamespace(st_size=len(paths[p]))), \
     patch.object(Path, "rglob", lambda p, pattern: [q for q in paths if p in q.parents and q.match(pattern)]), \
     patch.object(Path, "open", lambda p, *a: BytesIO(paths[p])), \
     patch.object(Path, "read_bytes", lambda p: paths[p]), \
     patch.object(Path, "read_text", lambda p: paths[p].decode()):
    config = {"runtime": kit["RUNTIME_FORMAT"]}
    assert kit["runtime_inputs"](project, config) == runtime
    kit["verify_hooks"](runtime, build)
    assert kit["hook_source"](build, "preload.el") == build / "runtime/preload.el"
    assert install["startup_source"](work) == paths[build / "runtime/site-start.el"]
    for name in ("defun-abi.lisp", "hooks/library-loader.lisp"):
        removed = paths.pop(runtime / name)
        rejects(lambda: kit["runtime_inputs"](project, config))
        paths[runtime / name] = removed
    paths[build / "runtime/preload.el"] += b"modified"
    rejects(lambda: kit["verify_hooks"](runtime, build))
    paths[build / "runtime/site-start.el"] += b"changed"
    rejects(lambda: install["startup_source"](work))
    del paths[build / "runtime/site-start.el"]
    rejects(lambda: install["startup_source"](work))

jobs = list(kit["port_jobs"](project, build / "core", runtime))
assert len(jobs) == 5
assert all(project in src.parents for job in jobs for src in job.sources)
commands = []
with patch("subprocess.check_output", lambda cmd, **kw: commands.append(cmd) or b"assembly"):
    for job in jobs[:3]:
        assert runtime / "memory.lisp" in job.sources
        job.lower()
assert [cmd[1] for cmd in commands] == ["assembly", "posix-assembly", "emacs-base"]
assert all(cmd[-1] == runtime for cmd in commands)
packets = []


def lower_port(cmd, *, input, stderr):
    if cmd[0].name == "lispect-unit":
        assert cmd[1] == "-"
        packets.append(input)
    return b"ir"


with patch("subprocess.check_output", lower_port), patch.object(Path, "read_bytes", read), \
     patch.dict(kit["REBUILD"], save=save):
    before = set(paths)
    paths[project / "primitives.lisp"] = b"; generated"
    for job in jobs[3:]:
        assert job.lower() == b"irir"
    for packet, count in zip(packets, [26, 185]):
        assert packet.startswith(kit["NATIVE_HEADER"]) and packet.count(kit["NATIVE_HEADER"]) == 1
        assert b"(linkage " not in packet and packet.count(b"(native (") == count
    assert len(packets) == 2
    assert set(paths) - before == {project / "primitives.lisp"}
    paths[runtime / "closure-abi.lisp"] = b'(linkage "legacy")'
    rejects(jobs[-1].lower)
    paths[runtime / "defun-abi.lisp"] = b'(linkage "old")'
    assert jobs[-1].lower() == b"irir"
    assert packets[-1] == b'(linkage "old")\n(linkage "legacy")'
print("16 project runtime modules, 7 exact hook round trips and 5 project-local port jobs passed")

# Verify each staged/relocated startup from an isolated working directory.
from contextlib import nullcontext
import os
launches = []
scratch = "/virtual/work/tmp"
homes = [scratch + "/test-q", scratch + "/test-Q"]
with patch.dict(install["verify"].__globals__, run=lambda *cmd, **opts: launches.append((cmd, opts))), \
     patch.dict(os.environ, EMACSLOADPATH="/stale/lisp", EMACSNATIVELOADPATH="/stale/eln",
                LISPECT_STAGE_DIR=scratch,
                XDG_CONFIG_HOME="/user/config", LISPECT_INIT_AUDIT="/user/audit", INSIDE_EMACS="31.1"), \
     patch("tempfile.tempdir", "/old/system/tmp"), \
     patch("tempfile.TemporaryDirectory", side_effect=[nullcontext(h) for h in homes]) as temporary:
    install["verify"](work / "Lispect.app", project=True)
    assert [c.kwargs for c in temporary.call_args_list] == [{"dir": scratch}] * 2
assert len(launches) == 3 and launches[0][0][0] == "/usr/bin/codesign"
for (cmd, opts), home, mode in zip(launches[1:], homes, ["-q", "-Q"]):
    assert cmd[1] == mode and cmd[-1] == "project"
    assert opts["cwd"] == opts["env"]["HOME"] == home
    assert not {"EMACSLOADPATH", "EMACSNATIVELOADPATH", "XDG_CONFIG_HOME",
                "LISPECT_INIT_AUDIT", "INSIDE_EMACS"}.intersection(opts["env"])
print("Isolated -q and -Q startup command checks passed")

# The checkpoint covers the signed and tested staging copy. Failure to
# record it must leave the requested path unused.
stage_root = Path("/virtual/install/.stage")
destination = stage_root.parent / "Test.app"
staged = stage_root / destination.name
order = []


def verify_candidate(app, *, project):
    assert project
    order.append(("verify", app))


def checkpoint(app, project):
    assert project
    order.append(("save", app))
    if fail:
        raise ValueError("could not persist checkpoint")


with patch.dict(install["install"].__globals__, startup_source=lambda w: b"; site",
                check_port=lambda exe: None, verify=verify_candidate,
                run=lambda *cmd: order.append(("tool", cmd[0])),
                publish=lambda app, dst: order.append(("rename", app, dst))), \
     patch.object(Path, "resolve", lambda p: p), patch.object(Path, "is_file", return_value=True), \
     patch.object(Path, "is_dir", return_value=True), patch.object(Path, "is_symlink", return_value=False), \
     patch.object(Path, "mkdir"), patch.object(Path, "glob", return_value=[]), \
     patch.object(Path, "stat", return_value=SimpleNamespace(st_dev=3)), patch.object(Path, "write_bytes"), \
     patch("shutil.copyfile"), patch("os.path.lexists", return_value=False), \
     patch("tempfile.TemporaryDirectory", side_effect=lambda **kwargs: nullcontext(stage_root)):
    fail = True
    rejects(lambda: install["install"](work, destination, before_publish=checkpoint))
    assert order[-2:] == [("verify", staged), ("save", staged)]
    assert not any(op[0] == "rename" for op in order)
    order.clear()
    fail = False
    with patch("builtins.print"):
        install["install"](work, destination, before_publish=checkpoint)
    assert order[-4:] == [("verify", staged), ("save", staged), ("rename", staged, destination),
                          ("verify", destination)]
print("Simulated publication followed the checkpoint and preceded relocation verification")
