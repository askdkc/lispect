"""Check source reuse, stale data rejection and installation without any writes."""
from contextlib import redirect_stderr, redirect_stdout
from io import BytesIO, StringIO
import json
import os
from pathlib import Path
import runpy
import sys
from unittest.mock import patch


def read_only(event, args):
    if event == "open" and args[2] & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC):
        raise AssertionError(event)
    if event in {"subprocess.Popen", "os.system", "os.mkdir", "os.rename", "os.remove", "os.rmdir"}:
        raise AssertionError(event)


sys.addaudithook(read_only)
root = Path(__file__).resolve().parents[1]
driver = runpy.run_path(str(root / "tools/emacs-compile.py"))
source = Path(sys.argv[1]).resolve()
work = source.parent / "unused-cache-test"
output = source.parent / "unused-cache-test.app"
assert not work.exists() and not output.exists()
dest = work / "compiled"
kit = work / "kit"
receipt = work / "emacs-build.json"
bootstrap = root / "tools/lispect"
digest = driver["fingerprint"]
launcher = Path("/virtual/bin/emacs")
binary = Path("/virtual/Test Emacs.app/Contents/MacOS/Emacs")
dump = binary.parent / "libexec/Emacs.pdmp"
inputs = driver["bootstrap_inputs"]
images = {launcher: f'#!/bin/sh\nexec "{binary}" "$@"\n'.encode(), binary: b"Mach-O", dump: b"dump"}
with patch.object(Path, "open", lambda p, mode: BytesIO(images[p])), \
     patch.object(Path, "resolve", lambda p, **kw: p), patch.object(Path, "is_file", lambda p: p in images), \
     patch("os.access", lambda p, mode: p in images), \
     patch.object(Path, "lstat", lambda p: os.stat_result((0o100755, 1, 0, 1, 0, 0, len(images[p]), 0, 0, 0))):
    assert inputs(launcher) == [launcher, binary, dump] and inputs(binary) == [binary, dump]
    baseline = digest(inputs(launcher))
    for path in (binary, dump):
        previous = images[path]
        images[path] = b"X" * len(previous)
        assert digest(inputs(launcher)) != baseline
        images[path] = previous
    del images[dump]
    assert digest(inputs(launcher)) != baseline
    images[binary] = b'#!/bin/sh\nexec /virtual/bin/emacs "$@"\n'
    for missing in (False, True):
        if missing:
            del images[binary]
        try:
            inputs(launcher)
        except ValueError as exc:
            assert ("executable" if missing else "Cyclic") in str(exc)
        else:
            raise AssertionError("accepted unusable bootstrap launcher")
    images[launcher] = b'#!/bin/sh\nexec "$(which emacs)" "$@"\n'
    assert inputs(launcher) == [launcher]
print("Bootstrap binary and pdump changes detected without executing shell scripts")
compiler = driver["compiler_key"]()
assert compiler == driver["compiler_key"]()
with patch.dict(os.environ, LISPECT_PREBUILT=str(bootstrap)):
    selected = driver["compiler_key"]()
    with patch.dict(os.environ, LISPECT_PREBUILT="/bin/sh"):
        assert driver["compiler_key"]() != selected
    with patch.dict(os.environ, BOOT_HOST="/bin/sh"):
        assert driver["compiler_key"]() != selected
actual = digest([source])
assert actual != digest([source], source / "lisp/loadup.el")
data = {"version": 1, "source": str(source), "source_hash": actual,
        "bootstrap": str(bootstrap), "bootstrap_hash": digest([bootstrap]),
        "compiler": compiler, "kit": str(kit), "kit_hash": "converted",
        "audit": "audited", "installed": str(output), "installed_hash": "installed"}
files = {source: actual, bootstrap: data["bootstrap_hash"], kit: "converted",
         dest / "Lispect.app": "audited", output: "installed"}
commands, records = [], []
is_file, read_text, lexists = Path.is_file, Path.read_text, os.path.lexists
args = [str(source), "--work", str(work), "-o", str(output)]
existing = True


hash_calls = []


def fake_install(build, app, *, before_publish):
    commands.append(("install", build, app))
    before_publish(work / "stage.app", True)


driver["INSTALL"]["install"] = fake_install


def fake_hash(paths, exclude=None, *, published_as=None):
    if published_as:
        assert paths == [work / "stage.app"] and published_as == output
        return files[output]
    hash_calls.extend(paths)
    if paths[0] == dest / "Lispect.app":
        assert paths == [dest / "Lispect.app", dest / "editor/commands.eln"]
    return files[paths[0]]


