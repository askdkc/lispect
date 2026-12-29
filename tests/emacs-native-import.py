"""Read-only tests for the project's C and Objective-C conversion scheduler."""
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


sys.dont_write_bytecode = True
sys.addaudithook(read_only)
root = Path(__file__).resolve().parents[1]
tree = Path(sys.argv[1]).resolve()
driver = runpy.run_path(str(root / "tools/emacs-import.py"))
kit = driver["KIT"]
group = driver["native_group"]
work = Path("/virtual/emacs-work")
project = work / "kit"
requests = []
settings = {
    "src": ["data.o nsterm.o", "nsterm.o", "-Demacs -DC", "-Demacs -DOBJC", "data.o", "", "-framework Cocoa"],
    "lib": ["fingerprint.o e-example.o", "-I. '-I/path with spaces'"],
    "lib-src": ["etags emacsclient ebrowse", "hexl movemail", "make-docfile make-fingerprint", "rcs2log",
                "-I../lib", "-DPOP", "-L/example -lsystem", "-ltags", "-lmail", "-lclient"],
}


def query(cmd, *, text, input, cwd):
    assert cmd[:5] == ["make", "-s", "-f", "-", "lp-export"]
    assert input.startswith("include Makefile\n")
    assert "lp-export: lp-input.c\n" in input
    assert text and input.count("$(info lp-value-") == len(settings[cwd.name])
    requests.append(cwd.name)
    return "".join(f"lp-value-{i}={v}\n" for i, v in enumerate(settings[cwd.name]))


with patch("subprocess.check_output", query):
    config = kit["import_settings"](tree)
assert requests == ["lib", "lib-src", "src"]
unit = kit["unit_input"]
assert unit("gnu", "fingerprint.o", config["gnu"]) == (Path("fingerprint.c"), ["-I.", "-I/path with spaces"])
assert unit("gnu", "e-example.o", config["gnu"]) == (Path("example.c"), ["-I.", "-I/path with spaces", "-Demacs"])
assert unit("helpers", "pop.o", config["helpers"])[1] == ["-I../lib", "-DPOP"]
assert unit("helpers", "movemail.o", config["helpers"])[1] == ["-I../lib", "-DPOP"]
links = kit["helper_links"](config["helpers"])
assert links["movemail"] == ["-L/example", "-lsystem", "-lmail"]
assert links["emacsclient"][-1] == "-lclient" and links["etags"][-1] == "-ltags"
assert links["make-docfile"] == ["-L/example", "-lsystem"]
port_objects = [Path(name).with_suffix(".o").name for name in kit["PORT_INPUTS"]]
configured = dict(config, core=dict(config["core"], objects=config["core"]["objects"] + port_objects),
                  gnu=dict(config["gnu"], objects=["fingerprint.o", "malloc/dynarray_finalize.o"]))
assert kit["native_inventory"](tree, configured)["gnu"][1] == ["dynarray_finalize.o", "malloc/dynarray_finalize.c"]
for field, selection in (("bin", ["emacsclient", "ebrowse"]), ("libexec", ["hexl"]),
                         ("build_tools", ["make-docfile", "make-fingerprint", "extra"]), ("scripts", [])):
    try:
        kit["native_inventory"](tree, dict(configured, helpers=dict(config["helpers"], **{field: selection})))
    except ValueError as exc:
        assert f"lib-src {field}" in str(exc)
    else:
        raise AssertionError("accepted inconsistent helper selection")
print("Bundle utilities, build-only helpers and script inventory checked against configured selections")

files = {}
runs = []
lowers = []
failed = {"data.c"}
headers = {"data.c": 1, "nsterm.m": 1}
core = config["core"]
objects = core["objects"]
by_size = sorted(["data.c", "nsterm.m"], key=lambda x: (tree/"src"/x).stat().st_size, reverse=True)


def clang(name, *cmd, cwd):
    assert name == "clang" and cwd == tree / "src"
    assert cmd[-2:] == ("-o", "-")
    src = cmd[-3].name
    assert ("-DOBJC" if src.endswith(".m") else "-DC") in cmd
    runs.append(src)
    return f"source_filename = \"{src}\"\ndefine i64 @{src[:-2]}() {{\nentry:\n  ret i64 {headers[src]}\n}}\n".encode()


