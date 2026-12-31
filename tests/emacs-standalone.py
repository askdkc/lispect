"""Exercise the standalone project entry point from a checkout or release."""
from contextlib import redirect_stdout, redirect_stderr
from io import BytesIO, StringIO
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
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
driver = runpy.run_path(str(root / "tools/emacs-compile.py"))
kit = runpy.run_path(str(root / "tools/emacs-kit.py"))


def distribution_inputs():
    # Check the actual extracted files before switching to the synthetic
    # project below. Include tools first needed during the final app audit.
    make = (root / "Makefile").read_text()
    paths = {"Makefile", "tools/lispect", "tools/emacs-prepare.lisp", "bench/emacs/core/source.sha256", "emacs/mark-abi.lisp",
             "tests/emacs-unit-path.el", "tools/emacs-inventory.el", "tools/native-unit.py"}
    for tool in ("core", "unit", "emacs"):
        rule = re.search(rf"^\$\(ARM_OUT\)/lispect-{tool}: (.+)$", make, re.M)
        assert rule, tool
        objects = re.search(r"^DARWIN_OBJECT_SOURCES = (.+)$", make, re.M)
        deps = (rule[1].replace("$(SOURCE)", "compiler/lispect.lisp")
                .replace("$(DARWIN_OBJECT_SOURCES)", objects[1]).split())
        assert deps[0] == "$(ARM_OUT)/lispect" and all("$" not in item for item in deps[1:])
        paths.update(deps[1:])
    paths.update("emacs/" + name + ".lisp" for name in (*kit["PORT_SOURCES"], *kit["HEAP_SOURCES"]))
    paths.update("emacs/" + name + ".el" for name in kit["HOOKS"])
    paths.update("tools/emacs-" + name + ".py" for name in (
        "compile", "import", "install", "kit", "plan", "rebuild", "tree"))
    for script in ("tools/emacs-compile.py", "tools/emacs-kit.py", "tools/emacs-install.py", "tests/emacs-kit.py"):
        paths.update(re.findall(r'''ROOT / ['"]((?:tools|tests)/emacs-[\w.-]+)['"]''',
                                (root / script).read_text()))
    if make.startswith("LISPECT_PREBUILT := lispect\n"):
        paths.add("lispect")
        driver["plan_compiler"]()
    else:
        paths.add("tools/emacs-kernel.py")
    return paths


required = distribution_inputs()
missing = [name for name in sorted(required) if not (root / name).is_file() or not (root / name).stat().st_size]
assert not missing, missing
hashed = set(driver["compiler_inputs"]())
untracked = {name for name in required if not ({root / name, *(root / name).parents} & hashed)}
assert not untracked, untracked
assert not {root / "compiler", root / "compiler/sbcl", root / "bench/emacs"} & hashed
assert os.access(root / "tools/lispect", os.X_OK)
entry = (root / "tools/lispect").read_text().split('if [ -x "$root/lispect" ] &&', 1)[0]
assert "tools/emacs-prepare.lisp driver" in entry and "python" not in entry.lower()
preparer = (root / "tools/emacs-prepare.lisp").read_text()
drivers = set(re.findall(r'\(read-file "(tools/emacs-[a-z-]+\.lisp)"\)', preparer))
assert {"tools/emacs-driver.lisp", "tools/emacs-build.lisp", "tools/emacs-link.lisp",
        "tools/emacs-runtime.lisp", "tools/emacs-checkout.lisp"} <= drivers