def reject(key):
    old = data[key]
    data[key] = "changed"
    try:
        with redirect_stderr(StringIO()):
            driver["main"](args)
    except SystemExit as exc:
        assert exc.code == 2
    else:
        raise AssertionError(f"stale {key} accepted")
    finally:
        data[key] = old
    assert not commands and not records


with redirect_stdout(StringIO()), patch.dict(driver["compile_project"].__globals__, run=lambda *cmd: commands.append(cmd),
                record=lambda path, state: records.append((path, state)),
                compiler_key=lambda: compiler, fingerprint=fake_hash), \
     patch.object(Path, "is_file", lambda p: p == receipt or is_file(p)), \
     patch.object(Path, "mkdir"), \
     patch.object(Path, "read_text", lambda p: json.dumps(data) if p == receipt else read_text(p)), \
     patch("os.path.lexists", lambda p: existing if p == output else lexists(p)):
    driver["main"]([*args, "--plan"])
    assert not commands and not records
    driver["main"](args)
    assert commands == [("/usr/bin/codesign", "--verify", "--deep", "--strict", output)]
    commands.clear()
    for key in ("source_hash", "bootstrap_hash", "compiler", "kit_hash", "installed_hash"):
        reject(key)
    existing = False
    reject("audit")
    driver["main"](args)
    assert commands == [("install", dest, output)]
    assert len(records) == 2 and records[0][0] == receipt
    commands.clear()
    records.clear()
    data.pop("audit")
    driver["main"]([str(source), "--work", str(work), "--emit-lispect", str(kit)])
    assert not commands and not records
print("Verified reuse, publication-only retry and six invalidation paths passed")

# Simulate failure after the exclusive rename. The next request must neither
# copy the app again nor launch anything other than the exact staged bundle.
pending = dict(data, audit="audited")
pending.pop("installed")
pending.pop("installed_hash")
checks = []


def interrupted(build, app, *, before_publish):
    fake_install(build, app, before_publish=before_publish)
    raise OSError("startup after relocation failed")


def remember(path, state):
    assert path == receipt
    records.append(dict(state))


def reverify(app, *, project):
    assert os.environ["HOME"] == str(work / "tmp/home")
    checks.append((app, project))


is_dir = Path.is_dir
with patch.dict(driver["INSTALL"], install=interrupted, verify=reverify), \
     patch.dict(driver["compile_project"].__globals__, fingerprint=fake_hash, record=remember,
                compiler_key=lambda: compiler, run=lambda *cmd: commands.append(cmd)), \
     patch.object(Path, "mkdir"), patch.object(Path, "is_dir", lambda p: p == output or is_dir(p)), \
     patch.object(Path, "is_file", lambda p: p == receipt or is_file(p)), \
     patch.object(Path, "read_text", lambda p: json.dumps(records[-1] if records else pending)
                  if p == receipt else read_text(p)), \
     patch("os.path.lexists", lambda p: bool(records) if p == output else lexists(p)), \
     redirect_stdout(StringIO()) as log, redirect_stderr(StringIO()):
    try:
        driver["main"](args)
    except SystemExit as exc:
        assert exc.code == 2
    else:
        raise AssertionError("relocation failure was ignored")
    assert commands == [("install", dest, output)] and len(records) == 1
    assert records[0]["install_pending"]["hash"] == "installed" and "installed" not in records[0]
    commands.clear()
    driver["main"]([*args, "--plan"])
    assert "installed app verification only" in log.getvalue()
    for altered in (output, dest / "Lispect.app"):
        with patch.dict(files, {altered: "different"}):
            try:
                driver["main"](args)
            except SystemExit as exc:
                assert exc.code == 2
            else:
                raise AssertionError("changed app accepted after publication")
    assert not checks and not commands and len(records) == 1
    driver["main"](args)
    assert checks == [(output, True)] and not commands
    assert records[-1]["installed_hash"] == "installed" and "install_pending" not in records[-1]
records.clear()
print("Relocation failure resumed verification only, rejected changed bundles and skipped all copies")

# A failed native import must not be confused with a finished emitted kit.
class Partial(ValueError):
    snapshot = {"name": "configure-ab_cd123", "key": "recorded"}


def stop_import(*args, **kwargs):
    raise Partial("one translation failed")


def resume_import(src, project, path, jobs, generator, *, retry, compile_app, snapshot):
    assert snapshot == Partial.snapshot
    assert (src, project, path, generator) == (source, kit, work, bootstrap)
    assert retry and not compile_app
    files[kit] = "complete"