def lower(cmd, *, input, stderr):
    assert cmd == [driver["UNIT"], "--import-checked"]
    src = runs[-1]
    lowers.append(src)
    if src in failed:
        raise ValueError("simulated unsupported instruction")
    program, effects = kit["IMPORT"]["render"](input.decode(), src)
    meta = effects.strip().split("\t", 1)[1]
    return f"{len(program)}\n{len(meta)}\n{program}{meta}".encode() + input


def save(path, data):
    files[path] = data.encode() if isinstance(data, str) else data


def attempt(retry):
    runs.clear()
    lowers.clear()
    group(tree, project, "core", objects, 1, core, work=work, retry=retry)


original_read = Path.read_bytes
with patch.dict(group.__globals__, capture=clang), patch("subprocess.check_output", lower), \
     patch.object(Path, "mkdir"), patch.object(Path, "write_text", save), \
     patch.object(Path, "is_file", lambda path: path in files), \
     patch.object(Path, "read_text", lambda path: files[path].decode()), \
     patch.object(Path, "read_bytes", lambda path: files[path] if path in files else original_read(path)), \
     patch.dict(driver["REBUILD"], save=save, frontend_key=lambda _: "tool"):
    try:
        attempt(False)
    except driver["NativeImportError"] as exc:
        assert "data.c" in str(exc)
    else:
        raise AssertionError("accepted failed import")
    assert runs == by_size and lowers == by_size
    assert files[project/"core/objects.txt"].decode().splitlines() == objects
    assert set(json.loads(files[work/"import-core.json"])["units"]) == {"nsterm.lisp"}
    failed.clear()
    attempt(True)
    assert lowers == ["data.c"]
    attempt(True)
    assert not lowers
    headers["nsterm.m"] = 2
    attempt(True)
    assert lowers == ["nsterm.m"]
    files[project/"core/data.tsv"] = b"wrong effects"
    attempt(True)
    assert lowers == ["data.c"]
    files[project/"core/nsterm.lisp"] = b"altered program"
    attempt(True)
    assert lowers == ["nsterm.m"]
print("C/Objective-C selection, size ordering, configured flags and partial import reuse passed")

# Sample the live budget before either unit finishes, then after both
# futures have completed. The data generator must never wait for a unit.
from threading import Event
for limit in (1, 2, 3, 6):
    started = Event()
    budgets = []

    def hold_unit(*args):
        assert started.wait(5)
        return {}, None, False

    def sample(available):
        budgets.append((available(), available))
        started.set()

    with patch.dict(group.__globals__, native_unit=hold_unit), patch.object(Path, "mkdir"), \
         patch.object(Path, "write_text", save), patch.object(Path, "read_text", lambda p: files[p].decode()), \
         patch.dict(driver["REBUILD"], save=save, frontend_key=lambda _: "tool"):
        group(tree, project, "core", objects, limit, core, work=work, generate=sample)
    initial_jobs, available = budgets[0]
    assert initial_jobs == max(1, limit - len(objects)) and available() == limit

# A comparison export never persists the input or the regenerated LLVM IR.
def stream_export(cmd, *, cwd):
    assert cmd[-2:] == ["-o", "-"] and cwd == tree / "src"
    return b"define void @example() {\n  ret void\n}\n"


def checked_export(tool, ir, path):
    assert path.name == "example.ll" and ir.startswith(b"define void")
    return kit["NATIVE_HEADER"], "example\t@example\tlispect\tscalar\n", "unused IR"


with patch("subprocess.check_output", stream_export), patch.dict(kit["IMPORT"], import_native=checked_export), \
     patch.dict(kit["REBUILD"], save=save):
    before = set(files)
    for kind in ("core", "helpers"):
        task = (tree / "src", kind, Path("example.c"), [], "example")
        kit["export_unit"](tree, project, work, task)
    assert set(files) - before == {project / kind / ("example." + suffix)
                                  for kind in ("core", "helpers") for suffix in ("lisp", "tsv")}
    with patch("subprocess.check_output", return_value=os.fsencode(tree / "lisp")):
        try:
            kit["export_unit"](tree, project, work, (tree / "src", "core", Path("comp.c"), [], "comp"))
        except ValueError as exc:
            assert "unrelocated" in str(exc)
        else:
            raise AssertionError("accepted absolute staging path")
print("Comparison export kept both IR streams in memory and isolated matching stems")