assert all((root / file).is_file() for file in drivers)
external_tool = re.compile(r'"(?:[^"]*/)?(?:python3?|clang(?:\+\+)?|make|xcrun|llvm-as|ld|as|ar)"|\.py"')
assert all(not external_tool.search((root / file).read_text()) for file in drivers)
assert "tools/emacs-archive.lisp" in drivers and "tools/emacs-runtime-paths.lisp" in drivers
port = root / "ports/emacs-31.1.90"
assert (port / "COPYING").is_file() and (port / "NOTICES").is_file()
source_names = {row.split()[0] for row in (port / "sources").read_text().splitlines()}
modules = (port / "units").read_text().splitlines()
assert len(modules) == 177
assert len({row.split()[0] for row in modules}) == len(modules)
for line in modules:
    module, src, expected = line.split()
    body = (port / module).read_bytes()
    assert src in source_names and src.endswith((".c", ".m"))
    assert body.startswith(b"(native-module 1)\n")
    assert hashlib.sha256(body).hexdigest() == expected
for candidate in port.rglob("*"):
    assert not candidate.is_symlink()
    assert candidate.suffix not in {".o", ".a", ".ll", ".elc", ".eln", ".dylib", ".pdmp"}
print("Checked native driver and 177 editable Lispect modules")
runtime = root / "emacs-libs"
if runtime.exists():
    libs = set()
    for line in (runtime / "libraries").read_text().splitlines():
        name, expected, package = line.split()
        assert Path(name).name == name and name.endswith(".dylib") and name not in libs
        lib = runtime / name
        assert not lib.is_symlink() and hashlib.sha256(lib.read_bytes()).hexdigest() == expected, name
        assert re.fullmatch(r"[A-Za-z0-9_+.-]+/[A-Za-z0-9_+.-]+", package) and ".." not in package
        assert any(p.is_file() for p in (runtime / "licenses" / package).iterdir()), package
        libs.add(name)
    assert libs and libs == {p.name for p in runtime.glob("*.dylib")}
    for row in (port / "libraries").read_text().splitlines():
        _, lib = row.split()
        if not lib.startswith(("/System/Library/", "/usr/lib/")):
            assert Path(lib).name in libs, lib
    print(f"Checked {len(libs)} bundled runtime libraries and their notices")
runpy.run_path(str(root / "tools/emacs-import.py"))
runpy.run_path(str(root / "tests/emacs-kit.py"))
print(f"Verified {len(required)} direct compilation, runtime and audit inputs")

project = Path("/virtual/source-project")
files = {}
config = dict(format=kit["FORMAT"], native=kit["NATIVE_FORMAT"], runtime=kit["RUNTIME_FORMAT"], elisp="lispect-elisp-1", link=[])
files[project / "kit.json"] = json.dumps(config).encode()
for name in (*kit["PORT_SOURCES"], "memory", "emacs"):
    files[project / "runtime" / (name + ".lisp")] = b"; native"
for name in kit["HOOKS"]:
    files[project / "runtime/hooks" / (name + ".lisp")] = kit["PLAN"]["HEADER"]
for name in ("core.lisp", "primitives.lisp", "posix.lisp", "Contents/Info.plist", "Contents/PkgInfo",
             "Contents/MacOS/libexec/rcs2log", "Contents/Resources/etc/DOC",
             "Contents/Resources/info/dir", "Contents/Resources/info/emacs.info.gz"):
    files[project / name] = b"fixture"
for group, units in (("core", ["alloc", "emacs", "eval", "pdumper"]), ("gnu", ["fingerprint"]),
                     ("helpers", [*kit["PROGRAMS"], "pop"])):
    files[project / group / "objects.txt"] = "".join(n + ".o\n" for n in units).encode()
    for name in units:
        files[project / group / (name + ".lisp")] = kit["NATIVE_HEADER"]
modules = ["loadup", "subr", "simple", "replace", "emacs-lisp/macroexp", "emacs-lisp/bytecomp",
           "emacs-lisp/cconv", "emacs-lisp/byte-opt"]
files[project / "elisp.txt"] = "".join(f"lisp/{n}.el\n" for n in modules).encode()
files[project / "bytecode.txt"] = "".join(f"{n}.el\n" for n in modules[1:]).encode()
for name in modules:
    files[project / "elisp/lisp" / (name + ".lisp")] = kit["PLAN"]["HEADER"]