namespace = driver["compile_project"].__globals__
state = {k: v for k, v in data.items() if k not in ("kit_hash", "installed", "installed_hash")}
files[kit] = "partial"
with patch.dict(namespace, fingerprint=fake_hash, compiler_key=lambda: compiler,
                record=lambda path, state: records.append((path, dict(state))),
                run=lambda *cmd: commands.append(cmd)), \
     patch("runpy.run_path", return_value={"convert": stop_import, "NativeImportError": Partial}):
    try:
        driver["compile_units"](source, kit, work, dest, 1, bootstrap, False, False, None, state, receipt)
    except Partial:
        pass
    else:
        raise AssertionError("failed conversion accepted")
assert not commands and records == [(receipt, state)]
assert state["import_pending"] and state["kit_hash"] == "partial"
assert state["configure_snapshot"] == Partial.snapshot
records.clear()
def interrupt_import(*args, **kwargs):
    raise Partial("Interrupted core import") from KeyboardInterrupt()


with patch.dict(namespace, fingerprint=fake_hash,
                record=lambda path, state: records.append((path, dict(state)))), \
     patch("runpy.run_path", return_value={"convert": interrupt_import, "NativeImportError": Partial}):
    try:
        driver["compile_units"](source, kit, work, dest, 1, bootstrap, False, False, None, state, receipt)
    except KeyboardInterrupt:
        assert records == [(receipt, state)] and state["configure_snapshot"] == Partial.snapshot
    else:
        raise AssertionError("lost import interruption")
records.clear()
emit = [str(source), "--work", str(work), "--emit-lispect", str(kit)]
with patch.dict(namespace, fingerprint=fake_hash, compiler_key=lambda: compiler,
                prepare_tools=lambda *cmd: commands.append(cmd), prepared_tools=lambda _: {},
                record=lambda path, state: records.append((path, dict(state))),
                run=lambda *cmd: commands.append(cmd)), \
     patch.object(Path, "is_file", lambda p: p == receipt or is_file(p)), \
     patch.object(Path, "read_text", lambda p: json.dumps(state) if p == receipt else read_text(p)), \
     patch.object(Path, "mkdir"), patch.object(Path, "exists", lambda p: p in (kit, work)), \
     patch("runpy.run_path", return_value={"convert": resume_import, "NativeImportError": Partial}), \
     patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="arm64"), \
     redirect_stdout(StringIO()) as log:
    driver["main"]([*emit, "--plan"])
    assert "C/Objective-C and Elisp import" in log.getvalue() and not commands and not records
    driver["main"](emit)
    assert len(commands) == 1 and commands[0][0] == work / "compiler"
    assert len(records) == 1 and not records[0][1].get("import_pending")
    assert records[0][1]["kit_hash"] == "complete" and "configure_snapshot" not in records[0][1]
print("Partial import checkpoint and source command retry passed")

# A failed end-to-end audit can retry the same signed candidate without
# running make, conversion, link, dump or the installer on a failed attempt.
import subprocess

commands.clear()
records.clear()
files[kit] = "converted"
files[dest / "Lispect.app"] = "candidate"
data.pop("installed", None)
data.pop("installed_hash", None)
fail = True


def audit(*cmd):
    commands.append(cmd)
    if fail:
        assert cmd[2] == root / "tests/emacs-kit.py"
        raise subprocess.CalledProcessError(1, cmd)


with patch.dict(namespace, fingerprint=fake_hash, compiler_key=lambda: compiler, run=audit,
                record=lambda path, state: records.append((path, dict(state)))), \
     patch.object(Path, "mkdir"), patch.object(Path, "is_file", lambda p: p == receipt or is_file(p)), \
     patch.object(Path, "read_text", lambda p: json.dumps(data) if p == receipt else read_text(p)), \
     redirect_stdout(StringIO()) as log:
    try:
        driver["audit_and_publish"](kit, dest, output, data, receipt)
    except subprocess.CalledProcessError:
        pass
    else:
        raise AssertionError("installed after a failed audit")
    assert len(commands) == 1 and len(records) == 1
    assert data["audit_pending"] == "candidate" and "audit" not in data
    records.clear()
    commands.clear()
    hash_calls.clear()
    driver["main"]([*args, "--plan"])
    assert hash_calls.count(kit) == 1
    assert "bundle audit only" in log.getvalue() and not commands and not records
    reject("audit_pending")
    reject("kit_hash")
    fail = False
    driver["main"](args)
    assert len(commands) == 2 and commands[0][2] == root / "tests/emacs-kit.py"
    assert commands[1] == ("install", dest, output)
    assert records[0][1]["audit"] == "candidate" and "audit_pending" not in records[0][1]