payload = b"test.m\t4\nx\t\nyprimitives.lisp\t2\n()"
assert driver["adapter_outputs"](payload, ["test.m"]) == {"test.m": b"x\t\ny", "primitives.lisp": b"()"}
for invalid in (payload[:-1], payload + payload, payload.replace(b"test.m", b"../test.m"), payload.split(b"primitives")[0]):
    try:
        driver["adapter_outputs"](invalid, ["test.m"])
    except ValueError:
        continue
    raise AssertionError("accepted incomplete or redirected adapter stream")

# Bootstrap and final linking use the same verified objects. Unrelated
# objects from the full build should not trigger a second archive/link.
from contextlib import nullcontext
links_run = []
build = work / "build"
bootstrap = kit["REBUILD"]["bootstrap_links"]
verified = ("toolchain", {"gnu/a.o": "a", "helpers/make-docfile.o": "doc"})
files[build / "gnu/objects.txt"] = b"a.o\n"


def invoke(cmd, **options):
    links_run.append(cmd[0])
    if cmd[0] == "ar":
        assert cmd[3:] == ["a.o"]
        files[cmd[2]] = b"archive"
    else:
        assert cmd[0] == "clang"
        files[cmd[-1]] = b"doc"


with patch.object(Path, "is_file", lambda path: path in files), \
     patch.object(Path, "read_text", lambda path: files[path].decode()), \
     patch.object(Path, "read_bytes", lambda path: files[path] if path in files else original_read(path)), \
     patch.object(Path, "replace", lambda path, target: save(target, files.pop(path))), \
     patch("shutil.which", return_value=str(root / "tools/lispect")), \
     patch("os.access", lambda path, mode: path in files), \
     patch("tempfile.TemporaryDirectory", return_value=nullcontext(work / "scratch")), \
     patch("subprocess.run", invoke), patch.dict(bootstrap.__globals__, save=save):
    archive, doc = bootstrap(build, [], verified)
    verified[1]["core/frame.o"] = "frame"
    assert bootstrap(build, [], verified) == (archive, doc)
    assert links_run == ["ar", "clang"]
    for path in (archive, doc):
        files[path] = b"damaged"
        bootstrap(build, [], verified)
    verified[1]["gnu/a.o"] = "new"
    bootstrap(build, [], verified)
    bootstrap(build, ["-L/new"], verified)
    assert links_run == ["ar", "clang"] * 5
    links_run.clear()
    assert bootstrap(build, [], verified, members=["a.o"]) == (build / "libgnu-bootstrap.a", doc)
    bootstrap(build, [], verified, members=["a.o"])
    assert links_run == ["ar", "clang"]
    bootstrap(build, [], verified, members=[])
    bootstrap(build, [], verified, members=[])
    assert links_run == ["ar", "clang", "clang"]
    bootstrap(build, [], verified)
    assert links_run[-2:] == ["ar", "clang"] and archive.name == "libgnu.a"
    links_run.clear()
    assert bootstrap(build, None, verified) == (archive, None)
    verified[1]["helpers/make-docfile.o"] = "changed"
    assert bootstrap(build, None, verified) == (archive, None)
    assert links_run == ["ar"]
    verified[1]["gnu/a.o"] = "changed"
    bootstrap(build, None, verified)
    assert links_run == ["ar", "ar"]
    for selection in (["missing.o"], ["a.o", "a.o"]):
        try:
            bootstrap(build, [], verified, members=selection)
        except ValueError:
            continue
        raise AssertionError("invalid bootstrap archive accepted")
print("Adapter framing, single bootstrap link and invalidation checks passed")

symbols = driver["module_symbols"]
library = {
    "free.o": symbols("define void @rpl_free(ptr %p) {\ndeclare i32 @c_isdigit(i32)\n"),
    "unused.o": symbols("define internal i32 @c_isdigit(i32 %v) {\n@local = private global i32 1\n"),
    "ctype.o": symbols("define i32 @c_isdigit(i32 %v) {\ndeclare void @rpl_free(ptr)\n"),
    "data.o": symbols("@table = local_unnamed_addr constant [2 x i8] zeroinitializer\n"),
    "other.o": symbols("define void @unrelated() {\n"),
}
helper = symbols("declare i32 @c_isdigit(i32)\n@table = external constant [2 x i8]\ndeclare void @local()\n")
assert driver["bootstrap_members"](library, helper) == ["free.o", "ctype.o", "data.o"]
assert driver["bootstrap_members"](library, symbols("declare void @system()\n")) == []
assert not library["unused.o"]["defines"]
# Keep the entire project manifest, but compile only required inputs.
for kind, names in (("gnu", list(library)), ("helpers", ["make-docfile.o", "etags.o"])):
    save(project / kind / "objects.txt", "".join(n + "\n" for n in names))
