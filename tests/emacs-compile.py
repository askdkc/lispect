"""Read-only command routing and source-import tests. No compiler or Emacs build."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest.mock import patch
import os
import runpy
import subprocess
import sys

root = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]).resolve()
tool = root / "tools/lispect"
driver = runpy.run_path(str(root / "tools/emacs-compile.py"))
importer = runpy.run_path(str(root / "tools/emacs-import.py"))
work = source.parent / "lispect-compile-test-unused"
app = source.parent / "Lispect compile test unused.app"
assert not work.exists() and not app.exists()
for cmd in (["compile"], ["build"], ["build", "--emacs"], ["emacs", "compile"]):
    result = subprocess.run([tool, *cmd, source, "-o", app, "--work", work, "--plan"],
                            capture_output=True, text=True, check=True)
    assert "Plan only" in result.stdout and "Elisp inputs" in result.stdout
    assert not work.exists() and not app.exists()

cross = [tool, "emacs", "cross", "install", source, work, app, "3"]
plan = subprocess.run([*cross, "--plan"], check=True, text=True, capture_output=True)
assert str(work / "compiled") in plan.stdout and "Plan only" in plan.stdout
for extra in (["--resume"], ["--compare", "--plan"]):
    assert subprocess.run([*cross, *extra], capture_output=True).returncode
assert not work.exists() and not app.exists()
install = runpy.run_path(str(root / "tools/emacs-source.py"))
with patch("runpy.run_path", return_value={"main": lambda args: commands.append(args)}), \
     patch.dict(install["build"].__globals__, compare_build=lambda *a, **kw: commands.append("comparison")):
    commands = []
    install["build"](source, work, app, 3, bootstrap=tool)
    assert commands == [[str(source), "--work", str(work), "-o", str(app), "-j", "3", "--bootstrap", str(tool)]]
    install["build"](source, work, app, 3, compare=True)
    assert commands[-1] == "comparison"
    with patch.object(Path, "is_file", lambda p: p == work / "logs/source.path"):
        install["build"](source, work, app, 3, resume=True)
        assert commands[-1] == "comparison"
    assert len(commands) == 3
print("Cross install uses direct compilation by default, legacy comparison resume preserved")

if not (source / "nextstep/Emacs.app").exists():
    result = subprocess.run([tool, "emacs", "build", "--plan", "--work", work], cwd=source,
                            capture_output=True, text=True, check=True)
    assert str(source / "nextstep/Emacs.app") in result.stdout and "Plan only" in result.stdout
    assert not work.exists() and not (source / "nextstep/Emacs.app").exists()

for extra in (["--jobs", "0"], ["--jobs", "65"], ["--work", source / "bad"],
              ["--bootstrap", source], ["--bootstrap", work / "missing"],
              ["-o", source / "bad.app"], ["--emit-lispect", source / "bad"]):
    assert subprocess.run([tool, "compile", source, *extra, "--plan"], capture_output=True).returncode

with patch("shutil.which", side_effect=lambda name, **kw: None if name in ("makeinfo", "clang") else "/tool"), \
     redirect_stdout(StringIO()) as log:
    driver["source_preflight"](None, True)
    assert "Missing bootstrap" in log.getvalue() and "clang, makeinfo" in log.getvalue()
    try:
        driver["source_preflight"](tool, False)
    except ValueError as exc:
        assert "clang, makeinfo" in str(exc)
    else:
        raise AssertionError("accepted missing import tools")
assert not work.exists() and not app.exists()

# A failed tool must not leave the caller using a project scratch directory.
foreign = dict(EMACSLOADPATH="/old/lisp", EMACSNATIVELOADPATH="/old/eln", EMACSDOC="/old/doc",
               EMACSDATA="/old/etc", EMACSPATH="/old/bin", INSIDE_EMACS="31.1",
               LISPECT_SITES="/old/sites", LISPECT_INIT_AUDIT="/old/audit",
               LISPECT_INITIALIZERS="1", LISPECT_TREE="/old/tree", LISPECT_EDITOR_ELN="/old/commands.eln")
with patch.dict(os.environ, foreign):
    original_env = dict(os.environ)
    try:
        with patch.object(Path, "mkdir"), driver["build_environment"](work, work / "compiler"):
            assert os.environ["LISPECT_STAGE_DIR"] == str(work / "tmp")
            assert not foreign.keys() & os.environ.keys()
            raise RuntimeError("simulated failure")
    except RuntimeError:
        pass
    assert dict(os.environ) == original_env
    env = importer["KIT"]["build_environment"](work)
    assert env["EMACSDATA"] == env["EMACSDOC"] == str(work / "etc")
    assert env["EMACSPATH"] == str(work / "core")
    assert all(env.get(k) != v for k, v in foreign.items())
    assert dict(os.environ) == original_env

# The only Emacs build command should consume the converted project.
for emit_only in (True, False):
    events = []
    def convert(src, kit, scratch, jobs, bootstrap, *, compile_app):
        assert compile_app != emit_only
        assert src == source and scratch == work and jobs == 3
        assert os.environ["LISPECT_EMACS_BIN"] == str(work / "compiler")
        backend = importer["REBUILD"]["backend_environment"]()
        for name in ("TMPDIR", "HOME", "CLANG_MODULE_CACHE_PATH", "XDG_CACHE_HOME"):
            assert Path(backend[name]).is_relative_to(work / "tmp")
        for name in ("TMPDIR", "TMP", "TEMP", "CLANG_MODULE_CACHE_PATH", "XDG_CACHE_HOME", "LISPECT_STAGE_DIR",
                     "HOME", "XDG_CONFIG_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"):
            assert Path(os.environ[name]).is_relative_to(work / "tmp")
        events.append(("convert", kit))

    def run(*cmd):
        events.append(cmd)

    args = [str(source), "--bootstrap", str(tool), "--jobs", "3", "--work", str(work)]
    if emit_only:
        args += ["--emit-lispect", str(work / "kit")]
    else:
        args += ["-o", str(app)]
    def publish(build, output, *, before_publish):
        events.append(("install", build, output))
        before_publish(work / "staging.app", True)

    states = []
    with patch.dict(driver["compile_project"].__globals__, run=run,
                    fingerprint=lambda paths, *rest, published_as=None: str([published_as] if published_as else paths), compiler_key=lambda: "version",
                    record=lambda path, state: states.append(dict(state))), \
         patch.dict(driver["INSTALL"], install=publish), \
         patch("runpy.run_path", return_value={"convert": convert}), \
         patch("platform.system", return_value="Darwin"), patch("platform.machine", return_value="arm64"), \
         patch.object(Path, "mkdir") as mkdir, redirect_stdout(StringIO()):
        driver["main"](args)
        assert mkdir.call_count == 3
        mkdir.assert_any_call(parents=True)
        mkdir.assert_any_call(mode=0o700, exist_ok=True)
    assert events[:2] == [("make", "-j3", "emacs-core", "emacs-module", f"ARM_OUT={work / 'compiler'}",
                           f"OUT={work / 'selfhost'}", "EMACS_TOOL_BOOTSTRAP=1"), ("convert", work / "kit")]
    if emit_only:
        assert len(events) == 2 and len(states) == 1 and "audit" not in states[0]
    else:
        assert events[2] == (tool, "emacs", "rebuild", work / "kit", work / "compiled", "3")
        assert events[3][2] == root / "tests/emacs-kit.py"
        assert events[4] == ("install", work / "compiled", app)
        assert len(events) == 5
        assert states[2]["install_pending"]["path"] == str(app) and "install_pending" not in states[-1]
        assert len(states) == 4 and states[-1]["installed"] == str(app)
        assert "audit" in states[1] and "installed" not in states[1]

# Exercise the real native importer without persisting intermediate files.
ir = "source_filename = \"example.c\"\ndefine i64 @example(i64 %a) {\nentry:\n  %r = add i64 %a, 1\n  ret i64 %r\n}\n"
output = {}
def save(path, content):
    output[path.name] = content
program, effects = importer["KIT"]["IMPORT"]["render"](ir, "example.c")
meta = effects.strip().split("\t", 1)[1]
def capture_native(op, *args, **kwargs):
    assert op == "clang" and args[-2:] == ("-o", "-")
    return ir.encode()

def import_native(cmd, **kwargs):
    assert cmd == [importer["UNIT"], "--import-checked"]
    assert not output and kwargs["input"] == ir.encode()
    return f"{len(program)}\n{len(meta)}\n{program}{meta}{lowered}".encode()

lowered = ir
with patch.dict(importer["native_unit"].__globals__, capture=capture_native), \
     patch("subprocess.check_output", import_native), patch.dict(importer["REBUILD"], save=save):
    importer["native_unit"]((root, Path("example.c"), Path("example.lisp"), [], None))
assert set(output) == {"example.lisp", "example.tsv"}
assert b'(native ("@example" (abi "" "" "")) i64 1 ((i64 "%a")' in output["example.lisp"]
assert b"define i64 @example" not in output["example.lisp"]
assert b"binary add" in output["example.lisp"] and b"%r = add" not in output["example.lisp"]
assert not work.exists() and not app.exists()
output.clear()
lowered = ir.replace("add", "sub")
with patch.dict(importer["native_unit"].__globals__, capture=capture_native), \
     patch("subprocess.check_output", import_native), patch.dict(importer["REBUILD"], save=save):
    try:
        importer["native_unit"]((root, Path("example.c"), Path("example.lisp"), [], None))
    except ValueError:
        pass
    else:
        raise AssertionError("changed instruction accepted")
assert not output
print("CLI routing, source-only conversion, native module generation and publication ordering passed")

# Run the real project planner, cache, and compilation command dispatch
# against a memory-only filesystem. No temporary files or toolchain probes.
from contextlib import nullcontext
from hashlib import sha256
from types import SimpleNamespace

kit = importer["KIT"]
audit_initializers = runpy.run_path(str(root / "tests/emacs-kit.py"))["audit_initializer_spans"]


def check_initializer_coverage(raw, sites, init_rows):
    installed = [tuple(map(int, row.split("\t")[4:6])) for row in init_rows]
    assert audit_initializers(kit, raw, sites, installed) == 0
    for missing in range(len(installed)):
        try:
            audit_initializers(kit, raw, sites, installed[:missing] + installed[missing+1:])
        except AssertionError as exc:
            assert "coverage mismatch" in str(exc)
        else:
            raise AssertionError("undetected initializer omission")


fields = ["1 1 192 135", "0 0 0 1 1 192 135", "0.0 257 1 1 2 192 66 135"]
assert kit["initializer_source"](fields, "test.el") == (
    "nested (1 1 192 135) (0 0 0 (1 1 192 135) (0 257 1 (1 2 192 66 135)))")
assert kit["initializer_source"]([fields[0], "0 257 2:1 1 2 192 66 135"], "cmd.el") == (
    "nested (1 1 192 135) (0 257 (proto 2 1) (1 2 192 66 135))")
assert kit["initializer_source"]([fields[0], "0 257 3:1 1 2 192 66 135 | 1 1 192 135"], "cmd.el") == (
    "nested (1 1 192 135) (0 257 (proto (command (1 1 192 135)) 1) (1 2 192 66 135))")
for invalid in (fields[::2], fields + fields[1:2], fields + ["1 1 0 1) (bad"], [fields[0], "0 0 3 1 1 192 135"],
                [fields[0], "0 0 2 1 1 192 135 | 1 1 192 135"], [fields[0], "0 0 3 1 1 192 135 | (bad)"],
                [fields[0], "0 0 3 1 1 192 135 | 1 1 192 135 | 1 1 192 135"]):
    try:
        kit["initializer_source"](invalid, "test.el")
    except ValueError:
        pass
    else:
        raise AssertionError("Invalid nested initializer accepted")
plan = kit["PLAN"]
lazy = b"""\n(autoload 'example "lib" '(#$ . 120) t)"""
assert kit["INIT_CALL"].fullmatch(lazy)
assert kit["init_expression"](lazy) == """(autoload 'example (substring "lib" 0 nil) (cons load-file-name 120) t)"""
assert not kit["INIT_CALL"].fullmatch(b"\n(put 'a 'b (side-effect))")
assert not kit["INIT_CALL"].fullmatch(b"\n(put 'a 'b '(:mutable))")
short = b"\n(provide 'a)"
try:
    list(kit["initializers"](short, [(0, len(short), sha256(short).hexdigest())], 2000))
except ValueError as exc:
    assert "does not fit" in str(exc)
else:
    raise AssertionError("silently skipped short initializer")
b = work / "build"
stage = b / "staged"
src = b / "libraries/lib-0.el"
pre = b / "lispect-preload-000.el"
compiler = work / "compiler"
header = b";;; -*- lexical-binding: t; -*-\n"
files = {
    compiler: b"test version",
    b / "core/bootstrap-emacs": b"test bootstrap",
    b / "core/temacs": b"test binary",
    b / "site-load.el": b"",
    b / "strict.pending": b"31_1_90-deadbeef",
    Path(plan["__file__"]): b"planner",
    b / "selected.sexp": b'(p "p.el" ((0 . 0) nil nil))\n',
    b / "libraries.tsv": b"a.el\ta\t0\t0\t0\t22\t((0 . 0) nil nil)\n",
    pre: header + b"(defun p () 1)\n",
    b / "inline.el": b"",
    src: header + b"(defun a () 2)\n",
    src.with_suffix(".inline.el"): b"(defun helper () 7)\n",
}
raw = b"\n(provide 'lispect-example)\n(put 'lispect-example 'foo t)"
files[b / "lisp/a.elc"] = raw
batch = b / "sites/example.tsv.init"
offset = raw.index(b"\n", 1)
files[batch] = "".join(f"a.el\t{i}\t{len(part)}\t{sha256(part).hexdigest()}\n"
                       for i, part in ((0, raw[:offset]), (offset, raw[offset:]))).encode()
packet = b'\n(byte-code "\\300\\301!\\207" [require range] 2)'
variable = b"\n(defvar test " + packet[1:] + b' "Doc")'
translated = kit["packet_stub"](variable, 2000, 99)
assert translated.startswith(b"\n(defvar test (lispect--b 2000 99 ")
assert len(translated) == len(variable)
assert translated[variable.index(b"["):] == variable[variable.index(b"["):]
lookup = b'\n(defvar a (byte-code "\x08\\207" [b] 1))'
compact = kit["packet_stub"](lookup, 2000, 99)
assert compact == b"\n(defvar a (lispect--b 2000 99[b] 1))"
assert len(compact) == len(lookup)
try:
    list(kit["initializers"](packet, [(0, len(packet), sha256(packet).hexdigest(), "host-50")], 0))
except ValueError as exc:
    assert "Unsupported initializer" in str(exc)
else:
    raise AssertionError("accepted untranslated byte-code")
files[batch] += f"a.el\t{len(raw)}\t{len(packet)}\t{sha256(packet).hexdigest()}\t2 2 192 193 33 135\n".encode()
raw += packet
files[b / "lisp/a.elc"] = raw
commands = []

def put(path, data):
    files[path] = data.encode() if isinstance(data, str) else bytes(data)

probes = []
def emit(cmd, **options):
    if cmd[1] == "abi-profile":
        assert cmd[3:] == ["31_1_90-deadbeef"]
        probes.append(cmd)
        return "validated test profile"
    if cmd[1] == "lower-init":
        assert cmd[2] == "-" and options["input"] == "(2 2 192 193 33 135)\n"
        return "(:lispect-init lp-pool (pool 0) (pool 1) (funcall 0 1) (result 2))\n"
    assert cmd[:3] == [compiler, "emit-lispect", "--batch"]
    commands.append(cmd)
    data = options["input"]
    output = bytearray()
    for length in map(int, cmd[3:]):
        src, data = data[:length], data[length:]
        program = b"(elisp-module 1)\n" + src
        output.extend(str(len(program)).encode() + b"\n" + program)
    assert not data
    return bytes(output)

fail_last = False

def invoke(cmd, **options):
    commands.append(cmd)
    if cmd[0] == "clang":
        assert options["input"] == b"checked C" and cmd[-2] == "-o"
        assert ("-O2" if cmd[-1].name.startswith("lib-") else "-O3") in cmd
        put(cmd[-1], b"native")
        return subprocess.CompletedProcess(cmd, 0, b"", b"")
    assert cmd[0] == compiler
    if cmd[1].startswith("check-") and cmd[2] == "--emit-batch":
        assert options["input"] == b"validated test profile"
        result = b"".join(f"checked\t{files[path].count(b'(defun ')}\t9\nchecked C".encode()
                          for path in cmd[3::2])
        return subprocess.CompletedProcess(cmd, 0, result, b"")
    if cmd[1].startswith("check-") and cmd[2] == "--batch":
        result = "".join(f"checked\t{files[path].count(b'(defun ')}\n" for path in cmd[3::2])
        return subprocess.CompletedProcess(cmd, 0, result, "")
    index = 3 if cmd[1] == "eln-library-batch" else 2
    program = cmd[index]
    assert program.suffix == ".lisp" and files[program].startswith(b"(elisp-module 1)")
    for arg in cmd:
        if str(arg).startswith("--inline="):
            helper = Path(arg[9:])
            assert helper.suffix == ".lisp" and helper in files
    if cmd[1].startswith("check-"):
        return subprocess.CompletedProcess(cmd, 0, f"checked\t{files[program].count(b'(defun ')}", "")
    assert cmd[1] in ("eln-preload", "eln-library-batch")
    assert options["input"] == "validated test profile"
    assert "--profile-stdin" in cmd or "--emacs=--profile-stdin" in cmd
    if fail_last and cmd[1] == "eln-library-batch" and len(cmd) == 9:
        put(cmd[4], b"good")
        put(cmd[7], b"partial")
        return subprocess.CompletedProcess(cmd, 1, f"{cmd[3]}\t1\t1\t1\t0\t0\t0\n", "failed link")
    for i in (range(3, len(cmd), 3) if cmd[1] == "eln-library-batch" else [index]):
        assert files[cmd[i]].startswith(b"(elisp-module 1)")
        put(cmd[i+1], b"native")
    return subprocess.CompletedProcess(cmd, 0, "", "")

def glob(folder, pattern):
    return [p for p in files if folder in p.parents and p.relative_to(folder).match(pattern)]

def check_retry_plan():
    with redirect_stdout(StringIO()) as log:
        kit["finish"](work, 1, plan=True)
    assert "3 ELN units" in log.getvalue() and not probes and not commands
    with patch("subprocess.check_output", side_effect=subprocess.CalledProcessError(1, "abi-profile")):
        try:
            plan["compile_units"](b, stage, 1, {}, compiler)
        except subprocess.CalledProcessError:
            pass
        else:
            raise AssertionError("accepted incompatible bootstrap")
    assert not commands

def check_publication(raw, patch_data):
    app_lib = work / "Resources/lisp"
    files[b / "bytecode.txt"] = b"a.el\nb.el\n"
    files[b / "lisp/b.elc"] = b"unchanged"
    with patch("os.path.lexists", lambda path: path in files), \
         patch.object(Path, "rename", lambda path, dest: put(dest, files.pop(path))), \
         patch("shutil.copy2", lambda src, dst: put(dst, files[src])):
        kit["publish_libraries"](b, app_lib)
    assert files[app_lib / "a.elc"] == patch_data
    assert b / "library-patches/a.elc" not in files
    assert files[b / "lisp/a.elc"] == raw
    assert files[app_lib / "b.elc"] == b"unchanged"

def check_batch_retry():
    # Two failures in one 64-file batch must not cause 64 single-file
    # checks. The framed prefix can itself contain tabs and newlines.
    group = [b / f"libraries/lib-{i}.el" for i in range(100, 164)]
    for unit in group:
        files[unit] += b"\n"
    rejected = {"lib-160", "lib-139"}
    visited, attempts = [], []

    def check_batch(cmd, **opts):
        assert cmd[1:3] == ["check-library", "--emit-batch"]
        attempts.append(len(cmd[3::2]))
        response = bytearray()
        for path in cmd[3::2]:
            visited.append(path.stem)
            if path.stem in rejected:
                response.extend(f"reject\t1\tf{path.stem[4:]}\tunsupported\n".encode())
                return subprocess.CompletedProcess(cmd, 1, bytes(response), b"rejected")
            block = b"checked C\nreject\tinside C\n"
            response.extend(f"checked\t1\t{len(block)}\n".encode() + block)
        return subprocess.CompletedProcess(cmd, 0, bytes(response), b"")

    with patch("subprocess.run", check_batch):
        try:
            plan["compile_units"](b, stage, 1, {}, compiler)
        except ValueError as exc:
            assert "ELN preflight failed" in str(exc)
        else:
            raise AssertionError("accepted rejected library units")
    assert attempts == [64, 60, 39], attempts
    assert visited == [p.stem for p in reversed(group)]
    diagnostics = files[b / "preflight/errors.tsv"].decode().splitlines()
    assert {line.split("\t")[2] for line in diagnostics} == {"f160", "f139"}
    commands.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    checked = [cmd for cmd in commands if cmd[1] == "check-library"]
    assert len(checked) == 1 and {p.stem for p in checked[0][3::2]} == rejected
    print("64 mock units with two rejections: 3 checks, each input visited once, only two retried")
    for unit in group[:32]:
        del files[stage / "lispect" / unit.with_suffix(".eln").name]
    batches = []

    def link_batch(cmd, **opts):
        assert cmd[1] == "eln-library-batch"
        batches.append(len(cmd[3::3]))
        lines = []
        for program, output in zip(cmd[3::3], cmd[4::3]):
            if program.stem == "lib-128":
                put(output, b"partial")
                return subprocess.CompletedProcess(cmd, 1, "".join(lines), "bad ELN")
            put(output, b"complete")
            lines.append(f"{program}\t1\t1\t1\t0\t0\t0\n")
        return subprocess.CompletedProcess(cmd, 0, "".join(lines), "")

    with patch("subprocess.run", link_batch):
        try:
            plan["compile_units"](b, stage, 1, {}, compiler)
        except ValueError as exc:
            assert "Native compilation failed" in str(exc)
        else:
            raise AssertionError("accepted partial ELN")
    assert batches == [32, 1, 28], batches
    assert stage / "lispect/lib-128.eln" not in files
    commands.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert len(commands) == 1 and commands[0][3].name == "lib-128.lisp"
    print("32 mock ELNs with one failed link: 3 calls, only the missing output retried")

    # Interrupt recovery inside the batch, before the outer future returns.
    for unit in group[:8]:
        del files[stage / "lispect" / unit.with_suffix(".eln").name]
    linked = set()
    def interrupt_batch(cmd, **opts):
        assert cmd[1] == "eln-library-batch"
        if linked:
            raise KeyboardInterrupt
        lines = []
        for program, output in zip(cmd[3::3], cmd[4::3]):
            if len(linked) == 5:
                put(output, b"partial")
                break
            linked.add(program.stem)
            put(output, b"completed before interrupt")
            lines.append(f"{program}\t1\t1\t1\t0\t0\t0\n")
        return subprocess.CompletedProcess(cmd, 1, "".join(lines), "interrupted")

    with patch("subprocess.run", interrupt_batch):
        try:
            plan["compile_units"](b, stage, 1, {}, compiler)
        except KeyboardInterrupt:
            pass
        else:
            raise AssertionError("interrupt swallowed")
    assert len(linked) == 5
    # Even a checkpointed unit must be relinked if its bytes changed.
    changed = sorted(linked)[0]
    files[stage / "lispect" / (changed + ".eln")] = b"damaged"
    commands.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert len(commands) == 1 and commands[0][1] == "eln-library-batch"
    retried = [path.stem for path in commands[0][3::3]]
    assert len(retried) == 4 and set(retried) == ({p.stem for p in group[:8]} - linked) | {changed}
    print("Interrupted ELN batch retained 5 links, retried 3 incomplete and 1 changed")


reads = {}
def read_counted(path):
    reads[path] = reads.get(path, 0) + 1
    return files[path]


with patch.object(Path, "mkdir"), patch.object(Path, "resolve", lambda path: path), \
     patch.object(Path, "is_dir", lambda path: path == b / "lispect-elisp"), \
     patch.object(Path, "is_symlink", lambda path: False), patch.object(Path, "glob", glob), \
     patch.object(Path, "is_file", lambda path: path in files), \
     patch.object(Path, "exists", lambda path: path in files), \
     patch.object(Path, "read_bytes", read_counted), \
     patch.object(Path, "read_text", lambda path: files[path].decode()), \
     patch.object(Path, "stat", lambda path: SimpleNamespace(st_size=len(files[path]), st_dev=0, st_ino=1, st_mtime_ns=2, st_ctime_ns=3)), \
     patch.object(Path, "replace", lambda path, dest: put(dest, files.pop(path))), \
     patch.dict(plan["check"].__globals__, save=put), patch.dict(plan, save=put), \
     patch.dict(kit["REBUILD"], save=put), patch("subprocess.check_output", emit), \
     patch("subprocess.run", invoke), patch("runpy.run_path", return_value={"identity": lambda *a: []}), \
     patch("tempfile.TemporaryDirectory", return_value=nullcontext(b / "tmp")):
    suffix = b"\n(defalias 'a #[0 \"\\300\\207\" [1] 1])"
    files[b / "lisp/a.elc"] = raw + suffix
    from collections import defaultdict
    edits = [(len(raw), len(suffix), b"(native-a)")]
    init_rows, init_forms = [], defaultdict(list)
    sites = kit["initializer_records"](b)["a.el"]
    assert kit["patch_library"](b, "a.el", raw + suffix, edits, sites, 1, init_rows, init_forms)
    check_initializer_coverage(raw, sites, init_rows)
    kit["write_initializers"](b, init_rows, init_forms)
    raw += suffix
    patch_data = files[b / "library-patches/a.elc"]
    assert len(raw) == len(patch_data) and patch_data[offset:].startswith(b"\n(lispect--i 1 1)")
    assert files[b / "libraries/lib-1.el"].count(b"(defun lispect--init-") == 3
    assert patch_data.endswith(b"(native-a)".ljust(len(suffix)))
    assert b"(lispect--b 1 2 " in patch_data and b"byte-code" not in patch_data
    assert patch_data.index(b"[require range]") == raw.index(b"[require range]")
    assert files[b / "initializers.tsv"].endswith(b"((1 . 1) nil nil)\n")
    check_retry_plan()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert len(probes) == 1
    assert [cmd[1] for cmd in commands].count("emit-lispect") == 1
    assert sum(cmd[0] == "clang" for cmd in commands) == 3
    assert not any(cmd[1].startswith("eln-") for cmd in commands)
    assert [cmd[1] for cmd in commands].count("check-library") == 1
    commands.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert not commands
    files[src] = header + b"(defun a () 3)\n"
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert [cmd[1] for cmd in commands] == ["emit-lispect", "check-library", "-arch"]
    try:
        list(kit["initializers"](raw, [(0, len(raw), "bad")], 0))
    except ValueError:
        pass
    else:
        raise AssertionError("stale initializer accepted")
    commands.clear()
    files[src] += b"\n"
    files[b / "libraries/lib-1.el"] += b"\n"
    fail_last = True
    try:
        # Exercise the bounded fallback and partial linker recovery.
        with patch.dict(plan["compile_units"].__globals__, CheckedCode=lambda profile: plan["CheckedCode"](profile, 0)):
            plan["compile_units"](b, stage, 1, {}, compiler)
    except ValueError as error:
        assert "Native compilation failed" in str(error)
    else:
        raise AssertionError("accepted failed link")
    fail_last = False
    failed = next(cmd for cmd in commands if cmd[1] == "eln-library-batch")
    assert files[stage / "lispect" / failed[4].name] == b"good"
    assert files[stage / "lispect" / failed[7].name] != b"partial"
    commands.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert len(commands) == 1 and commands[0][3] == failed[6]
    check_publication(raw, patch_data)

    # Count actual planner invocations for a large mock project, without
    # touching a compiler, linker, target app or any on-disk cache.
    commands.clear()
    probes.clear()
    extra = range(2, 1620)
    files[b / "libraries.tsv"] += b"".join(
        f"b.el\tf{i}\t{i}\t0\t0\t20\t((0 . 0) nil nil)\n".encode() for i in extra)
    for i in extra:
        files[b / f"libraries/lib-{i}.el"] = header + f"(defun f{i} () {i})\n".encode()
    reads.clear()
    plan["compile_units"](b, stage, 1, {}, compiler)
    assert all(reads[b / f"libraries/lib-{i}.el"] == 3 for i in extra)
    counts = {op: sum(cmd[1] == op for cmd in commands) for op in
              ("emit-lispect", "check-library", "eln-library-batch")}
    assert counts == {"emit-lispect": 26, "check-library": 26, "eln-library-batch": 0}
    assert len(probes) == 1
    assert sum(cmd[0] == "clang" for cmd in commands) == len(extra)
    print("1618 changed mock units:", counts, "ABI probes:", len(probes))

    check_batch_retry()
print("Lispect initializer placement, IR dispatch and incremental cache passed")


# No partially accepted code or spill files on malformed frames or a full cache.
code = plan["CheckedCode"]("profile", 1)
for bad in (b"checked\t1\t0\n", b"checked\t2\t1\nx", b"checked\t1\t3\nx", b"checked\t1\t1\nxx"):
    try:
        code.accept([src], ["checked\t1"], bad)
    except ValueError:
        pass
    else:
        raise AssertionError("invalid checked output accepted")
    assert not code.blocks
code.accept([src], ["checked\t1"], b"checked\t1\t1\nx")
assert not code.blocks
packets = [(i, "2 2 192 193 33 135", 0) for i in range(15223)]
groups = list(kit["initializer_batches"](packets, 6))
assert len(groups) == 15 and [p for group in groups for p in group] == packets
big = [(0, "0" * 524288, 0)]
assert list(kit["initializer_batches"](packets[:1] + big + packets[:1], 6)) == [packets[:1], big, packets[:1]]
providers = kit["inline_providers"]({"a/feature.el": [1], "b/feature.el": [2]})
assert providers[b"feature"] == [("a/feature.el", [1]), ("b/feature.el", [2])]
print("Checked frames, memory cap, initializer order and duplicate provider tests passed")