print("Audit failure, changed candidate rejection and audit-only retry passed")

# The direct source command must also reach the post-dump checkpoint
# without invoking make or passing through the source importer.
commands.clear()
records.clear()
data.pop("audit_pending", None)
markers = {receipt: json.dumps(data), dest / "native.complete": str(kit),
           dest / "build/strict.pending": "31_1_90-deadbeef", dest / "build/bundle.pending": "{}"}
with patch.dict(namespace, fingerprint=fake_hash, compiler_key=lambda: compiler, run=audit,
                record=lambda path, state: records.append((path, dict(state)))), \
     patch.object(Path, "mkdir"), patch.object(Path, "is_file", lambda p: p in markers or is_file(p)), \
     patch.object(Path, "exists", lambda p: p in markers or p in (kit, work)), \
     patch.object(Path, "read_text", lambda p: markers[p] if p in markers else read_text(p)), \
     patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="arm64"), \
     redirect_stdout(StringIO()) as log:
    driver["main"]([*args, "--plan"])
    assert "bundle assembly, signing or verification" in log.getvalue() and not commands
    driver["main"](args)
    assert commands == [(bootstrap, "emacs", "retry", dest, "6"),
                        (sys.executable, "-B", root / "tests/emacs-kit.py", kit, dest),
                        ("install", dest, output)]
    expected = commands.copy()
    commands.clear()
    del markers[dest / "build/strict.pending"], markers[dest / "build/bundle.pending"]
    markers[dest / "build/capture.pending"] = "{}"
    driver["main"]([*args, "--plan"])
    assert "Elisp capture" in log.getvalue() and not commands
    driver["main"](args)
    assert commands == expected
print("Source command resumed capture and post-dump verification without make, import or rebuild")

# A partial private toolchain has neither a native.pending marker nor a kit
# for a fresh source import. Exercise both source and exported project entry.
for project_mode in (False, True):
    commands.clear()
    records.clear()
    tool = work / "compiler/lispect-unit"
    completed = {}
    attempts = []
    launch = ([str(kit), "--work", str(work), "-o", str(output)] if project_mode else
              [*emit, "--bootstrap", str(bootstrap)])

    def prepare(*cmd):
        assert cmd[0] == work / "compiler"
        commands.append(cmd)
        if len(commands) == 1:
            completed["lispect-unit"] = "ok"
            raise subprocess.CalledProcessError(1, cmd)

    def proceed(src, project, directory, dst, jobs, boot, resume, eln, app, row, file):
        assert resume == project_mode and not eln and "tools_pending" not in row
        assert boot == (None if project_mode else bootstrap)
        attempts.append(src)

    def mock_file(path):
        if path == receipt:
            return bool(records)
        if path == kit / "kit.json":
            return project_mode
        return is_file(path)

    def read_state(path):
        if path == receipt:
            return json.dumps(records[-1])
        if path == kit / "kit.json":
            return json.dumps({"format": "lispect-emacs-arm64-1"})
        return read_text(path)

    with patch.dict(namespace, compiler_key=lambda: compiler, prepare_tools=prepare,
                    prepared_tools=lambda directory: dict(completed), fingerprint=fake_hash,
                    record=remember, compile_units=proceed), \
         patch.object(Path, "mkdir"), patch.object(Path, "is_file", mock_file), \
         patch.object(Path, "exists", lambda p: p == work and bool(records)), \
         patch.object(Path, "read_text", read_state), patch.object(Path, "resolve", lambda p, **kw: p), \
         patch("runpy.run_path", return_value={"project_inputs": lambda *a: (None, [], {})}), \
         patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="arm64"), \
         redirect_stdout(StringIO()) as log, redirect_stderr(StringIO()):
        try:
            driver["main"](launch)
        except SystemExit as exc:
            assert exc.code == 2
        else:
            raise AssertionError("tool failure ignored")
        assert records[-1]["tools_pending"] == completed
        driver["main"]([*launch, "--plan"])
        assert "Resume: compiler preparation" in log.getvalue()
        with patch.dict(completed, {"lispect-unit": "changed"}):
            try:
                driver["main"](launch)
            except SystemExit as exc:
                assert exc.code == 2
            else:
                raise AssertionError("altered tool accepted")
        assert len(commands) == 1 and not attempts
        driver["main"](launch)
        assert attempts == [kit if project_mode else source] and len(commands) == 2
        assert commands[0][2] == {} and commands[1][2] == completed
print("Tool preparation retry for both inputs, changed tool rejection and read-only plan passed")