selected = driver["bootstrap_members"](library, helper)
scheduled = []
def record_jobs(directory, tasks, jobs, tools, *, partial):
    assert partial and jobs == 4
    scheduled.append([task.obj.name for task in tasks])
    return "verified"

def record_link(directory, flags, verified, *, members):
    assert verified == "verified" and flags == []
    assert scheduled[-1] == (members if members is not None else list(library)) + ["make-docfile.o"]
    return directory / "libgnu.a", directory / "make-docfile"

with patch.object(Path, "mkdir"), patch.object(Path, "write_text", save), \
     patch.object(Path, "read_text", lambda path: files[path].decode()), \
     patch.dict(driver["REBUILD"]["unit_jobs"].__globals__, save=save), \
     patch.dict(driver["REBUILD"], run_jobs=record_jobs, bootstrap_links=record_link):
    for members in (selected, [], None):
        driver["doc_tool"](project, work, 4, [], members)
        assert files[work / "compiled/build/gnu/objects.txt"] == files[project / "gnu/objects.txt"]
assert [len(batch) for batch in scheduled] == [4, 1, 6]
print("Helper dependency selection preserved archive order, transitive uses and cycles")

# Direct application mode must index helper dependencies even with IR seeding enabled.
with patch.dict(group.__globals__, capture=lambda *a, **kw: b"input"), \
     patch.dict(kit["IMPORT"], import_native=lambda tool, ir, path: (
         kit["NATIVE_HEADER"] + f'(source-file "{path}")\n'.encode(), "ok", "declare void @rpl_free()\n")), \
     patch.dict(driver["REBUILD"], save=save, seed_checked=lambda *a: ("example", {})):
    for kind, name in (("gnu", "example"), ("helpers", "make-docfile")):
        task = (tree, Path(name + ".c"), project / kind / (name + ".lisp"), [], None)
        row, seed, reused = driver["native_unit"](task, build=build, version="test")
        assert seed and not reused and row["symbols"]["uses"] == ["@rpl_free"]


# The application and standalone harness must use the same batch, but
# only the harness needs the unconnected C heap program as well.
adapter_calls = []
def adapter_command(tool, op, src, *names):
    adapter_calls.append(op)
    if op == "adapt":
        assert names == ("alloc.c",)
        return b"test heap"
    assert op == "adapt-batch" and "alloc.c" in names and "nsterm.m" in names
    return b"".join(f"{name}\t{len(name)}\n{name}".encode() for name in (*names, "primitives.lisp"))

with patch.dict(driver["write_adapters"].__globals__, capture=adapter_command), \
     patch.dict(driver["REBUILD"], save=save):
    driver["write_adapters"](driver["CORE"], tree / "src", work / "src", project)
    assert adapter_calls == ["adapt-batch"]
    driver["write_adapters"](driver["CORE"], tree / "src", work / "gen", work / "gen", harness=True)
    assert adapter_calls == ["adapt-batch", "adapt-batch", "adapt"]
    assert files[work/"gen/alloc.c"] == b"test heap"
    assert files[work/"src/alloc.c"] == files[work/"gen/alloc-host.c"]
    assert files[project/"primitives.lisp"] == files[work/"gen/primitives.lisp"]
print("Shared standalone and application adapter paths passed")

# Simulate a failed and resumed configured import, including generated and
# external headers. The audit hook above prevents all real writes/processes.
from types import SimpleNamespace
scratch = work / "configure-ab_cd123"
checkout = scratch / "src"
boot = scratch / "generator-emacs"
external = Path("/virtual/sdk/include/system.h")
generator = Path("/virtual/bootstrap")
files.clear()
files[external] = b"header one"
runs.clear()
lowers.clear()
failed.add("data.c")
configuration_calls = []
cleaned = []
initial = {"SDKROOT": "/virtual/sdk"}


def fingerprint(paths):
    assert checkout in paths
    return kit["REBUILD"]["key"](sorted(
        (str(p), data.hex()) for p, data in files.items() if checkout in p.parents or p in paths))


def configured_clang(name, *cmd, cwd):
    assert cwd == checkout / "src"
    deps = cmd[cmd.index("-MF") + 1]
    save(deps, f"lispect: {cmd[-3]} \\\n  config.h {external}\n")
    return clang(name, *cmd, cwd=tree / "src")