def plan(*extra):
    with redirect_stdout(StringIO()) as output, redirect_stderr(StringIO()) as errors:
        try:
            driver["main"]([str(project), "--work", "/virtual/work", *extra])
        except SystemExit as exc:
            assert exc.code == 2
            return errors.getvalue()
    return output.getvalue()


def scan(folder, pattern):
    scans.append(folder)
    return [q for q in files if folder in q.parents and q.match(pattern)]


scans = []
with patch("runpy.run_path", return_value=kit), patch.object(Path, "resolve", lambda p, **kw: p), \
     patch.object(Path, "is_file", lambda p: p in files), patch.object(Path, "is_symlink", return_value=False), \
     patch.object(Path, "exists", lambda p: p in files), patch.object(Path, "rglob", scan), \
     patch.object(Path, "read_text", lambda p: files[p].decode()), \
     patch.object(Path, "stat", lambda p: SimpleNamespace(st_size=len(files[p]))), \
     patch.object(Path, "open", lambda p, *a: BytesIO(files[p])):
    good = plan("--plan")
    assert "Plan only" in good and "8 Lispect modules" in good and "project-local" in good, good
    assert scans.count(project) == 1
    for name in ("core/alloc.lisp", "posix.lisp", "helpers/make-docfile.lisp",
                 "Contents/Resources/etc/DOC", "Contents/Resources/info/dir"):
        removed = files.pop(project / name)
        for extra in (["--plan"], []):
            assert name in plan(*extra), name
        files[project / name] = removed
    for name, content, reason in (
        ("core/emacs.lisp", b'(linkage "")', "Missing native module header"),
        ("kit.json", json.dumps(dict(config, native="unknown")).encode(), "Unknown native module format"),
        ("core/source.m", b"raw", "unexpected build input"),
        ("core/binary.o", b"object", "unexpected build input"),
        ("elisp/lisp/simple.lisp", b"bad", "module header"),
        ("Contents/Resources/lisp/extra.el", b"raw", "Mixed raw"),
        ("helpers/objects.txt", b"hexl.o\n", "manifest entries"),
        ("kit.json", json.dumps(dict(config, link="invalid")).encode(), "linker settings"),
    ):
        old = files.get(project / name)
        files[project / name] = content
        assert reason in plan("--plan"), name
        if old is None:
            del files[project / name]
        else:
            files[project / name] = old
    # A module and its objects.txt row can disappear together. A second
    # inventory from the configured checkout must still detect that loss.
    sources = {"ports": dict(kit["PORT_INPUTS"])}
    files[project / "core/objects.txt"] += b"nsterm.o\n"
    for group in ("core", "gnu", "helpers"):
        directory = project / group
        sources[group] = []
        for name in files[directory / "objects.txt"].decode().splitlines():
            original = name[:-2] + (".m" if name == "nsterm.o" else ".c")
            sources[group].append([name, original])
            files[directory / Path(name).with_suffix(".lisp")] = (
                kit["NATIVE_HEADER"] + f'(comment "source")\n(source-file "{original}")\n'.encode())
    files[project / "kit.json"] = json.dumps(dict(config, native_sources=sources)).encode()
    assert "13 C, 1 Objective-C, 4 replaced" in plan("--plan")
    ns = project / "core/nsterm.lisp"
    files[ns] = files[project / "core/emacs.lisp"]
    assert "Wrong native source" in plan("--plan")
    del files[ns]
    files[project / "core/objects.txt"] = files[project / "core/objects.txt"].replace(b"nsterm.o\n", b"")
    assert "disagree with objects.txt" in plan("--plan")
    del sources["ports"]["sort.c"]
    files[project / "kit.json"] = json.dumps(dict(config, native_sources=sources)).encode()
    assert "Invalid configured native source inventory" in plan("--plan")
print("Configured Objective-C module, paired deletion, swapped source and port omission checked")
print("Standalone project plan and early rejection of thirteen invalid input sets passed")