def configured_attempt(session):
    group(checkout, project, "core", objects, 1, core, work=work, retry=bool(session.get("restored")),
          session=session)


def mock_stat(path, **options):
    return SimpleNamespace(st_size=10 if path.suffix == ".m" else 5, st_ctime_ns=7)


assert driver["dependency_paths"](checkout, "lispect: a.c some\\ file.h\n") == [checkout/"a.c", checkout/"some file.h"]
for bad in ("lispect: ", "a.o: a.c", "lispect: a.c\nsecond: unrelated", "lispect: $(unknown)"):
    try:
        driver["dependency_paths"](checkout, bad)
    except ValueError:
        continue
    raise AssertionError("unrecognized dependencies accepted")


def verify_resume(interrupt=False):
    begin = driver["configured_tree"]
    try:
        with begin(tree, work, generator, initial, None) as (directory, session):
            assert directory == checkout
            save(directory / "src/config.h", "local")
            session["stage"] = "ready"
            configured_attempt(session)
    except driver["NativeImportError"] as exc:
        assert isinstance(exc.__cause__, KeyboardInterrupt) == interrupt
        snapshot = exc.snapshot
    else:
        raise AssertionError("failed import published")
    assert runs == ["nsterm.m", "data.c"] and not cleaned
    assert len(configuration_calls) == 5
    assert configuration_calls[3] == [driver["ELISP"], "check-config", checkout / "src/config.h"]
    assert configuration_calls[4][-1] == "lp-headers"
    assert "--without-mailutils" in configuration_calls[2]
    assert "--enable-ns-self-contained" in configuration_calls[2]
    assert not any(str(option).startswith("--prefix=") for option in configuration_calls[2])
    for path in (external, checkout / "src/config.h", work / "import-core.json"):
        old = files[path]
        files[path] = old + b"changed"
        try:
            driver["check_snapshot"](work, snapshot, generator, initial)
        except ValueError:
            pass
        else:
            raise AssertionError(f"stale input accepted: {path}")
        files[path] = old
    for changed, env in [(dict(snapshot, name="../escape"), initial),
                         (dict(snapshot, resources=True), initial),
                         (dict(snapshot, stage="documentation"), initial),
                         (dict(snapshot, resource_step=5), initial),
                         (snapshot, {"SDKROOT": "/other"})]:
        try:
            driver["check_snapshot"](work, changed, generator, env)
        except ValueError:
            pass
        else:
            raise AssertionError("stale snapshot accepted")
    runs.clear()
    lowers.clear()
    failed.clear()
    if interrupt:
        with patch.object(driver["ThreadPoolExecutor"], "submit", side_effect=KeyboardInterrupt):
            try:
                with begin(tree, work, generator, initial, snapshot) as (_, session):
                    configured_attempt(session)
            except driver["NativeImportError"] as exc:
                assert isinstance(exc.__cause__, KeyboardInterrupt)
                snapshot = exc.snapshot
            else:
                raise AssertionError("ignored second interruption")
        assert set(json.loads(files[work / "import-core.json"])["units"]) == {"nsterm.lisp"}
        assert not runs and not cleaned
    with begin(tree, work, generator, initial, snapshot) as (directory, session):
        assert directory == checkout and session["restored"]
        configured_attempt(session)
    assert len(configuration_calls) == 5
    assert runs == ["data.c"] and lowers == ["data.c"]
    assert cleaned == [scratch]


def verify_interrupt():
    wait = group.__globals__["wait"]
    def interrupt_wait(futures):
        if not failed:
            return wait(futures)
        # The Objective-C result has finished but the main thread has
        # not collected any records when Ctrl-C arrives.
        futures[0].result(timeout=5)
        futures[1].exception(timeout=5)
        raise KeyboardInterrupt
    with patch.dict(group.__globals__, wait=interrupt_wait):
        verify_resume(interrupt=True)


with patch("tempfile.mkdtemp", return_value=str(scratch)), patch("shutil.rmtree", cleaned.append), \
     patch("subprocess.run", lambda cmd, **kw: configuration_calls.append(cmd)), \
     patch.object(Path, "symlink_to"), patch.object(Path, "is_symlink", lambda p: p == boot), \
     patch.object(Path, "resolve", lambda p, **kw: generator if p == boot else p), \
     patch.object(Path, "is_dir", lambda p: p == checkout), patch.object(Path, "stat", mock_stat), \
     patch.object(Path, "iterdir", lambda p: iter((checkout, boot))), \
     patch.object(Path, "glob", lambda p, pat: (q for q in files if p in q.parents and q.match(pat))), \
     patch("runpy.run_path", return_value={"fingerprint": fingerprint}), \
     patch.dict(kit, import_settings=lambda _: config, native_inventory=lambda *_: {"core": []}), \
     patch.dict(group.__globals__, capture=configured_clang), \
     patch("subprocess.check_output", lower), patch.object(Path, "mkdir"), patch.object(Path, "write_text", save), \
     patch.object(Path, "is_file", lambda p: p in files), patch.object(Path, "read_text", lambda p: files[p].decode()), \
     patch.object(Path, "read_bytes", lambda p: files[p] if p in files else original_read(p)), \
     patch.dict(driver["REBUILD"], save=save, frontend_key=lambda _: "tool"):
    verify_resume()
    configuration_calls.clear()
    cleaned.clear()
    runs.clear()
    lowers.clear()
    failed.add("data.c")
    verify_interrupt()
print("Resume skipped configure and the successful Objective-C unit, reimported only the failed C unit")

# No partial configure tree may be passed to C conversion. The caller
# should keep the compiler cache and start with a fresh clone next time.
for fail_at in ("cp", "./autogen.sh", "./configure", driver["ELISP"], "make"):
    cleaned.clear()

    def interrupted(cmd, **options):
        if cmd[0] == fail_at:
            raise OSError("configuration interrupted")

    with patch("tempfile.mkdtemp", return_value=str(scratch)), patch("shutil.rmtree", cleaned.append), \
         patch("subprocess.run", interrupted):
        try:
            with driver["configured_tree"](tree, work, generator, initial, None):
                raise AssertionError("used partial configuration")
        except driver["NativeImportError"] as exc:
            assert "configuration interrupted" in str(exc) and not hasattr(exc, "snapshot")
        assert cleaned == [scratch]
for snapshot in (None, {"name": scratch.name, "key": "saved"}):
    with patch.object(Path, "mkdir"), patch.dict(group.__globals__, capture=lambda *a: b""):
        try:
            driver["convert"](tree, project, work, 1, generator, retry=bool(snapshot), snapshot=snapshot)
        except driver["NativeImportError"] as exc:
            assert "SDK lookup failed" in str(exc) and getattr(exc, "snapshot", None) == snapshot
        else:
            raise AssertionError("accepted missing SDK path")
print("SDK failures kept previous snapshots and all five configuration failures left a resumable import")

# Fail each preparation stage once. Never run make-docfile on adapted inputs.
prepare = driver["prepare_native"]
steps = ["globals", "documentation", "adapters", "charsets", "unicode"]
for fail_at in steps:
    calls = []
    session = {"settings": config}
    files[checkout / "src/epaths.h"] = b'''#define PATH_DUMPLOADSEARCH "old"
#define PATH_LOADSEARCH "Contents/Resources/lisp"
#define PATH_REL_LOADSEARCH "Contents/Resources/lisp"
#define PATH_SITELOADSEARCH "Contents/Resources/site-lisp"
#define PATH_DATA "Contents/Resources/etc"
#define PATH_DOC "Contents/Resources/etc"
#define PATH_EXEC "Contents/MacOS/libexec"
#define PATH_INFO "Contents/Resources/info"
'''

    def step(name):
        calls.append(name)
        if name == fail_at and calls.count(name) == 1:
            raise OSError("interrupted")
        return b"generated"

    def emit(tool, *args, **kwargs):
        if tool == "doc":
            return step("globals" if "-g" in args else "documentation")
        return b"generated"

    def generate(directory, boot, env, folder, goals, *, jobs):
        stale = (tree / "admin/unidata/unidata-gen.elc").exists() or (tree / "lisp/international/uni-category.el").exists()
        assert jobs == 4 and goals == (["-W", "unidata-gen.el", "all"] if stale and folder == "admin/unidata" else ["all"])
        step({"admin/charsets": "charsets", "admin/unidata": "unicode"}[folder])

    def indexed(tree, project, group, *args, **kwargs):
        assert b'#define PATH_DUMPLOADSEARCH "../lisp"' in files[tree / "src/epaths.h"]
        assert kwargs["build"] == work / "compiled/build"
        if group == "gnu":
            return {"fingerprint.o": library["other.o"], "e-example.o": library["free.o"]}
        return {"make-docfile.o": {"uses": ["@rpl_free"]}}

    def doc(project, work, jobs, flags, members):
        assert members == ["e-example.o"]
        return "doc"

    with patch.dict(prepare.__globals__, capture=emit, native_group=indexed,
                    doc_tool=doc, adapters=lambda *a: (step("adapters"), b"generated"),
                    generate_input=generate), patch.dict(driver["REBUILD"], save=save), \
         patch.object(Path, "write_text", save), patch.object(Path, "read_text", lambda p: files[p].decode()):
        args = (tree, checkout, project, work, 4, initial, links, objects, session, True)
        try:
            prepare(*args, False)
        except driver["NativeImportError"] as exc:
            assert fail_at in str(exc)
        else:
            raise AssertionError("missed preparation failure")
        assert prepare(*args, True) == (b"generated", b"generated")
        assert session["stage"] == "ready"
        assert calls == [name for name in steps for _ in range(1 + (name == fail_at))]
print("All five native preparation failures resumed without repeating completed generation")

recipes = (tree / "lisp/Makefile.in").read_text()
for name in ("cus-load.el", "finder-inf.el"):
    assert f"PHONY_EXTRAS=$(lisp)/{name}" in recipes and f"$(lisp)/{name}:" in recipes
resource_steps = driver["RESOURCE_STEPS"]
assert len(resource_steps) == 10
for fail_at in range(len(resource_steps)):
    seen = []
    session = {}

    def resource_make(cmd, *, input, env, check):
        assert cmd[:3] == ["make", "-j1", "-C"] and input.startswith(b".DELETE_ON_ERROR:")
        assert "HAVE_NATIVE_COMP=no" in cmd and f"EMACS={boot}" in cmd
        assert "temacs" not in cmd and "install" not in cmd
        index = session.get("resource_step", 0)
        folder, goals = resource_steps[index]
        assert cmd[3] == checkout / folder and tuple(cmd[-len(goals):]) == goals
        if not folder:
            assert b"$(write_subdir)" in input
        if folder == "lisp":
            assert b"setq lisp-directory default-directory" in input
        if folder == "doc/misc":
            assert b"lp-install-info: $(INFO_INSTALL)" in input and goals == ("lp-install-info",)
            assert b"emacs += -L ../../lisp/org" in input
        seen.append(index)
        if len(seen) == fail_at + 1:
            raise OSError("resource interrupted")

    with patch("subprocess.run", resource_make), patch.object(Path, "stat", mock_stat), \
         patch.object(Path, "is_symlink", return_value=False), patch.object(Path, "is_file", return_value=True):
        try:
            driver["generate_resources"](checkout, boot, initial, session)
        except OSError:
            assert session.get("resource_step", 0) == fail_at
        else:
            raise AssertionError("missed resource failure")
        driver["generate_resources"](checkout, boot, initial, session)
        assert seen == list(range(fail_at + 1)) + list(range(fail_at, len(resource_steps)))
        assert session["resource_step"] == len(resource_steps)
with patch("subprocess.run") as run_make:
    with patch.object(Path, "resolve", return_value=Path("/Test App.app/Contents/MacOS/Emacs")):
        driver["generate_input"](checkout, boot, initial, "admin/unidata", ["all"])
        assert "EMACS=/Test App.app/Contents/MacOS/Emacs" in run_make.call_args.args[0]
        assert b"setq data-directory" in run_make.call_args.kwargs["input"]
    run_make.reset_mock()
    driver["generate_resources"](checkout, boot, initial, {"resource_step": 8}, lambda: 6)
    manuals, index = run_make.call_args_list
    assert manuals.args[0][1] == "-j6" and manuals.args[0][-1] == "lp-install-info"
    assert index.args[0][1] == "-j1" and "info-dir" in index.args[0]
    for folder in ("admin/charsets", "admin/unidata"):
        driver["generate_input"](checkout, boot, initial, folder, ["all"], jobs=6)
        assert run_make.call_args.args[0][:4] == ["make", "-j6", "-C", checkout / folder]
        rule = b"$(srcdir)/unidata-gen.elc: emacs += -l bytecomp --eval '(setq byte-compile-dynamic-docstrings nil)'"
        assert (rule in run_make.call_args.kwargs["input"]) == (folder == "admin/unidata")
print("Ten resource failure positions retried only unfinished steps, data generation honored -j6")

unicode_file = Path("lisp/international/uni-category.el")
driver["check_unicode_source"](unicode_file, b'#[257 "code" [] 3 "Inline doc"]')
driver["check_unicode_source"](unicode_file, b';; generated by unidata-gen.elc')
for offset in (b"25722", b"-17970"):
    try:
        driver["check_unicode_source"](unicode_file, b'#[257 "code" [] 3 ("/old/unidata-gen.elc" . ' + offset + b')]')
    except ValueError as exc:
        assert str(unicode_file) in str(exc)
    else:
        raise AssertionError("accepted temporary Unicode documentation")

# Exercise real batch splitting with virtual files and a failed module.
import subprocess
from collections import Counter

elisp = driver["import_elisp"]
inputs = [checkout / n for n in ("lisp/b.el", "lisp/a.el", "lisp/c.el", "etc/data.el")]
files.clear()
for path in inputs:
    files[path] = path.name.encode()
files[inputs[1]] += b"\n;; no-byte-compile: t"
reads, compiled, published = Counter(), [], []
bad = b"c.el"
stage = project / "stage"
descriptor = {"format": "test"}


def read_input(path):
    reads[path] += 1
    return files[path]


def translate(tool, mode, parts):
    assert mode == "emit-lispect"
    if bad in parts:
        raise subprocess.CalledProcessError(1, mode, stderr=b"incomplete")
    compiled.extend(parts)
    return [b"converted " + part for part in parts]


def rename(src, dst):
    if block_publish and dst == project / "kit.json":
        raise OSError("publication interrupted")
    published.append(dst)
    assert dst not in files
    files[dst] = files.pop(src)


with patch.dict(elisp.__globals__, elisp_sources=lambda _: inputs,
                resources=lambda _, tmp: save(tmp / "Contents", "assets")), \
     patch.dict(kit, bundle_runtime=lambda tmp: save(tmp / "runtime", "hooks")), \
     patch.dict(kit["PLAN"]["translate_files"].__globals__, translate_packets=translate), \
     patch.dict(driver["REBUILD"], save=save, frontend_key=lambda _: "verified"), \
     patch.object(Path, "is_file", lambda p: p in files), patch.object(Path, "is_symlink", lambda _: False), \
     patch.object(Path, "mkdir"), patch.object(Path, "stat", mock_stat), patch.object(Path, "read_bytes", read_input), \
     patch.object(Path, "read_text", lambda p: files[p].decode()), patch.object(Path, "write_text", save), \
     patch.object(Path, "iterdir", lambda p: iter([q for q in files if q.parent == p])), \
     patch.object(Path, "rename", rename), patch("os.path.lexists", lambda p: p in files), \
     patch("tempfile.TemporaryDirectory", return_value=nullcontext(stage)):
    try:
        elisp(checkout, project, work, 1, False, descriptor)
    except driver["NativeImportError"] as exc:
        assert "lisp/c.el: incomplete" in str(exc)
    else:
        raise AssertionError("accepted missing module")
    assert all(reads[p] == 1 for p in inputs)
    assert len(compiled) == 3 and not published
    bad = None
    compiled.clear()
    with patch.dict(kit["PLAN"]["translate_files"].__globals__,
                    translate_packets=lambda *_: (_ for _ in ()).throw(KeyboardInterrupt())):
        try:
            elisp(checkout, project, work, 1, True, descriptor)
        except driver["NativeImportError"] as exc:
            assert isinstance(exc.__cause__, KeyboardInterrupt)
            assert len(json.loads(files[work / "import-elisp.json"])["modules"]) == 3
        else:
            raise AssertionError("accepted interrupted Elisp translation")
    block_publish = True
    try:
        elisp(checkout, project, work, 1, True, descriptor)
    except driver["NativeImportError"] as exc:
        assert "publication interrupted" in str(exc)
    else:
        raise AssertionError("published interrupted kit")
    assert compiled == [b"c.el"] and not any(p.parent == project for p in files)
    for p in list(files):
        if stage in p.parents:
            del files[p]
    files[inputs[0]] += b" changed"
    files[project / "elisp/etc/data.lisp"] = b"damaged"
    compiled.clear()
    block_publish = False
    elisp(checkout, project, work, 1, True, descriptor)
    assert sorted(compiled) == [b"b.el changed", b"data.el"]
    assert files[project / "bytecode.txt"] == b"b.el\nc.el\n"
    assert published[-1] == project / "kit.json" and json.loads(files[published[-1]]) == descriptor
print("Elisp failed batch read once, only failed or changed modules retried, descriptor published last")
